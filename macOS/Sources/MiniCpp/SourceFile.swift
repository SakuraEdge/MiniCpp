import Foundation

struct MiniError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

extension String {
    var normalizedLines: String {
        replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func matches(_ pattern: String) -> Bool {
        range(of: pattern, options: .regularExpression) != nil
    }
}

struct SourceFile {
    enum Encoding: String {
        case utf8 = "UTF-8"
        case bom = "UTF-8 BOM"
        case gb = "GB18030"

        var encoding: String.Encoding {
            if self != .gb { return .utf8 }
            let identifier = CFStringEncodings.GB_18030_2000.rawValue
            return .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(identifier)))
        }
    }

    static let bom = Data([0xef, 0xbb, 0xbf])
    var url: URL?
    var encoding = Encoding.utf8
    var newline = "\n"
    var savedText = ""
    private var original: Data?

    init() {}

    init(url: URL) throws {
        let bytes = try Data(contentsOf: url)
        guard !bytes.starts(with: [0xfe, 0xff]), !bytes.starts(with: [0xff, 0xfe]), !bytes.contains(0) else {
            throw MiniError("不支持二进制或 UTF-16 文件，请先转换为 UTF-8。")
        }
        if bytes.starts(with: Self.bom) {
            encoding = .bom
        } else if String(data: bytes, encoding: .utf8) == nil {
            encoding = .gb
        }
        let content = encoding == .bom ? bytes.dropFirst(3) : bytes[...]
        guard let text = String(data: content, encoding: encoding.encoding),
              text.data(using: encoding.encoding) == content else {
            throw MiniError("无法无损读取这个文件，请先转为 UTF-8。")
        }
        original = bytes
        self.url = url
        if text.contains("\r\n") { newline = "\r\n" }
        else if text.contains("\r") { newline = "\r" }
        savedText = text.normalizedLines
    }

    func hasConflict(at destination: URL) -> Bool {
        guard url == destination else { return false }
        return (try? Data(contentsOf: destination)) != original
    }

    mutating func write(_ text: String, to destination: URL, asUTF8: Bool = false) throws {
        let format = asUTF8 ? Encoding.utf8 : encoding
        let content = text.replacingOccurrences(of: "\n", with: newline)
        guard var data = content.data(using: format.encoding, allowLossyConversion: false) else {
            throw MiniError("当前编码无法保存部分字符。请使用「另存为」保存为 UTF-8。")
        }
        if format == .bom { data.insert(contentsOf: Self.bom, at: 0) }
        try data.write(to: destination, options: .atomic)
        original = data
        savedText = text
        url = destination
        encoding = format
    }
}

struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var code: String

    static let header = "#include <bits/stdc++.h>\nusing namespace std;\n"
    static let defaults = [
        Snippet(name: "新建文件", code: ""),
        Snippet(name: "/main", code: header + "int main() {\n    ${cursor}return 0;\n}"),
        Snippet(name: "/fremain", code: header + """
        int main() {
            freopen(".in", "r", stdin);
            freopen(".out", "w", stdout);
            ${cursor}return 0;
        }
        """),
        Snippet(name: "/solve", code: header + """

        void solve() {
            ${cursor}
        }

        int main() {
            solve();
            return 0;
        }
        """)
    ]

    var expanded: (text: String, caret: Int) {
        let marker = "${cursor}"
        let text = code.normalizedLines
        let location = (text as NSString).range(of: marker).location
        return (text.replacingOccurrences(of: marker, with: ""), min(location, text.utf16.count))
    }

    static func validate(_ items: [Snippet]) throws {
        guard !items.isEmpty, items.count <= 101, items[0].code.count <= 200_000 else {
            throw MiniError("框架过长或指令过多。")
        }
        var names = Set<String>()
        for item in items.dropFirst() {
            guard item.name.matches(#"^/[\p{L}_][\p{L}\p{N}_]{0,63}$"#) else {
                throw MiniError("指令须以 / 开头，后接字母、数字或下划线。")
            }
            guard names.insert(item.name).inserted else { throw MiniError("重复指令：\(item.name)") }
            guard !item.code.trimmed.isEmpty, item.code.count <= 200_000 else {
                throw MiniError("\(item.name) 的代码为空或过长。")
            }
        }
    }
}
