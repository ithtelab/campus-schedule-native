import Foundation
import zlib

/// 将本地 .xlsx 中可见的工作表转换为学生导入器使用的 TSV。只读取 XML，不打开链接、不计算公式。
public enum SchoolWorkbook {
    public static let maximumBytes = 8 * 1_024 * 1_024

    public struct Sheet: Identifiable, Equatable, Sendable {
        public let name: String
        public let tsv: String
        public let warnings: [String]
        public var id: String { name }
    }

    public static func read(_ data: Data) throws -> [Sheet] {
        guard data.count <= maximumBytes else { throw WorkbookIssue.large }
        let archive = try WorkbookZIP(data)
        let parts = try WorkbookParts(archive)
        var tables: [(name: String, text: String)] = []
        var warnings: [String] = []
        var budget = 4 * 1_024 * 1_024
        for sheet in parts.sheets {
            try Task.checkCancellation()
            do {
                let table = try Worksheet(archive.part(sheet.path), parts: parts)
                guard let text = try table.tsv() else { continue }
                budget -= text.utf8.count
                guard budget >= 0 else { throw WorkbookIssue.large }
                tables.append((sheet.name, text))
            } catch WorkbookIssue.unsupported(let reason) {
                // 整张表跳过。清空个别字段会让缺失的周次等被误认为整学期。
                warnings.append("已跳过工作表「\(sheet.name)」。\(reason)")
            }
        }
        guard !tables.isEmpty else {
            if let warning = warnings.first { throw WorkbookIssue.unsupported(warning) }
            throw WorkbookIssue.empty
        }
        return tables.map { Sheet(name: $0.name, tsv: $0.text, warnings: warnings) }
    }
}

private enum WorkbookIssue: LocalizedError {
    case large, invalid, encrypted, empty, unsupported(String)

    var errorDescription: String? {
        switch self {
        case .large: "Excel 课表过大。请只保留本学期的课表，另存为 8 MB 以内的 .xlsx。"
        case .invalid: "无法安全读取这份 Excel 文件。请在表格软件中打开后重新另存为 .xlsx 或 UTF-8 CSV。"
        case .encrypted: "不支持加密文件或旧版 .xls。请打开原表，另存为无密码的 .xlsx 或 UTF-8 CSV。"
        case .empty: "没有找到含文字或数字的可见工作表。请检查是否隐藏了课表，或使用了图片。"
        case .unsupported(let reason): reason
        }
    }
}

// MARK: - 有界 ZIP 读取

