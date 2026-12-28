import Foundation

struct DebugVariable: Equatable {
    let name: String
    let type: String
    let value: String
}

enum DebugEvent {
    case running
    case paused(file: String, line: Int, variables: [DebugVariable])
    case sample([DebugVariable])
    case log(String)
    case finished(Int)
    case failed(String)
}

@MainActor
final class Debugger {
    private typealias Message = [String: Any]
    private let adapter = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let source: URL
    private let files: SessionFiles
    private let notify: (DebugEvent) -> Void
    private var sequence = 0
    private var pending: [Int: (Message) -> Void] = [:]
    private var buffer = Data()
    private var breakpoints: Set<Int>
    private var thread = 0
    private var configured = false
    private var ended = false
    private var sampling = false
    private var generation = 0
    private var outputHandles: [String: FileHandle] = [:]
    private let inputQueue = DispatchQueue(label: "MiniCpp.lldb.stdin")
    private var inputReader: FileHandle?
    private var inputWriter: FileHandle?

    init(source: URL, files: SessionFiles, breakpoints: Set<Int>, notify: @escaping (DebugEvent) -> Void) {
        self.source = source
        self.files = files
        self.breakpoints = breakpoints
        self.notify = notify
    }

    func launch(_ executable: URL, stdin: String?) throws {
        if let stdin {
            try Data(stdin.utf8).write(to: files.input)
        } else {
            try FileManager.default.removeItem(at: files.input)
            guard mkfifo(files.input.path, 0o600) == 0 else { throw MiniError("无法创建调试输入管道。") }
            let reader = open(files.input.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard reader >= 0 else { throw MiniError("无法打开调试输入管道。") }
            inputReader = FileHandle(fileDescriptor: reader, closeOnDealloc: true)
            inputWriter = try FileHandle(forWritingTo: files.input)
        }
        outputHandles["stdout"] = try FileHandle(forWritingTo: files.output)
        outputHandles["stderr"] = try FileHandle(forWritingTo: files.error)
        adapter.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        adapter.arguments = ["lldb-dap"]
        adapter.currentDirectoryURL = source.deletingLastPathComponent()
        adapter.standardInput = input
        adapter.standardOutput = output
        adapter.standardError = errors
        try adapter.run()
        errors.fileHandleForReading.readabilityHandler = { handle in
            if handle.availableData.isEmpty { handle.readabilityHandler = nil }
        }
        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            while true {
                let bytes = reader.availableData
                DispatchQueue.main.async { [weak self] in self?.receive(bytes) }
                if bytes.isEmpty { return }
            }
        }
        request("initialize", ["adapterID": "lldb", "clientID": "MiniCpp", "linesStartAt1": true,
                               "columnsStartAt1": true, "pathFormat": "path"]) { [weak self] _ in
            guard let self else { return }
            let launch = "process launch -s -i \"\(self.files.input.path)\" -o \"\(self.files.output.path)\" -e \"\(self.files.error.path)\""
            self.request("launch", ["program": executable.path, "cwd": self.source.deletingLastPathComponent().path,
                                    "disableASLR": false, "stopOnEntry": false, "launchCommands": [launch]])
        }
    }

    func send(_ text: String, eof: Bool) {
        guard let handle = inputWriter else { return }
        if eof { inputWriter = nil }
        inputQueue.async {
            if !text.isEmpty { try? handle.write(contentsOf: Data(text.utf8)) }
            if eof { try? handle.close() }
        }
    }

    func setBreakpoints(_ lines: Set<Int>) {
        breakpoints = lines
        if configured { applyBreakpoints() }
    }

    private func applyBreakpoints(done: @escaping (Message) -> Void = { _ in }) {
        request("setBreakpoints", ["source": ["path": source.path],
                                   "breakpoints": breakpoints.sorted().map { ["line": $0] }], reply: done)
    }

    func resume(step: Bool = false) {
        generation += 1
        sampling = false
        notify(.running)
        request(step ? "next" : "continue", ["threadId": thread])
    }

    func pause(sample: Bool = false) {
        guard configured else { return }
        if sampling {
            if !sample { sampling = false }
            return
        }
        sampling = sample
        request("pause", ["threadId": thread])
    }

    func stop() {
        guard !ended else { return }
        finish(.finished(-1))
    }

