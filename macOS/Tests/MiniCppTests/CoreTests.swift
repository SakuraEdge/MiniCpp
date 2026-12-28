import Foundation
import Testing
@testable import MiniCpp

@Suite(.serialized)
struct CoreTests {
    private func example(_ directory: URL, _ code: String) throws -> SourceFile {
        var file = SourceFile()
        try file.write(code, to: directory.appendingPathComponent("测试 a+b.cpp"))
        return file
    }

    @Test func encodingAndConflicts() throws {
        let files = try SessionFiles()
        for encoding in [SourceFile.Encoding.bom, .gb, .utf8] {
            var file = SourceFile()
            file.encoding = encoding
            file.newline = "\r\n"
            let text = "// 你好\nint main() {}\n"
            try file.write(text, to: files.input)
            let opened = try SourceFile(url: files.input)
            #expect(opened.savedText == text)
            #expect(opened.encoding == encoding)
            #expect(opened.newline == "\r\n")
            #expect(!opened.hasConflict(at: files.input))
            try Data("changed".utf8).write(to: files.input)
            #expect(opened.hasConflict(at: files.input))
        }
    }

    @Test func templatesAndModes() throws {
        try Snippet.validate(Snippet.defaults)
        #expect(Snippet(name: "/a", code: "😀${cursor}好").expanded.caret == 2)
        #expect(throws: MiniError.self) { try Snippet.validate(Snippet.defaults + [Snippet.defaults[1]]) }
        #expect(InputMode.auto.usesFiles(Snippet.defaults[2].code))
        #expect(!InputMode.auto.usesFiles("// ifstream ofstream\ncout << 1;"))
        #expect(InputMode.files.usesFiles(""))
        #expect(!InputMode.console.usesFiles(Snippet.defaults[2].code))
    }

    @Test func outputPagination() throws {
        let files = try SessionFiles()
        let sample = "X" + String(repeating: "😀你好\n", count: 30000)
        try sample.write(to: files.output, atomically: false, encoding: .utf8)
        let total = try OutputPage(url: files.output, page: 0, folded: false).count
        let restored = try (0..<total).map { try OutputPage(url: files.output, page: $0, folded: false).text }.joined()
        #expect(restored == sample)
        try String(repeating: "a\n", count: 15).write(to: files.output, atomically: false, encoding: .utf8)
        #expect(try OutputPage(url: files.output, page: 0, folded: true).text.contains("省略 11 行"))
    }

    @Test func compilerAndStreams() throws {
        let files = try SessionFiles()
        let source = try example(files.directory, """
        #include <bits/stdc++.h>
        int main() {
            int left, right;
            std::cin >> left >> right;
            std::cout << left + right << std::endl;
            std::cerr << "错误";
            std::ofstream("sum.out") << left + right;
            return 3;
        }
        """)
        let result = try BuildOptions(standard: "17", optimize: true).build(source, job: Job())
        try #require(result.success, "\(result.log)")
        let status = try Job().execute(result.executable, cwd: files.directory, files: files, stdin: "23 19\n")
        #expect(status == 3)
        #expect(try String(contentsOf: files.output) == "42\n")
        #expect(try String(contentsOf: files.error) == "错误")
        #expect(try String(contentsOf: files.directory.appendingPathComponent("sum.out")) == "42")
        let broken = try example(files.directory, "int main() {\n  return 1\n}\n")
        let failed = try BuildOptions().build(broken, job: Job())
        #expect(!failed.success)
        #expect(failed.issues.first?.hintLine == 2)
        #expect(failed.issues.first?.hint.contains("分号") == true)
        #expect(FileManager.default.fileExists(atPath: result.executable.path))
        let rebuilt = try BuildOptions(rebuild: true).build(broken, job: Job())
        #expect(!rebuilt.success)
        #expect(!FileManager.default.fileExists(atPath: result.executable.path))
    }

    @Test func formatCode() throws {
        let result = try Formatter.format("int main(){return 0;}", selection: .init(), job: Job())
        #expect(result.contains("\n    return 0;"))
    }

    @Test func standardsAndCompilers() throws {
        let files = try SessionFiles()
        let source = try example(files.directory, """
        #include <bits/stdc++.h>
        int main() { std::cout << 42; }
        """)
        for compiler in BuildOptions.installed {
            let standards = compiler == BuildOptions.clang ? BuildOptions.standards : ["17"]
            for standard in standards {
                let result = try BuildOptions(compiler: compiler, standard: standard).build(source, job: Job())
                try #require(result.success, "\(result.log)")
                let status = try Job().execute(result.executable, cwd: files.directory, files: files)
                #expect(status == 0)
                #expect(try String(contentsOf: files.output) == "42")
            }
        }
    }

    @Test @MainActor func lldbSession() async throws {
        let files = try SessionFiles()
        let source = try example(files.directory, """
        #include <cstdio>
        int main() {
            int value = 0;
            scanf("%d", &value);
            value += 2;
            printf("%d\\n", value);
            return 0;
        }
        """)
        let result = try BuildOptions(debug: true).build(source, job: Job())
        try #require(result.success, "\(result.log)")
        var stopped = [Int]()
        var values = [String]()
        var completion: Int?
        var details = ""
        var debugger: Debugger!
        debugger = Debugger(source: try #require(source.url), files: files, breakpoints: [5]) { event in
            switch event {
            case let .paused(_, line, variables):
                stopped.append(line)
                values.append(variables.first { $0.name == "value" }?.value ?? "nil")
                debugger.resume(step: stopped.count == 1)
            case .finished(let status): completion = status
            case .failed(let message): details += message; completion = -2
            case .log(let message): details += message
            default: break
            }
        }
        defer { debugger.stop(); debugger = nil }
        try debugger.launch(result.executable, stdin: "40\n")
        for _ in 0..<300 where completion == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(completion == 0, "\(details)")
        #expect(stopped == [5, 6])
        #expect(values == ["40", "42"])
        #expect(try String(contentsOf: files.output) == "42\n")
    }
}