/// 只接受普通单卷 ZIP。先校验目录、本地头和所有范围，再按需解压指定部件，不创建临时文件。
private struct WorkbookZIP {
    private struct Entry {
        let payload: Range<Int>
        let method: Int
        let size: Int
        let checksum: Int
    }

    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]

    init(_ data: Data) throws {
        let bytes = Array(data) // Data 切片的 startIndex 可能非零。
        self.bytes = bytes
        if bytes.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            throw WorkbookIssue.encrypted
        }
        func u16(_ i: Int) -> Int { Int(bytes[i]) | (Int(bytes[i + 1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
        let end = bytes.count - 22
        guard end >= 0, let directory = stride(from: end, through: max(0, end - 65_535), by: -1)
            .first(where: { u32($0) == 0x06054B50 && $0 + u16($0 + 20) == end }),
              u32(directory + 4) == 0, u16(directory + 8) == u16(directory + 10) else {
            throw WorkbookIssue.invalid
        }
        let count = u16(directory + 10)
        let start = u32(directory + 16)
        guard (1...256).contains(count), start + u32(directory + 12) == directory else {
            throw WorkbookIssue.invalid
        }

        var cursor = start
        var total = 0
        var names = Set<String>()
        var ranges: [Range<Int>] = []
        for _ in 0..<count {
            guard cursor + 46 <= directory, u32(cursor) == 0x02014B50, u16(cursor + 34) == 0 else {
                throw WorkbookIssue.invalid
            }
            let flags = u16(cursor + 8), method = u16(cursor + 10)
            let crc = u32(cursor + 16), packed = u32(cursor + 20), size = u32(cursor + 24)
            let length = u16(cursor + 28), local = u32(cursor + 42)
            let nameStart = cursor + 46
            cursor = nameStart + length + u16(cursor + 30) + u16(cursor + 32)
            if flags & 0x41 != 0 { throw WorkbookIssue.encrypted }
            total += size
            guard total <= 24 * 1_024 * 1_024, size <= SchoolWorkbook.maximumBytes else { throw WorkbookIssue.large }
            guard flags & ~0x080E == 0, method == 8 || (method == 0 && size == packed),
                  cursor <= directory, (1...512).contains(length),
                  let name = String(bytes: bytes[nameStart..<(nameStart + length)], encoding: .utf8),
                  Self.safePath(name), names.insert(name.lowercased()).inserted,
                  local + 30 + length <= start, u32(local) == 0x04034B50,
                  u16(local + 6) == flags, u16(local + 8) == method, u16(local + 26) == length,
                  bytes[(local + 30)..<(local + 30 + length)] == bytes[nameStart..<(nameStart + length)] else {
                throw WorkbookIssue.invalid
            }
            let offset = local + 30 + length + u16(local + 28)
            let payload = offset..<(offset + packed)
            var limit = payload.upperBound
            guard limit <= start else { throw WorkbookIssue.invalid }
            var fields = local + 14
            if flags & 8 != 0 {
                // 流式写入的 ZIP 在压缩数据后附带校验和、压缩长度和原长。
                guard limit + 12 <= start, [0, crc].contains(u32(fields)), [0, packed].contains(u32(fields + 4)),
                      [0, size].contains(u32(fields + 8)) else { throw WorkbookIssue.invalid }
                fields = limit + (u32(limit) == 0x08074B50 ? 4 : 0)
                limit = fields + 12
            }
            guard limit <= start, u32(fields) == crc, u32(fields + 4) == packed, u32(fields + 8) == size,
                  !ranges.contains(where: { $0.overlaps(local..<limit) }) else { throw WorkbookIssue.invalid }
            ranges.append(local..<limit)
            entries[name] = Entry(payload: payload, method: method, size: size, checksum: crc)
        }
        guard cursor == directory else { throw WorkbookIssue.invalid }
    }

    static func safePath(_ name: String) -> Bool {
        let path = name.hasSuffix("/") ? String(name.dropLast()) : name
        guard !path.isEmpty, path.rangeOfCharacter(from: .controlCharacters) == nil,
              !path.contains(where: { "\\:%?#".contains($0) }) else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    func part(_ path: String) throws -> Data {
        guard let entry = entries[path], entry.size > 0, !entry.payload.isEmpty else { throw WorkbookIssue.invalid }
        let result: Data
        if entry.method == 0 {
            result = Data(bytes[entry.payload])
        } else {
            // ZIP 存放裸 DEFLATE 流。额外的一个字节可区分刚好填满和伪造原长。
            var output = Data(count: entry.size + 1)
            try bytes.withUnsafeBufferPointer { input in
                try output.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                    guard let source = input.baseAddress else { throw WorkbookIssue.invalid }
                    var stream = z_stream()
                    guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                        throw WorkbookIssue.invalid
                    }
                    defer { inflateEnd(&stream) }
                    stream.next_in = UnsafeMutablePointer(mutating: source.advanced(by: entry.payload.lowerBound))
                    stream.avail_in = uInt(entry.payload.count)
                    stream.next_out = buffer.bindMemory(to: UInt8.self).baseAddress
                    stream.avail_out = uInt(buffer.count)
                    guard inflate(&stream, Z_FINISH) == Z_STREAM_END, stream.avail_in == 0,
                          stream.avail_out == 1 else { throw WorkbookIssue.invalid }
                }
            }
            output.removeLast()
            result = output
        }
        let crc = result.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress, uInt(buffer.count))
        }
        guard Int(crc) == entry.checksum else { throw WorkbookIssue.invalid }
        return result
    }
}

// MARK: - Office Open XML

/// 仅接受 UTF-8。先排除 DTD 和实体声明，再启动禁止外部解析的流式解析器。
private final class WorkbookXML: NSObject, XMLParserDelegate {
    enum Event {
        case open([String: String])
        case close(String)
    }
    typealias Visitor = (String, Event) throws -> Void
    private let visitor: Visitor
    private let root: String
    private var failure: Error?
    private var path = ""
    private var depth = 0
    private var count = 0
    private var value = ""
    private var namespace = ""

