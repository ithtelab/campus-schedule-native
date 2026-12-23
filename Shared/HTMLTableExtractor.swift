import Foundation

/// 提取网页和离线 HTML 中可见的课表。这里只读取结构，不执行脚本、不加载资源。
public enum HTMLTableExtractor {
    struct Table {
        var rows: [[String]] = []
        var warnings: [String] = []
    }

    struct Page {
        var tables: [Table] = []
        var text = ""
        var scripts: [String] = []
        var hasJSONScript = false
        var hasPre = false
        var hasFrames = false
        var suppressedSource = false
        var issue: String?
    }

    public static func extractTables(from html: String) -> [[[String]]] {
        page(in: html).tables.map(\.rows)
    }

    static func cellText(_ html: String) -> String { page(in: html).text }

    // 注释和原始文本元素一次读完，不能让脚本字符串、iframe 的备用内容或属性里的标签进入表格。
    private static let tokens = try? NSRegularExpression(pattern:
        #"(?is)<!--.*?(?:-->|\z)|<![^>]*>|<(script|style|iframe|textarea|noscript|title)(?=[\s/>])((?:[^<>"']++|"[^"]*"|'[^']*')*+)>(.*?)(?:</\1\s*>|\z)|<(/?)([a-z][a-z0-9:_-]*)(?=[\s/>])((?:[^<>"']++|"[^"]*"|'[^']*')*+)>"#)
    private static let attributes = try? NSRegularExpression(pattern:
        #"([^\s"'=<>/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+)))?"#)
    private static let structuralAttributes: Set<String> = [
        "hidden", "aria-hidden", "style", "class", "id", "type", "src", "media",
        "rowspan", "colspan", "data-frame-skipped", "open", "width", "height"
    ]
    private static let emptyTags: Set<String> = [
        "area", "base", "br", "col", "embed", "frame", "hr", "img", "input", "link", "meta",
        "param", "source", "track", "wbr"
    ]
    private static let lineBreaks: Set<String> = [
        "p", "div", "br", "hr", "li", "span", "section", "article", "header", "footer",
        "h1", "h2", "h3", "h4", "tr", "table", "pre"
    ]

    private static func fields(_ source: String) -> [String: String] {
        guard !source.isEmpty, let attributes else { return [:] }
        let raw = source as NSString
        var result: [String: String] = [:]
        for attribute in attributes.matches(in: source, range: NSRange(location: 0, length: raw.length)) {
            let key = raw.substring(with: attribute.range(at: 1)).lowercased()
            guard structuralAttributes.contains(key), result[key] == nil else { continue }
            if ["src", "hidden", "open", "data-frame-skipped"].contains(key) {
                result[key] = ""
                continue
            }
            let value = (2...4).map { attribute.range(at: $0) }.first { $0.location != NSNotFound }
            let text = value.map { raw.substring(with: $0) } ?? ""
            result[key] = text.contains("&") ? decodeEntities(text) : text
        }
        return result
    }

    private static func hiddenStyle(_ style: String) -> Bool {
        for rule in style.lowercased().split(separator: ";") {
            let value = rule.filter { !$0.isWhitespace }.replacingOccurrences(of: "!important", with: "")
            if ["display:none", "visibility:hidden", "visibility:collapse", "content-visibility:hidden"].contains(value) { return true }
            if value.hasPrefix("opacity:"), Double(value.dropFirst(8)) == 0 { return true }
        }
        return false
    }

    /// 浏览器已将计算样式标在副本上。离线文件只补充可直接确定的类名和 ID，
    /// 不推断外链、打印样式、复合选择器或条件规则。
    private static func hiddenSelectors(_ css: String) -> Set<String> {
        let rules = css.replacingOccurrences(of: #"(?s)/\*.*?\*/"#, with: "", options: .regularExpression)
        guard !rules.contains("@") else { return [] }
        var selectors: Set<String> = []
        for rule in rules.split(separator: "}") {
            let parts = rule.split(separator: "{", maxSplits: 1)
            guard parts.count == 2, hiddenStyle(String(parts[1])) else { continue }
            for item in parts[0].split(separator: ",") {
                let value = item.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.range(of: #"^(?:[a-zA-Z][a-zA-Z0-9-]*)?[.#][\w-]+$"#, options: .regularExpression) != nil {
                    selectors.insert(value)
                }
            }
        }
        return selectors
    }

    private static func isHidden(_ attributes: [String: String], tag: String, selectors: Set<String>) -> Bool {
        if attributes["hidden"] != nil ||
            attributes["aria-hidden"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "true" { return true }
        if let style = attributes["style"], hiddenStyle(style) { return true }
        if (tag == "details" || tag == "dialog") && attributes["open"] == nil { return true }
        if tag == "frame" || tag == "iframe" {
            for dimension in ["width", "height"] {
                if let value = attributes[dimension]?.trimmingCharacters(in: .whitespacesAndNewlines),
                   Int(value) == 0 { return true }
            }
        }
        guard !selectors.isEmpty else { return false }
        func matches(_ value: String) -> Bool { selectors.contains(value) || selectors.contains(tag + value) }
        if let id = attributes["id"], matches("#" + id) { return true }
        return attributes["class"]?.split(whereSeparator: \.isWhitespace).contains { matches("." + String($0)) } == true
    }

    static func page(in html: String) -> Page {
        var page = Page()
        guard let tokens, html.utf8.count <= 4 * 1024 * 1024 else {
            page.issue = "页面内容过大，请切到单独的课表页后重试。"
            return page
        }
        let raw = html as NSString
        var tables: [TableBuilder] = [], stack: [TableBuilder] = []
        var cursor = 0, hiddenTag = "", hiddenDepth = 0
        var seenDocument = false, legacyHiddenFrame = false, inParagraph = false
        var hiddenStyles: Set<String> = []

        func append(_ text: String) {
            guard hiddenDepth == 0, !text.isEmpty else { return }
            page.text += text
            stack.last?.cell?.text += text
        }

        tokens.enumerateMatches(in: html, range: NSRange(location: 0, length: raw.length)) { match, _, stop in
            guard let match else { return }
            if hiddenDepth == 0, cursor < match.range.location {
                append(raw.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            cursor = NSMaxRange(match.range)
            func capture(_ index: Int) -> String {
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : raw.substring(with: range)
            }
            let isRaw = match.range(at: 1).location != NSNotFound
            let tag = capture(isRaw ? 1 : 5).lowercased()
            guard !tag.isEmpty else { return }
            let closing = !isRaw && !capture(4).isEmpty
            let isFrame = tag == "iframe" || tag == "frame"
            let attributes = closing ? [:] : fields(capture(isRaw ? 2 : 6))
            // 旧版 WebView 将未标记来源的子页直接拼在主页面后。若存在隐藏 frame，
            // 无法证明余下文档来自哪个 frame，只使用能够确认的主页面。
            let legacyChild = tag == "html" && seenDocument && legacyHiddenFrame
            if tag == "html" && !closing { seenDocument = true; hiddenStyles.removeAll() }
            let hide = !closing && (legacyChild || tag == "template" || tag == "object"
                || isHidden(attributes, tag: tag, selectors: hiddenStyles))
            if isFrame && !closing {
                page.hasFrames = true
                if (hide || hiddenDepth > 0) && attributes["data-frame-skipped"] == nil { legacyHiddenFrame = true }
            }
            if hiddenDepth > 0 || hide {
                if !closing && (["table", "script", "pre", "tr", "td", "th", "html"].contains(tag)
                    || (stack.last?.cell != nil && !emptyTags.contains(tag))) {
                    page.suppressedSource = true
                }
                if hiddenDepth == 0 {
                    // 隐藏的星期或课程仍占据源表中的一列。不能把旁边可见的课左移一天。
                    if tag == "td" || tag == "th" {
                        stack.last?.startCell(attributes)
                        stack.last?.endCell()
                    } else if tag == "tr" {
                        stack.last?.startRow(hidden: true)
                        stack.last?.endRow()
                    }
                    if !isRaw && !emptyTags.contains(tag) { hiddenTag = tag; hiddenDepth = 1 }
                } else if tag == hiddenTag {
                    hiddenDepth += closing ? -1 : 1
                }
                return
            }
            if isRaw {
                if tag == "style", ["", "all", "screen"].contains(attributes["media"]?.lowercased() ?? "") {
                    hiddenStyles.formUnion(hiddenSelectors(capture(3)))
                }
                if tag == "script", attributes["src"] == nil {
                    guard NSMaxRange(match.range(at: 3)) < cursor else { page.suppressedSource = true; return }
                    let type = (attributes["type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if type == "application/json" { page.hasJSONScript = true }
                    else if ["", "text/javascript", "application/javascript", "module"].contains(type) {
                        page.scripts.append(capture(3))
                    }
                }
                return
            }
            if tag == "pre" && !closing { page.hasPre = true }
            if tag == "p" { inParagraph = !closing }
            if ["table", "tr", "td", "th"].contains(tag) { inParagraph = false }
            // 办公软件另存为 HTML 时常把「1」「班」、数字与「周」分别套上字体 span。
            // 段落内部这些行内标签没有换行含义，段落和 br 仍保留课程与字段边界。
            if tag == "span" && inParagraph && !stack.isEmpty { return }
            if tag == "span", stack.isEmpty { append(" ") }
            else if lineBreaks.contains(tag) { append("\n") }
            switch tag {
            case "table":
                if closing { _ = stack.popLast() }
                else {
                    guard tables.count < 64 else {
                        page.issue = "页面表格过多，请单独打开本学期的课表后再提取。"
                        stop.pointee = true
                        return
                    }
                    let table = TableBuilder()
                    tables.append(table)
                    stack.append(table)
                }
            case "thead", "tbody", "tfoot":
                stack.last?.endRow()
                stack.last?.group += 1
            case "tr":
                if closing { stack.last?.endRow() } else { stack.last?.startRow() }
            case "td", "th":
                if closing { stack.last?.endCell(); page.text += " " }
                else { stack.last?.startCell(attributes) }
            default: break
            }
        }
        if page.issue != nil { return page }
        if !stack.isEmpty {
            page.issue = "表格没有完整加载，请等待课表显示完成或重新导出文件。"
            return page
        }
        if hiddenDepth != 0 { page.suppressedSource = true }
        if cursor < raw.length, hiddenDepth == 0 { append(raw.substring(from: cursor)) }
        page.text = cleanText(page.text)
        page.tables = tables.map { $0.build() }.filter { !$0.rows.isEmpty || !$0.warnings.isEmpty }
        return page
    }

    private struct Cell {
        var text = ""
        var rows = 1
        var columns = 1
    }

    private struct Row {
        var group: Int
        var hidden: Bool
        var cells: [Cell] = []
    }

    /// 外层布局表格和嵌套课表分别累积，内层表头及文字不重复进入外层的单元格。
    private final class TableBuilder {
        var group = 0
        var cell: Cell?
        private var row: Row?
        private var source: [Row] = []
        private var table = Table()

        func startRow(hidden: Bool = false) {
            endRow()
            row = Row(group: group, hidden: hidden)
        }

        func endRow() {
            endCell()
            guard let row else { return }
            if source.count < 2_000 { source.append(row) }
            else { warn("表格超过 2000 行，请单独导出本学期课表。") }
            self.row = nil
        }

        func startCell(_ attributes: [String: String]) {
            endCell()
            guard row != nil else { return }
            func span(_ key: String, minimum: Int) -> Int {
                guard let value = attributes[key] else { return 1 }
                guard let count = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)),
                      (minimum...64).contains(count) else {
                    warn("第 \(source.count + 1) 行的合并范围无效，请核对原表。")
                    return 1
                }
                return count
            }
            cell = Cell(rows: span("rowspan", minimum: 0), columns: span("colspan", minimum: 1))
        }

        func endCell() {
            guard var cell else { return }
            cell.text = cleanText(cell.text)
            if let count = row?.cells.count, count < 64 { row?.cells.append(cell) }
            else { warn("第 \(source.count + 1) 行的列数超出范围，请核对原表。") }
            self.cell = nil
        }

        private func warn(_ message: String) {
            if table.warnings.count < 8, !table.warnings.contains(message) { table.warnings.append(message) }
        }

        func build() -> Table {
            endRow()
            var spans: [(row: Int, column: Int, height: Int, width: Int)] = []
            var carried: [Int: (text: String, end: Int)] = [:]
            var groupEnd = 0
            for (index, row) in source.enumerated() {
                if index == groupEnd {
                    carried.removeAll()
                    while groupEnd < source.count && source[groupEnd].group == row.group { groupEnd += 1 }
                }
                carried = carried.filter { $0.value.end > index }
                var current = carried.mapValues(\.text)
                var column = 0
                for cell in row.cells {
                    while current[column] != nil { column += 1 }
                    let endColumn = column + cell.columns
                    guard endColumn <= 64, !(column..<endColumn).contains(where: { current[$0] != nil }) else {
                        warn("第 \(index + 1) 行的合并列重叠或超出范围，请核对原表。")
                        break
                    }
                    // rowspan=0 表示本行组的剩余行。普通 rowspan 也不能穿过 tbody 边界。
                    let end = cell.rows == 0 ? groupEnd : min(groupEnd, index + cell.rows)
                    if index + cell.rows > groupEnd {
                        warn("第 \(index + 1) 行第 \(column + 1) 列的合并范围超过本组行数，请核对节次。")
                    }
                    for offset in column..<endColumn {
                        current[offset] = cell.text
                        if end > index + 1 { carried[offset] = (cell.text, end) }
                    }
                    if !cell.text.isEmpty, end > index + 1 || cell.columns > 1 {
                        spans.append((index, column, end - index, cell.columns))
                    }
                    column = endColumn
                }
                let width = (current.keys.max() ?? -1) + 1
                table.rows.append((0..<width).map { row.hidden ? "" : current[$0] ?? "" })
            }
            guard let header = table.rows.firstIndex(where: TimetableTextParser.isGridHeader) else { return table }
            let headings = table.rows[header]
            let weekdays = Set(headings.indices.filter { TimetableTextParser.gridWeekday(headings[$0]) != nil })
            normalizeDayParts(after: header, weekdays: weekdays)
            guard !spans.isEmpty else { return table }
            let periods = table.rows.map { TimetableTextParser.gridPeriod($0, header: headings) }
            for span in spans where span.row > header {
                let columns = (span.column..<(span.column + span.width)).filter { weekdays.contains($0) }
                guard let column = columns.first, !table.rows[span.row][column].isEmpty else { continue }
                let line = "第 \(span.row + 1) 行第 \(column + 1) 列"
                let range = span.row..<(span.row + span.height)
                if span.width > 1 {
                    warn("\(line)的「\(table.rows[span.row][column].prefix(22))」横跨多列，无法确认星期。请拆分后再导入。")
                    for index in range {
                        for day in columns { table.rows[index][day] = "" }
                    }
                    continue
                }
                guard let bounds = mergedPeriods(periods[range]) else {
                    // 不连续的节次按每行保留，绝不补上缺失的课。
                    warn("\(line)的合并节次不连续或有缺失，请逐行核对。")
                    continue
                }
                let text = table.rows[span.row][column]
                if text.contains("节"), let stated = TimetableTextParser.parsePeriods(text),
                   stated.start != bounds.lowerBound || stated.end != bounds.upperBound {
                    warn("\(line)写明的节次与合并范围不同。已按格内节次预览，请核对原表。")
                }
                table.rows[span.row][column] += "\n第\(bounds.lowerBound)-\(bounds.upperBound)节"
                for index in range.dropFirst() { table.rows[index][column] = "" }
            }
            return table
        }

        /// 一个节号有时占两三行布局。只接收相同标签、相邻节次，或覆盖前面全部节次的明确总范围。
        private func mergedPeriods(_ periods: ArraySlice<(start: Int, end: Int)?>) -> ClosedRange<Int>? {
            guard let entry = periods.first, let first = entry else { return nil }
            var previous = first
            for period in periods.dropFirst() {
                guard let period else { return nil }
                if period.start == previous.start && period.end == previous.end { continue }
                guard period.start == previous.end + 1 ||
                        (period.start == first.start && period.end > previous.end) else { return nil }
                previous = period
            }
            return first.start...previous.end
        }

        /// 有的课表在每个时段都从 1 开始编号。只有上午起、各段连续且原表逐节完整时才接排。
        private func normalizeDayParts(after header: Int, weekdays: Set<Int>) {
            let headings = table.rows[header]
            let labels = ["上午", "下午", "晚上"]
            let other = headings.indices.filter { !weekdays.contains($0) }
            let indices = (header + 1)..<table.rows.count
            var groups: [(label: Int, rows: [Int])] = []
            var marker: Int?
            var complete = true
            for index in indices {
                let row = table.rows[index]
                let parts = other.compactMap { column -> (Int, Int)? in
                    guard row.indices.contains(column), row[column].utf8.count <= 24,
                          let label = labels.firstIndex(of: row[column].filter { !$0.isWhitespace }) else { return nil }
                    return (column, label)
                }
                guard let (column, label) = parts.first else { complete = false; continue }
                if parts.count != 1 || (marker != nil && marker != column) { complete = false }
                marker = column
                table.rows[index][column] = labels[label]
                if groups.last?.label != label { groups.append((label, [])) }
                groups[groups.count - 1].rows.append(index)
            }
            var previousEnd = 0, reset: Int?
            for group in groups {
                let periods = group.rows.compactMap { TimetableTextParser.gridPeriod(table.rows[$0], header: headings) }
                if group.label > 0, periods.contains(where: { $0.start == 1 || $0.start <= previousEnd }) {
                    reset = group.rows.first
                    break
                }
                previousEnd = max(previousEnd, periods.map(\.end).max() ?? 0)
            }
            guard let reset else { return }
            var offset = 0, changes: [(Int, Int, Int)] = [], report: [String] = []
            for (rank, group) in groups.enumerated() {
                guard rank == group.label else { complete = false; break }
                for (position, index) in group.rows.enumerated() {
                    let row = table.rows[index]
                    guard let column = TimetableTextParser.gridPeriodColumn(row, header: headings),
                          let actual = TimetableTextParser.parsePeriods(row[column]),
                          actual.start == position + 1, actual.end == actual.start else {
                        complete = false
                        break
                    }
                    if rank > 0 {
                        // 同一格又自行标注了节次时无法知道使用的是局部还是全天编号。
                        if weekdays.contains(where: { row.indices.contains($0) && TimetableTextParser.cellContainsPeriod(row[$0]) }) {
                            complete = false
                            break
                        }
                        changes.append((index, column, offset + actual.start))
                    }
                }
                report.append("\(labels[group.label]) \(offset + 1)–\(offset + group.rows.count) 节")
                offset += group.rows.count
            }
            guard complete, offset <= 20 else {
                warn("第 \(reset + 1) 行起分时段编号，无法确认连续节次。这部分暂未导入，请先把节次改为全天连续编号。")
                for index in reset..<table.rows.count {
                    for column in weekdays where table.rows[index].indices.contains(column) {
                        table.rows[index][column] = ""
                    }
                }
                return
            }
            for (row, column, period) in changes { table.rows[row][column] = "第\(period)节" }
            warn("原表各时段都从第 1 节开始，已按表内顺序接排为\(report.joined(separator: "、"))。请对照学校作息核对。")
        }
    }

    private static func cleanText(_ text: String) -> String {
        let decoded = text.contains("&") ? decodeEntities(text) : text
        return decoded.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// 只解码一层 HTML 实体。教务系统常用空格实体占位，也可能用十六进制表示汉字。
    private static let entities = try? NSRegularExpression(pattern: #"&(nbsp|lt|gt|quot|apos|amp|#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7});"#)
    private static let named = ["nbsp": " ", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "amp": "&"]

    static func decodeEntities(_ text: String) -> String {
        guard let entities else { return text }
        let source = text as NSString
        var result = "", cursor = 0
        for match in entities.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let body = source.substring(with: match.range(at: 1))
            let decoded: String
            if let value = named[body] { decoded = value }
            else {
                let hex = body.hasPrefix("#x") || body.hasPrefix("#X")
                guard let code = UInt32(body.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                      let scalar = Unicode.Scalar(code) else { continue }
                decoded = String(scalar)
            }
            result += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            result += decoded
            cursor = NSMaxRange(match.range)
        }
        return result + source.substring(from: cursor)
    }
}
