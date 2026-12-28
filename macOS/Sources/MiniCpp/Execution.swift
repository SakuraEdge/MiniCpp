import Foundation

final class SessionFiles {
    let directory: URL
    var input: URL { directory.appendingPathComponent("stdin") }
    var output: URL { directory.appendingPathComponent("stdout") }
    var error: URL { directory.appendingPathComponent("stderr") }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("MiniCpp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        for url in [input, output, error] { try Data().write(to: url) }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct OutputPage: Equatable {
    static let size = 64 * 1024
    var text = ""
    var index = 0
    var count = 1
    var bytes: UInt64 = 0
    var canFold = false

    init() {}

    init(url: URL, page: Int, folded: Bool) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        bytes = try handle.seekToEnd()
        count = max(1, (Int(bytes) + Self.size - 1) / Self.size)
        index = min(max(0, page), count - 1)
        try handle.seek(toOffset: UInt64(index * Self.size))
        let data = try handle.read(upToCount: Self.size + 3) ?? Data()
        func boundary(_ offset: Int) -> Int {
            var position = min(offset, data.count)
            while position < data.count && data[position] & 0xc0 == 0x80 { position += 1 }
            return position
        }
        let start = index == 0 ? 0 : boundary(0)
        text = String(decoding: data[start..<boundary(Self.size)], as: UTF8.self)
        if count == 1 {
            var lines = text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
            canFold = lines.count > 10
            if canFold && folded {
                text = lines.prefix(3).joined(separator: "\n") + "\n⋯ 省略 \(lines.count - 4) 行 ⋯\n" + (lines.last ?? "")
            }
        }
    }
}

enum InputMode: String, CaseIterable, Codable {
    case auto = "自动识别"
    case console = "标准输入输出"
    case files = "文件输入输出"

    func usesFiles(_ code: String) -> Bool {
        guard self == .auto else { return self == .files }
        let source = code.replacingOccurrences(of: #"//[^\n]*|/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        return (source.matches(#"\bfreopen\s*\([^;]*\bstdin\s*\)"#) &&
                source.matches(#"\bfreopen\s*\([^;]*\bstdout\s*\)"#)) ||
            (source.matches(#"\b(?:ifstream|fstream)\b"#) && source.matches(#"\b(?:ofstream|fstream)\b"#) &&
             !source.matches(#"\b(?:cin|cout|printf|scanf)\b"#))
    }
}

final class Job {
    private let lock = NSLock()
    private var child: Process?
    private var cancelled = false
    private let writer = DispatchQueue(label: "MiniCpp.stdin")
    private let input = Pipe()
    var isCancelled: Bool { lock.withLock { cancelled } }

    func stop() {
        lock.withLock {
            cancelled = true
            guard let child, child.isRunning else { return }
            let pid = child.processIdentifier
            kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
        }
    }

    func send(_ text: String, eof: Bool) {
        writer.async { [input] in
            let handle = input.fileHandleForWriting
            if !text.isEmpty { try? handle.write(contentsOf: Data(text.utf8)) }
            if eof { try? handle.close() }
        }
    }

    func execute(_ executable: URL, arguments: [String] = [], cwd: URL, files: SessionFiles,
                 stdin: String = "", eof: Bool = true, compiler: Bool = false) throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = cwd
        if compiler {
            var environment = ProcessInfo.processInfo.environment
            environment["LC_ALL"] = "C"
            environment["PATH"] = executable.deletingLastPathComponent().path + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
            process.environment = environment
        }
        let output = try FileHandle(forWritingTo: files.output)
        let error = try FileHandle(forWritingTo: files.error)
        defer { try? output.close(); try? error.close() }
        process.standardOutput = output
        process.standardError = error
        process.standardInput = input
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
            child = process
        }
        send(stdin, eof: eof)
        process.waitUntilExit()
        lock.withLock { child = nil }
        if isCancelled { throw CancellationError() }
        return process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
    }
}

enum Formatter {
    static func format(_ code: String, selection: NSRange, job: Job) throws -> String {
        let files = try SessionFiles()
        var arguments = ["clang-format", "-assume-filename=main.cpp",
                         "-style={BasedOnStyle: LLVM, IndentWidth: 4, ColumnLimit: 100, AllowShortFunctionsOnASingleLine: Empty, SortIncludes: false}"]
        if selection.length > 0, let range = Range(selection, in: code) {
            arguments += ["-offset=\(code[..<range.lowerBound].utf8.count)", "-length=\(code[range].utf8.count)"]
        }
        let status = try job.execute(URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: arguments,
                                     cwd: files.directory, files: files, stdin: code)
        guard status == 0 else { throw MiniError("请安装含 clang-format 的开发工具。\n" + (try String(contentsOf: files.error))) }
        return try String(contentsOf: files.output, encoding: .utf8)
    }
}