    init(_ data: Data, root: String, visit: @escaping Visitor) throws {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8),
              !text.contains("<!DOCTYPE"), !text.contains("<!ENTITY") else { throw WorkbookIssue.invalid }
        let prefix = text.drop(while: { $0 == "\u{FEFF}" }).prefix(512)
        if prefix.hasPrefix("<?xml ") {
            guard let end = prefix.firstIndex(of: ">") else { throw WorkbookIssue.invalid }
            let declaration = prefix[..<end].lowercased().filter { !$0.isWhitespace }
            guard !declaration.contains("encoding=") || declaration.contains("encoding=\"utf-8\"")
                    || declaration.contains("encoding='utf-8'") else { throw WorkbookIssue.invalid }
        }
        self.root = root
        visitor = visit
        super.init()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        let success = parser.parse()
        if let failure { throw failure }
        guard success, parser.parserError == nil, count > 0, depth == 0 else { throw WorkbookIssue.invalid }
    }

    private func send(_ parser: XMLParser, _ event: Event) {
        guard failure == nil else { return }
        do {
            try Task.checkCancellation()
            try visitor(path, event)
        } catch {
            failure = error
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard failure == nil else { return }
        let uri = namespaceURI ?? ""
        if depth == 0 { namespace = uri }
        guard (depth > 0 || name == root), name.utf8.count <= 128, depth < 48, count < 160_000,
              !path.hasSuffix("/t"), !path.hasSuffix("/v") else {
            failure = WorkbookIssue.invalid
            parser.abortParsing()
            return
        }
        depth += 1
        count += 1
        // 扩展命名空间中的同名单元格、值和关系不能覆盖原始工作表。
        path += "/" + (uri == namespace ? name : "*")
        value = ""
        send(parser, .open(attributes))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard failure == nil, path.hasSuffix("/t") || path.hasSuffix("/v") else { return }
        guard value.utf8.count + string.utf8.count <= 4_096 else {
            failure = WorkbookIssue.large
            parser.abortParsing()
            return
        }
        value += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard let text = String(data: CDATABlock, encoding: .utf8) else {
            failure = WorkbookIssue.invalid
            parser.abortParsing()
            return
        }
        self.parser(parser, foundCharacters: text)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard failure == nil, let split = path.lastIndex(of: "/") else { return }
        send(parser, .close(value))
        path.removeSubrange(split...)
        depth -= 1
        value = ""
    }
}

/// 工作表顺序来自 workbook.xml，文件位置由关系 ID 决定，不能按 sheet1、sheet2 猜测。
private struct WorkbookParts {
    let sheets: [(name: String, path: String)]
    let strings: [String]
    let plainNumberStyles: [Bool]

