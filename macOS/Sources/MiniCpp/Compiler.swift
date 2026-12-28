import CryptoKit
import Foundation

struct BuildOptions {
    static let standards = ["98", "11", "14", "17", "20", "23"]
    static let clang = "/usr/bin/clang++"
    static var installed: [String] {
        var paths = [clang]
        for folder in ["/opt/homebrew/bin", "/usr/local/bin"] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            paths += names.filter { $0.matches(#"^g\+\+-\d+$"#) }.sorted {
                $0.localizedStandardCompare($1) == .orderedDescending
            }.map { folder + "/" + $0 }
        }
        return paths
    }

    var compiler = clang
    var standard = "14"
    var optimize = false
    var debug = false
    var rebuild = false

    static func artifact(_ file: URL, debug: Bool = false) -> URL {
        let key = SHA256.hash(data: Data(file.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("MiniCpp/Build/\(key)/\(debug ? "debug" : "program")")
    }

    private static let umbrella = """
    #pragma once
    #include <algorithm>
    #include <bitset>
    #include <cassert>
    #include <cctype>
    #include <cerrno>
    #include <cfloat>
    #include <climits>
    #include <cmath>
    #include <complex>
    #include <cstdio>
    #include <cstdlib>
    #include <cstring>
    #include <ctime>
    #include <deque>
    #include <fstream>
    #include <functional>
    #include <iomanip>
    #include <iostream>
    #include <iterator>
    #include <limits>
    #include <list>
    #include <map>
    #include <memory>
    #include <numeric>
    #include <queue>
    #include <set>
    #include <sstream>
    #include <stack>
    #include <stdexcept>
    #include <string>
    #include <utility>
    #include <valarray>
    #include <vector>
    #if __cplusplus >= 201103L
    #include <array>
    #include <chrono>
    #include <forward_list>
    #include <initializer_list>
    #include <random>
    #include <regex>
    #include <tuple>
    #include <type_traits>
    #include <unordered_map>
    #include <unordered_set>
    #endif
    #if __cplusplus >= 201703L
    #include <any>
    #include <optional>
    #include <string_view>
    #include <variant>
    #endif
    #if __cplusplus >= 202002L
    #include <bit>
    #include <concepts>
    #include <numbers>
    #include <ranges>
    #include <span>
    #endif
    """

    func build(_ source: SourceFile, job: Job) throws -> BuildResult {
        guard let file = source.url, Self.standards.contains(standard) else { throw MiniError("请先保存文件并选择语言标准。") }
        let manager = FileManager.default
        guard compiler.hasPrefix("/"), manager.isExecutableFile(atPath: compiler) else {
            throw MiniError("找不到 C++ 编译器，请在设置中选择可执行文件，或运行 xcode-select --install。")
        }
        let executable = Self.artifact(file, debug: debug)
        let folder = executable.deletingLastPathComponent()
        let cwd = file.deletingLastPathComponent()
        let tool = URL(fileURLWithPath: compiler)
        let gnu = tool.lastPathComponent.matches(#"g\+\+-\d+$"#) || (compiler != "/usr/bin/g++" && tool.lastPathComponent == "g++")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try SessionFiles()
        let temporary = folder.appendingPathComponent(UUID().uuidString)
        let target = debug ? executable : temporary
        defer { try? manager.removeItem(at: temporary) }
        if (rebuild || debug) && manager.fileExists(atPath: executable.path) {
            try manager.removeItem(at: executable)
        }
        if debug { try? manager.removeItem(at: executable.appendingPathExtension("dSYM")) }
        var arguments = ["-std=c++\(standard)", optimize && !debug ? "-O2" : "-O0", "-Wall",
                         "-fdiagnostics-color=never", "-fmessage-length=0"]
        if debug { arguments += ["-g3", "-fno-omit-frame-pointer"] }
        if gnu {
            arguments += ["-fdiagnostics-column-unit=byte"]
        } else {
            let include = folder.appendingPathComponent("include")
            try manager.createDirectory(at: include.appendingPathComponent("bits"), withIntermediateDirectories: true)
            try Self.umbrella.write(to: include.appendingPathComponent("bits/stdc++.h"), atomically: true, encoding: .utf8)
            arguments += ["-idirafter", include.path]
        }
        var input = file
        if source.encoding == .gb {
            input = folder.appendingPathComponent("utf8.cpp")
            let quoted = file.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            try ("#line 1 \"\(quoted)\"\n" + source.savedText).write(to: input, atomically: true, encoding: .utf8)
            arguments += ["-iquote", cwd.path]
        }
        arguments += ["-x", "c++", input.path, "-o", target.path]
        let status = try job.execute(tool, arguments: arguments, cwd: cwd, files: files, compiler: true)
        let raw = try [files.output, files.error].map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }.joined()
        let success = status == 0 && manager.isExecutableFile(atPath: target.path)
        if success && !debug && rename(temporary.path, executable.path) != 0 {
            throw MiniError("无法替换构建产物：\(String(cString: strerror(errno)))")
        }
        let issues = Diagnostic.parse(raw, file: file, code: source.savedText, failed: !success)
        let tips = issues.filter { !$0.hint.isEmpty }.map { "\($0.hintLine):\($0.hintColumn)  \($0.hint)\n" }.joined()
        let command = ([compiler] + arguments).map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
        let summary = success ? "编译成功：\(executable.path)" : "编译失败（退出码 \(status)）"
        return BuildResult(success: success, executable: executable, issues: issues,
                           log: "\(command)\n\n\(raw)\(tips)\n\(summary)")
    }
}

struct BuildResult {
    let success: Bool
    let executable: URL
    let issues: [Diagnostic]
    let log: String
}