    private func finish(_ event: DebugEvent) {
        guard !ended else { return }
        ended = true
        pending.removeAll()
        inputReader = nil
        send("", eof: true)
        if adapter.isRunning {
            request("disconnect", ["terminateDebuggee": true])
            let process = adapter
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if process.isRunning { process.terminate() }
            }
        }
        try? input.fileHandleForWriting.close()
        notify(event)
    }

    private func request(_ command: String, _ arguments: Message = [:], reply: ((Message) -> Void)? = nil) {
        sequence += 1
        let object: Message = ["seq": sequence, "type": "request", "command": command, "arguments": arguments]
        do {
            let bytes = try JSONSerialization.data(withJSONObject: object)
            pending[sequence] = reply
            try input.fileHandleForWriting.write(contentsOf: Data("Content-Length: \(bytes.count)\r\n\r\n".utf8) + bytes)
        } catch {
            finish(.failed("LLDB 通信失败：\(error.localizedDescription)"))
        }
    }

    private func receive(_ bytes: Data) {
        guard !ended else { return }
        guard !bytes.isEmpty else {
            finish(.failed("LLDB 意外退出。请检查 xcrun lldb-dap 和开发者工具权限。"))
            return
        }
        buffer.append(bytes)
        while let header = buffer.range(of: Data("\r\n\r\n".utf8)) {
            let prefix = String(decoding: buffer[..<header.lowerBound], as: UTF8.self)
            guard let size = Int(prefix.dropFirst("Content-Length:".count).trimmingCharacters(in: .whitespaces)),
                  size >= 0, size <= 64 * 1024 * 1024 else {
                finish(.failed("LLDB 消息头无效。"))
                return
            }
            let end = header.upperBound + size
            guard end <= buffer.endIndex else { return }
            let payload = buffer[header.upperBound..<end]
            buffer.removeSubrange(..<end)
            guard let message = try? JSONSerialization.jsonObject(with: payload) as? Message else {
                finish(.failed("LLDB 消息无法解析。"))
                return
            }
            handle(message)
            if ended { return }
        }
    }

    private func handle(_ message: Message) {
        let body = message["body"] as? Message ?? [:]
        if let identifier = message["request_seq"] as? Int {
            let callback = pending.removeValue(forKey: identifier)
            if message["success"] as? Bool == false {
                let detail = message["message"] as? String ?? "调试请求失败"
                finish(.failed("LLDB · \(message["command"] as? String ?? "")：\(detail)"))
            } else { callback?(body) }
            return
        }
        switch message["event"] as? String {
        case "initialized":
            inputReader = nil
            configured = true
            applyBreakpoints { [weak self] _ in
                guard let self else { return }
                if self.breakpoints.isEmpty {
                    self.request("setFunctionBreakpoints", ["breakpoints": [["name": "main"]]])
                }
                self.request("configurationDone")
                self.notify(.running)
            }
        case "continued": notify(.running)
        case "stopped":
            thread = body["threadId"] as? Int ?? thread
            let reason = body["reason"] as? String ?? ""
            let detail = body["description"] as? String ?? ""
            let interrupt = (reason == "exception" || reason == "signal") &&
                (detail.contains("SIGSTOP") || detail.contains("SIGINT"))
            if reason != "pause" && !interrupt {
                sampling = false
                if reason == "exception" || reason == "signal" { notify(.log("\nLLDB：\(detail)\n")) }
            }
            generation += 1
            inspectFrame(generation)
        case "output":
            let text = body["output"] as? String ?? ""
            if let category = body["category"] as? String, let handle = outputHandles[category] {
                try? handle.write(contentsOf: Data(text.utf8))
            } else { notify(.log(text)) }
        case "exited": finish(.finished(body["exitCode"] as? Int ?? 0))
        case "terminated": finish(.finished(0))
        default: break
        }
    }

    private func inspectFrame(_ requestID: Int) {
        request("stackTrace", ["threadId": thread, "levels": 30]) { [weak self] stack in
            guard let self, requestID == self.generation else { return }
            let frames = stack["stackFrames"] as? [Message] ?? []
            let frame = frames.first { ($0["source"] as? Message)?["path"] as? String == self.source.path } ?? frames.first
            let path = (frame?["source"] as? Message)?["path"] as? String ?? ""
            let line = frame?["line"] as? Int ?? 0
            guard let frameID = frame?["id"] as? Int else {
                self.snapshot(path, line, [])
                return
            }
            self.request("scopes", ["frameId": frameID]) { [weak self] scopes in
                guard let self, requestID == self.generation else { return }
                let locals = (scopes["scopes"] as? [Message])?.first { $0["name"] as? String == "Locals" }
                guard let reference = locals?["variablesReference"] as? Int, reference != 0 else {
                    self.snapshot(path, line, [])
                    return
                }
                self.request("variables", ["variablesReference": reference, "count": 200]) { [weak self] result in
                    guard let self, requestID == self.generation else { return }
                    let variables = (result["variables"] as? [Message] ?? []).map {
                        DebugVariable(name: $0["name"] as? String ?? "", type: $0["type"] as? String ?? "",
                                      value: $0["value"] as? String ?? "")
                    }
                    self.snapshot(path, line, variables)
                }
            }
        }
    }

    private func snapshot(_ path: String, _ line: Int, _ variables: [DebugVariable]) {
        if sampling {
            notify(.sample(variables))
            resume()
        } else {
            notify(.paused(file: path, line: line, variables: variables))
        }
    }
}