    init(_ archive: WorkbookZIP) throws {
        var links: [String: String] = [:]
        var stringsPath: String?, formatsPath: String?
        var ids = Set<String>()
        _ = try WorkbookXML(archive.part("xl/_rels/workbook.xml.rels"), root: "Relationships") { path, event in
            guard path == "/Relationships/Relationship", case .open(let attrs) = event else { return }
            guard let id = attrs["Id"], !id.isEmpty, ids.insert(id).inserted,
                  let target = attrs["Target"], (attrs["TargetMode"] ?? "Internal") == "Internal",
                  let uri = attrs["Type"], let type = uri.split(separator: "/").last else { throw WorkbookIssue.invalid }
            let part = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard part.hasPrefix("xl/"), WorkbookZIP.safePath(part) else { throw WorkbookIssue.invalid }
            guard uri == "http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(type)"
                    || uri == "http://purl.oclc.org/ooxml/officeDocument/relationships/\(type)" else { return }
            switch type {
            case "worksheet":
                guard part.hasPrefix("xl/worksheets/"), part.hasSuffix(".xml") else { throw WorkbookIssue.invalid }
                links[id] = part
            case "sharedStrings":
                guard stringsPath == nil else { throw WorkbookIssue.invalid }
                stringsPath = part
            case "styles":
                guard formatsPath == nil else { throw WorkbookIssue.invalid }
                formatsPath = part
            default: break
            }
        }
        var list: [(String, String)] = []
        var names = Set<String>(), paths = Set<String>()
        _ = try WorkbookXML(archive.part("xl/workbook.xml"), root: "workbook") { path, event in
            guard path == "/workbook/sheets/sheet", case .open(let attrs) = event else { return }
            let keys = attrs.keys.filter { $0 == "id" || $0.hasSuffix(":id") }
            guard let name = attrs["name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, name.utf8.count <= 128, name.rangeOfCharacter(from: .controlCharacters) == nil,
                  names.insert(name.lowercased()).inserted, keys.count == 1, let key = keys.first,
                  let id = attrs[key], let part = links[id], paths.insert(part).inserted else { throw WorkbookIssue.invalid }
            guard names.count <= 32 else { throw WorkbookIssue.large }
            switch attrs["state"] ?? "visible" {
            case "visible": list.append((name, part))
            case "hidden", "veryHidden": break
            default: throw WorkbookIssue.invalid
            }
        }
        sheets = list
        var shared: [String] = []
        var current = ""
        if let stringsPath {
            _ = try WorkbookXML(archive.part(stringsPath), root: "sst") { path, event in
                guard case .close(let text) = event else { return }
                switch path {
                case "/sst/si/t", "/sst/si/r/t":
                    current += text
                    guard current.utf8.count <= 4_096 else { throw WorkbookIssue.large }
                case "/sst/si":
                    guard shared.count < 40_000 else { throw WorkbookIssue.large }
                    shared.append(current)
                    current = ""
                default: break // 忽略 rPh 拼音注音、字体和颜色等显示信息。
                }
            }
        }
        strings = shared
        var styleIDs: [Int] = []
        var declared: [Int: Bool] = [:]
        if let formatsPath {
            _ = try WorkbookXML(archive.part(formatsPath), root: "styleSheet") { path, event in
                guard case .open(let attrs) = event else { return }
                if path == "/styleSheet/numFmts/numFmt" {
                    guard let value = attrs["numFmtId"], let id = Int(value), id >= 0,
                          declared[id] == nil, declared.count < 4_096, let code = attrs["formatCode"] else {
                        throw WorkbookIssue.invalid
                    }
                    // 部分导出器将普通整数 0 和文本 @ 写为自定义格式。只接受内置
                    // 普通格式的等价写法，不能把日期、补零编号或带单位的值当普通整数。
                    declared[id] = ["general", "0", "0.00", "#,##0", "#,##0.00", "@"].contains(code.lowercased())
                } else if path == "/styleSheet/cellXfs/xf" {
                    guard let id = Int(attrs["numFmtId"] ?? "0"), id >= 0, styleIDs.count < 4_096 else {
                        throw WorkbookIssue.invalid
                    }
                    styleIDs.append(id)
                }
            }
        }
        plainNumberStyles = (styleIDs.isEmpty ? [0] : styleIDs).map { id in
            if id >= 164 { return declared[id] == true }
            return [0, 1, 2, 3, 4, 49].contains(id) && declared[id] != false
        }
    }
}

// MARK: - 工作表和合并单元格

private final class Worksheet {
    // 与 StudentTableImport 的 400 条安排加一行表头、60 列及 TSV 限额一致。
    private static let maxRows = 401, maxColumns = 60
    private static let maxText = 1_048_576
    private var rows = Array(repeating: Array(repeating: "", count: Worksheet.maxColumns), count: Worksheet.maxRows)
    private var columnStyles = Array(repeating: "0", count: Worksheet.maxColumns)
    private var rowStyle: String?
    private var width = 0, height = 0, textBytes = 0
    private var row = -1, column = -1
    private var attributes: [String: String] = [:]
    private var value: String?
    private var sawData = false
    private var merges: [(rows: ClosedRange<Int>, columns: ClosedRange<Int>)] = []
    private var covered = Set<Int>()

