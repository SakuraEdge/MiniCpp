import AppKit

extension Workspace {
    @discardableResult
    func perform(_ action: Action) -> Task<Void, Never>? {
        if action == .debug, phase == .paused {
            if let owner { select(owner) }
            debugger?.resume()
            return nil
        }
        guard !busy else { return nil }
        let document = current
        let format = action == .format
        let runOnly = action == .run
        if !format && !runOnly && !save(document) { return nil }
        let source = document.source
        let options = BuildOptions(compiler: preferences.compiler, standard: preferences.standard,
                                   optimize: preferences.optimize, debug: action == .debug, rebuild: action == .rebuild)
        let task = Job()
        job = task
        owner = document
        document.editor.text.isEditable = false
        phase = format ? .formatting : runOnly ? .running : .building
        return Task {
            do {
                if format {
                    try await formatDocument(document, job: task)
                    finish(document, "格式化完成")
                    return
                }
                guard let file = source.url else { throw MiniError("尚无可运行的程序，请先按 F11 编译并运行。") }
                if !runOnly {
                    document.issues = []
                    document.editor.errors = []
                    document.status = options.debug ? "正在编译调试版本…" : "正在编译…"
                    document.log = "\(document.status)\n\(file.path)"
                    if current === document { reveal(.log) }
                    let result = try await Task.detached(priority: .userInitiated) {
                        try options.build(source, job: task)
                    }.value
                    if task.isCancelled { throw CancellationError() }
                    document.log = result.log
                    document.issues = result.issues
                    document.editor.errors = Set(result.issues.filter {
                        $0.isError && $0.file.path == file.path && $0.hintLine > 0
                    }.map(\.hintLine))
                    if !result.success {
                        if current === document { reveal(.issues) }
                        finish(document, "编译失败")
                        return
                    }
                    if action == .compile || action == .rebuild {
                        finish(document, "编译成功")
                        return
                    }
                }
                let executable = BuildOptions.artifact(file, debug: options.debug)
                guard FileManager.default.isExecutableFile(atPath: executable.path) else {
                    throw MiniError("找不到普通构建产物，请先按 F9 编译或按 F11 编译并运行。")
                }
                try await execute(document, file: file, executable: executable, debug: options.debug)
            } catch {
                if error is CancellationError {
                    finish(document, "已停止")
                } else {
                    document.log += "\n\(error.localizedDescription)"
                    if current === document { reveal(.log) }
                    finish(document, "任务失败")
                }
            }
        }
    }

    private func formatDocument(_ document: Document, job: Job) async throws {
        document.status = "正在格式化…"
        let code = document.code
        let text = document.editor.text
        let selection = text.selectedRange()
        let result = try await Task.detached(priority: .userInitiated) {
            try Formatter.format(code, selection: selection, job: job)
        }.value
        if job.isCancelled { throw CancellationError() }
        if code != result {
            text.isEditable = true
            text.replace(.init(location: 0, length: code.utf16.count), with: result,
                         caret: min(selection.location, result.utf16.count))
        }
    }

    private func execute(_ document: Document, file: URL, executable: URL, debug: Bool) async throws {
        if job?.isCancelled == true { throw CancellationError() }
        let files = try SessionFiles()
        document.files = files
        document.fileIO = preferences.mode.usesFiles(document.source.savedText)
        document.stderr = false
        document.folded = true
        document.page = OutputPage()
        document.nextLine = ""
        let input = document.fileIO ? "" : document.input
        let interactive = input.isEmpty && !document.fileIO
        if current === document { reveal(.console) }
        monitor = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak document] _ in
            Task { @MainActor in
                guard let self, let document, self.owner === document else { return }
                document.readOutput()
                if self.phase == .debugging && self.preferences.sampling && !document.interactive && Date() >= self.nextSample {
                    self.nextSample = Date().addingTimeInterval(1.5)
                    self.debugger?.pause(sample: true)
                }
            }
        }
        if debug {
            phase = .launching
            job = nil
            document.status = "正在启动 LLDB…"
            document.log += "\n\n"
            let session = Debugger(source: file, files: files, breakpoints: document.editor.breakpoints) {
                [weak self, weak document] event in
                guard let self, let document, self.owner === document else { return }
                self.receive(event, document)
            }
            debugger = session
            try session.launch(executable, stdin: interactive ? nil : input)
            return
        }
        let runner = Job()
        job = runner
        phase = .running
        document.interactive = interactive
        document.status = "运行中"
        let status = try await Task.detached(priority: .userInitiated) {
            try runner.execute(executable, cwd: file.deletingLastPathComponent(), files: files, stdin: input, eof: !interactive)
        }.value
        if runner.isCancelled { throw CancellationError() }
        completed(document, status: Int(status))
    }

    func send(eof: Bool) {
        guard let document = owner, document.interactive else { return }
        let chunk = document.nextLine + (eof ? "" : "\n")
        job?.send(chunk, eof: eof)
        debugger?.send(chunk, eof: eof)
        document.input += chunk
        document.nextLine = ""
        document.interactive = !eof
    }

    private func receive(_ event: DebugEvent, _ document: Document) {
        switch event {
        case .running:
            if phase == .launching { document.interactive = document.input.isEmpty && !document.fileIO }
            phase = .debugging
            document.editor.executionLine = nil
            document.status = "调试中"
            nextSample = Date().addingTimeInterval(1.5)
        case let .paused(file, line, variables):
            phase = .paused
            document.variables = variables
            document.editor.text.variables = variables
            document.status = "已暂停 · \(URL(fileURLWithPath: file).lastPathComponent):\(line)"
            if document.source.url?.path == file && line > 0 {
                document.editor.executionLine = line
                document.editor.jump(to: line)
            }
            document.readOutput()
        case .sample(let variables):
            document.variables = variables
            document.editor.text.variables = variables
        case .log(let text):
            document.log += text
        case .finished(let status):
            completed(document, status: status)
        case .failed(let message):
            document.log += "\n\(message)"
            if current === document { reveal(.log) }
            finish(document, "调试失败")
        }
    }

    private func completed(_ document: Document, status: Int) {
        let result = status == 0 && document.fileIO ? "已完成文件输入输出" : "已退出 · 退出码 \(status)"
        finish(document, status == -1 ? "已停止" : result)
    }

    private func finish(_ document: Document, _ message: String) {
        monitor?.invalidate()
        monitor = nil
        document.status = message
        document.interactive = false
        document.editor.text.isEditable = true
        document.editor.executionLine = nil
        document.editor.text.variables = []
        document.editor.text.toolTip = nil
        document.variables = []
        document.readOutput()
        owner = nil
        debugger = nil
        job = nil
        phase = .idle
    }

    func stop() {
        job?.stop()
        debugger?.stop()
    }
}
