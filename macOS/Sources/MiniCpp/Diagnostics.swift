import Foundation

struct Diagnostic: Identifiable {
    let id = UUID()
    let file: URL
    let line: Int
    let column: Int
    let severity: String
    let message: String
    var hintLine: Int
    var hintColumn: Int
    var hint = ""
    var isError: Bool { severity.contains("error") }

    private static let pattern = try! NSRegularExpression(
        pattern: #"^(.+?):(\d+):(?:(\d+):)?\s*(fatal error|error|warning|note):\s*(.*)$"#,
        options: .anchorsMatchLines
    )

    static func parse(_ log: String, file: URL, code: String, failed: Bool) -> [Diagnostic] {
        let lines = code.components(separatedBy: "\n")
        let text = log as NSString
        var results = [Diagnostic]()
        for match in pattern.matches(in: log, range: NSRange(location: 0, length: text.length)) {
            func field(_ index: Int) -> String {
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : text.substring(with: range)
            }
            let path = URL(fileURLWithPath: field(1), relativeTo: file.deletingLastPathComponent()).standardizedFileURL
            let number = Int(field(2)) ?? 0
            var column = Int(field(3)) ?? 1
            let local = file.path == path.path && lines.indices.contains(number - 1)
            if local {
                let prefix = lines[number - 1].utf8.prefix(max(0, column - 1))
                column = String(decoding: prefix, as: UTF8.self).utf16.count + 1
            }
            var issue = Diagnostic(file: path, line: number, column: column, severity: field(4),
                                   message: field(5), hintLine: number, hintColumn: column)
            if issue.severity != "note" { issue.suggest(local ? lines : []) }
            results.append(issue)
        }
        if failed && !results.contains(where: \.isError) {
            results.append(Diagnostic(file: file, line: 0, column: 0, severity: "error",
                                      message: String(log.prefix(1200)), hintLine: 0, hintColumn: 0,
                                      hint: "编译或链接失败，请检查编译日志和工具链。"))
        }
        return results
    }

    private mutating func suggest(_ lines: [String]) {
        let detail = message.replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "’", with: "'")
        if !lines.isEmpty && isError {
            let source = lines[line - 1] as NSString
            let symbols = ["；": ";", "，": ",", "。": ".", "（": "(", "）": ")", "：": ":",
                           "“": "\"", "”": "\"", "‘": "'", "’": "'", "！": "!"]
            for (symbol, replacement) in symbols {
                let position = source.range(of: symbol).location
                if position != NSNotFound && (abs(position + 1 - column) <= 1 || message.contains(symbol)) {
                    hintColumn = position + 1
                    hint = "请把中文标点「\(symbol)」改为英文半角「\(replacement)」。"
                    return
                }
            }
        }
        if detail.contains("expected ';'") || detail.contains("or ';' before") || detail.contains("expected initializer before") {
            hint = "这条语句可能缺少结尾的英文分号 ;。"
            if !lines.isEmpty && line > 1 && column <= lines[line - 1].prefix(while: \.isWhitespace).count + 1 {
                for index in (0..<(line - 1)).reversed() {
                    let prior = lines[index].components(separatedBy: "//")[0]
                        .replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
                    if prior.isEmpty { continue }
                    if !prior.hasSuffix(";") && !prior.hasSuffix("{") && !prior.hasSuffix("}") {
                        hintLine = index + 1
                        hintColumn = prior.utf16.count + 1
                    }
                    break
                }
            }
        } else if detail.matches("undeclared|not declared|not been declared|unknown type name") {
            hint = "当前作用域中没有声明这个名字。检查拼写、大小写、头文件和声明位置。"
        } else if detail.matches("expected '}'|end of input") {
            hint = "请检查函数或循环结尾的花括号是否配对。"
        } else if detail.matches("file not found|No such file") {
            hint = "请检查头文件名称和相对路径。GCC 专有头文件需切换至 GNU G++。"
        } else if detail.matches("conversion|cannot convert|no matching function|incompatible") {
            hint = "请检查参数数量、参数类型和返回值类型。"
        } else if detail.contains("missing terminating") {
            hint = "字符串或字符常量可能缺少结束引号。"
        } else if detail.matches("redefinition|redeclaration") {
            hint = "请检查是否重复定义了同名变量或函数。"
        } else if detail.contains("expected") {
            hint = "请检查附近的括号和表达式是否完整。"
        } else if detail.contains("C++") {
            hint = "请检查当前 C++ 标准是否支持这段语法。"
        }
    }
}