    init(_ data: Data, parts: WorkbookParts) throws {
        _ = try WorkbookXML(data, root: "worksheet") { [self] path, event in
            switch (path, event) {
            case ("/worksheet/sheetData", .open):
                guard !sawData else { throw WorkbookIssue.invalid }
                sawData = true
            case ("/worksheet/sheetData/row", .open(let attrs)):
                guard let next = Int(attrs["r"] ?? String(row + 2)), next > row + 1 else { throw WorkbookIssue.invalid }
                guard next <= Self.maxRows else { throw Self.oversize }
                row = next - 1
                column = -1
                rowStyle = attrs["s"]
                if ["true", "1"].contains(attrs["hidden"] ?? "") {
                    throw WorkbookIssue.unsupported("第 \(next) 行已隐藏。请先显示需要的行，删除其余隐藏行。")
                }
            case ("/worksheet/cols/col", .open(let attrs)):
                if ["true", "1"].contains(attrs["hidden"] ?? "") {
                    throw WorkbookIssue.unsupported("含隐藏列。请先显示需要的列，删除其余隐藏列。")
                }
                if let style = attrs["style"] {
                    guard let first = Int(attrs["min"] ?? ""), let last = Int(attrs["max"] ?? ""),
                          first > 0, last >= first else { throw WorkbookIssue.invalid }
                    if first <= Self.maxColumns {
                        for number in first...min(last, Self.maxColumns) { columnStyles[number - 1] = style }
                    }
                }
            case ("/worksheet/sheetData/row/c", .open(let attrs)):
                if let ref = attrs["r"] {
                    let index = try Self.position(ref)
                    guard index.row == row, index.column > column else { throw WorkbookIssue.invalid }
                    column = index.column
                } else {
                    column += 1
                    guard column < Self.maxColumns else { throw Self.oversize }
                }
                attributes = attrs
                value = nil
                width = max(width, column + 1)
            case ("/worksheet/sheetData/row/c/f", .open):
                throw unsupported("包含公式，无法验证缓存值。请复制结果并「选择性粘贴为值」。")
            case ("/worksheet/sheetData/row/c/v", .close(let raw)):
                guard value == nil, attributes["t"] != "inlineStr" else { throw WorkbookIssue.invalid }
                value = raw
            case ("/worksheet/sheetData/row/c/is/t", .close(let text)),
                 ("/worksheet/sheetData/row/c/is/r/t", .close(let text)):
                guard attributes["t"] == "inlineStr" else { throw WorkbookIssue.invalid }
                value = (value ?? "") + text
                guard (value?.utf8.count ?? 0) <= 4_096 else { throw Self.oversize }
            case ("/worksheet/sheetData/row/c", .close):
                let text = try cellContent(parts)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try put(text, row: row, column: column)
                }
            case ("/worksheet/mergeCells/mergeCell", .open(let attrs)):
                try addMerge(attrs["ref"] ?? "")
            default: break
            }
        }
        guard sawData else { throw WorkbookIssue.invalid }
        try resolveMerges()
    }

    private static var oversize: WorkbookIssue {
        .unsupported("请将工作表精简到 401 行、60 列、每格 4096 字节以内，文字总量不超过 1 MB。")
    }

    private func unsupported(_ reason: String) -> WorkbookIssue {
        let address = attributes["r"] ?? "第 \(row + 1) 行第 \(column + 1) 列"
        return .unsupported("\(address) \(reason)")
    }

    private static func position(_ ref: String) throws -> (row: Int, column: Int) {
        guard ref.utf8.count <= 10 else { throw oversize }
        let letters = ref.utf8.prefix { (65...90).contains($0) }
        let digits = ref.utf8.dropFirst(letters.count)
        guard !letters.isEmpty, !digits.isEmpty, digits.allSatisfy({ (48...57).contains($0) }) else {
            throw WorkbookIssue.invalid
        }
        let column = letters.reduce(0) { $0 * 26 + Int($1) - 64 }
        let row = digits.reduce(0) { $0 * 10 + Int($1) - 48 }
        guard row > 0 else { throw WorkbookIssue.invalid }
        guard row <= maxRows, column <= maxColumns else { throw oversize }
        return (row - 1, column - 1)
    }

    private func cellContent(_ parts: WorkbookParts) throws -> String {
        guard let value else { return "" }
        let raw = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        switch attributes["t"] ?? "n" {
        case "s":
            guard let index = Int(raw), parts.strings.indices.contains(index) else { throw WorkbookIssue.invalid }
            text = parts.strings[index]
        case "inlineStr", "str": text = value
        case "n":
            guard !raw.isEmpty else { return "" }
            guard let style = Int(attributes["s"] ?? rowStyle ?? columnStyles[column]),
                  parts.plainNumberStyles.indices.contains(style) else {
                throw WorkbookIssue.invalid
            }
            // Excel 的日期也是数字。只放行含义明确的普通数值格式，避免把日期序号当作节次或地点。
            guard parts.plainNumberStyles[style] else {
                throw unsupported("使用日期、时间或特殊数字格式。请把节次和周次改为文本，例如「1-2节」。")
            }
            guard raw.range(of: #"^-?[0-9]{1,15}(?:\.[0-9]{1,15})?$"#, options: .regularExpression) != nil else {
                throw unsupported("的数字无法确定原文，请改成文本。")
            }
            if let dot = raw.firstIndex(of: "."), raw[raw.index(after: dot)...].allSatisfy({ $0 == "0" }) {
                return String(raw[..<dot])
            }
            return raw
        case "d": throw unsupported("是日期。请将节次和周次改为文本后再导入。")
        case "e": throw unsupported("是 Excel 错误值，请修正后再导入。")
        default: throw unsupported("无法识别，请改成文本或普通数字。")
        }
        return text.replacingOccurrences(of: "_x000D_", with: "\r")
            .replacingOccurrences(of: "_x000A_", with: "\n")
            .replacingOccurrences(of: "_x0009_", with: "\t")
            .replacingOccurrences(of: "_x005F_", with: "_")
    }

    private func put(_ text: String, row: Int, column: Int) throws {
        textBytes += text.utf8.count - rows[row][column].utf8.count
        guard text.utf8.count <= 4_096, textBytes <= Self.maxText else { throw Self.oversize }
        rows[row][column] = text
        height = max(height, row + 1)
        width = max(width, column + 1)
    }

    private func addMerge(_ reference: String) throws {
        let ends = reference.split(separator: ":", omittingEmptySubsequences: false)
        guard ends.count == 2 else { throw WorkbookIssue.invalid }
        let first = try Self.position(String(ends[0])), last = try Self.position(String(ends[1]))
        guard first.row <= last.row, first.column <= last.column else { throw WorkbookIssue.invalid }
        let vertical = first.row...last.row, horizontal = first.column...last.column
        for r in vertical {
            for c in horizontal {
                guard covered.insert(r * Self.maxColumns + c).inserted else { throw WorkbookIssue.invalid }
            }
        }
        merges.append((vertical, horizontal))
    }

    private func resolveMerges() throws {
        guard !merges.isEmpty else { return }
        let header = rows.prefix(height).firstIndex(where: TimetableTextParser.isGridHeader)
        var days = Set<Int>()
        if let header {
            days = Set(rows[header].indices.filter { TimetableTextParser.gridWeekday(rows[header][$0]) != nil })
        }
        // 先展开竖表共用字段和节次标签。合并范围在 XML 中可以任意排序。
        var courses: [(range: ClosedRange<Int>, column: Int)] = []
        for merge in merges {
            let r = merge.rows.lowerBound, c = merge.columns.lowerBound
            for line in merge.rows {
                for index in merge.columns where line != r || index != c {
                    guard rows[line][index].isEmpty else { throw WorkbookIssue.invalid }
                }
            }
            let text = rows[r][c]
            guard !text.isEmpty else { continue }
            if let header, merge.rows.upperBound < header { continue } // 合并的标题不复制到每一列。
            if let header, !days.isDisjoint(with: merge.columns) {
                guard merge.columns.count == 1, r > header else {
                    throw WorkbookIssue.unsupported("第 \(r + 1) 行有跨列或跨表头的课程，无法确定星期。请按星期拆开。")
                }
                courses.append((merge.rows, c))
            } else if merge.columns.count == 1 {
                for line in merge.rows.dropFirst() { try put(text, row: line, column: c) }
            }
        }
        guard !courses.isEmpty, let header else { return }
        // 与随后读取 TSV 的横表解析器使用相同宽度，避免把预留的空列当成额外行头。
        let headings = Array(rows[header].prefix(width))
        let periodsByRow = rows.prefix(height).map { TimetableTextParser.gridPeriod($0, header: headings) }
        for (range, c) in courses {
            let r = range.lowerBound
            let reason = WorkbookIssue.unsupported("第 \(r + 1) 行第 \(c + 1) 列的合并节次不明确，请按连续节次拆开。")
            guard range.upperBound < periodsByRow.count else { throw reason }
            let periods = periodsByRow[range].compactMap { $0 }
            guard periods.count == range.count, let first = periods.first, let last = periods.last else { throw reason }
            let contiguous = zip(periods, periods.dropFirst()).allSatisfy { $0.end + 1 == $1.start }
            let sameLabel = first.start < first.end && periods.allSatisfy { $0.start == first.start && $0.end == first.end }
            guard contiguous || sameLabel else { throw reason }
            let text = rows[r][c]
            if TimetableTextParser.cellContainsPeriod(text) {
                guard let explicit = TimetableTextParser.parsePeriods(text),
                      explicit.start == first.start, explicit.end == last.end else { throw reason }
            } else {
                // 使用 parseGrid 已有的跨行节次约定，保证整格只生成一次课。
                try put(text + "\n第\(first.start)-\(last.end)节", row: r, column: c)
            }
        }
    }

    func tsv() throws -> String? {
        guard height > 0 else { return nil }
        func quote(_ text: String) -> String {
            guard text.contains("\t") || text.contains("\"") || text.contains(where: \.isNewline) else { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let result = rows.prefix(height).map { $0.prefix(width).map(quote).joined(separator: "\t") }.joined(separator: "\n")
        guard result.utf8.count <= Self.maxText else { throw Self.oversize }
        return result
    }
}
