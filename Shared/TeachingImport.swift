import CoreFoundation
import Foundation

struct TeachingImportRow: Equatable, Sendable {
    let course: ParsedCourse
    let teaching: TeachingAssignment
}

/// Strict, row-oriented template. In contrast to the flexible school-page
/// parser, no partial row, default time or clipped week list is acceptable.
enum TeachingImport {
    static let maximumBytes = 1_048_576
    static let maximumRows = 400
    static let maximumWeeks = 53
    static let maximumPeriods = 20

    /// Minimum bounds for the whole file. Never shrink the existing calendar.
    struct Recovery: Equatable, Sendable {
        let totalWeeks: Int
        let periodCount: Int
    }

    struct Issue: LocalizedError, Equatable, Sendable {
        let line: Int?
        let message: String
        let recovery: Recovery?
        init(_ message: String, line: Int? = nil, recovery: Recovery? = nil) {
            self.line = line
            self.message = message
            self.recovery = recovery
        }
        var errorDescription: String? {
            guard let line else { return message }
            return "第 \(line) 行，\(message)"
        }
    }

    private enum Column: String, CaseIterable {
        case title = "课程名称", groups = "教学班", weekday = "星期"
        case start = "开始节", end = "结束节", weeks = "周次", room = "地点"
        case campus = "校区", code = "教学任务编号"

        var required: Bool { self != .campus && self != .code }

        static func matching(_ value: String) -> Self? {
            switch value {
            case "课程名", "课程": .title
            case "班级", "授课班级": .groups
            case "星期几": .weekday
            case "起始节", "开始节次", "起始节次": .start
            case "结束节次", "终止节": .end
            case "上课周次", "授课周次": .weeks
            case "教室", "上课地点": .room
            case "任务编号", "教学任务号": .code
            default: Self(rawValue: value)
            }
        }
    }

    static func template(tabSeparated: Bool) -> Data {
        let header = Column.allCases.map(\.rawValue).joined(separator: tabSeparated ? "\t" : ",")
        return Data(("\u{FEFF}" + header + "\r\n").utf8)
    }

    static func decoded(_ data: Data) throws -> String {
        guard data.count <= maximumBytes else { throw Issue("文件超过 1 MB，请按学期拆分后导入。") }
        let isUTF16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let text = String(data: data, encoding: isUTF16 ? .utf16 : .utf8)
            ?? (isUTF16 ? nil : String(data: data, encoding: gb)),
            !text.contains("\0") else {
            throw Issue("无法读取文本，请将表格另存为 UTF-8 编码的 CSV 或 TSV 文件。")
        }
        guard text.contains(where: { !$0.isWhitespace && $0 != "\u{FEFF}" }) else {
            throw Issue("文件为空，请先填写授课安排。")
        }
        return text
    }

    static func parse(_ text: String, totalWeeks: Int, periodCount: Int) throws -> [TeachingImportRow] {
        guard (1...maximumWeeks).contains(totalWeeks), (1...maximumPeriods).contains(periodCount) else {
            throw Issue("请先在「学期与作息」核对总周数和节次数。")
        }
        guard text.utf8.count <= maximumBytes else { throw Issue("内容超过 1 MB，请分批导入。") }
        guard !text.contains("\0") else { throw Issue("内容中有无法识别的字符，请检查文件编码。") }
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let rows = try records(source)
        guard let first = rows.first else { throw Issue("请先选取文件或粘贴授课安排。") }
        let header = first.fields.map(Column.matching)
        let hasHeader = header.compactMap { $0 }.count >= 2
        let columns: [Column]
        if hasHeader {
            columns = header.compactMap { $0 }
            guard columns.count == first.fields.count, Set(columns).count == columns.count else {
                throw Issue("表头有未识别、空白或重复的列，请核对空白模板。", line: first.line)
            }
            if let missing = Column.allCases.first(where: { $0.required && !columns.contains($0) }) {
                throw Issue("表头缺少「\(missing.rawValue)」列。", line: first.line)
            }
        } else {
            columns = Column.allCases
        }
        let body = rows.dropFirst(hasHeader ? 1 : 0)
        guard !body.isEmpty else { throw Issue("只有表头，请从第二行开始填写授课安排。") }
        guard body.count <= maximumRows else { throw Issue("一次最多导入 \(maximumRows) 行，请分批导入。") }
        // Validate the entire template before asking for a schedule change.
        // A malformed later row must not lead to an unnecessary calendar edit.
        var firstOverflow: Int?
        var neededWeeks = totalWeeks
        var neededPeriods = periodCount
        let result = try body.map { row in
            try Task.checkCancellation()
            let values = row.fields
            guard values.count <= columns.count, !columns.dropFirst(values.count).contains(where: \.required) else {
                throw Issue("列数与模板不符。合班请用「/」，周次请用顿号分隔。", line: row.line)
            }
            let fields = Dictionary(uniqueKeysWithValues: zip(columns, values))
            for column in columns where column.required && fields[column, default: ""].isEmpty {
                throw Issue("请填写「\(column.rawValue)」。", line: row.line)
            }
            guard let weekday = day(fields[.weekday, default: ""]) else {
                throw Issue("星期请填周一至周日，或 1 至 7。", line: row.line)
            }
            guard let start = period(fields[.start, default: ""]),
                  let end = period(fields[.end, default: ""]), start <= end else {
                throw Issue("节次应为正整数，结束节不能早于开始节。", line: row.line)
            }
            guard end <= maximumPeriods else {
                throw Issue("每天最多 \(maximumPeriods) 节，请核对开始节和结束节。", line: row.line)
            }
            guard let schedule = weekSet(fields[.weeks, default: ""], totalWeeks: totalWeeks) else {
                throw Issue("周次应在第 1 至 \(maximumWeeks) 周内，可填「每周」「单周」「双周」或具体范围。", line: row.line)
            }
            if end > periodCount || schedule.requiredWeeks > totalWeeks {
                if firstOverflow == nil { firstOverflow = row.line }
                neededPeriods = max(neededPeriods, end)
                neededWeeks = max(neededWeeks, schedule.requiredWeeks)
            }
            let assignment = TeachingAssignment(groups: TeachingAssignment.parseGroups(fields[.groups, default: ""]),
                                                campus: fields[.campus, default: ""], taskCode: fields[.code, default: ""])
            guard !assignment.groups.isEmpty, assignment.isValid else {
                throw Issue("请填写教学班，合班用「/」分隔。", line: row.line)
            }
            let course = ParsedCourse(title: fields[.title, default: ""], room: fields[.room, default: ""],
                                      weekday: weekday, startPeriod: start, endPeriod: end, weeks: schedule.weeks)
            return TeachingImportRow(course: course, teaching: assignment)
        }
        if let firstOverflow {
            let bounds = Recovery(totalWeeks: neededWeeks, periodCount: neededPeriods)
            var changes: [String] = []
            if neededWeeks > totalWeeks { changes.append("学期从 \(totalWeeks) 周延至 \(neededWeeks) 周") }
            if neededPeriods > periodCount { changes.append("每天的节次从 \(periodCount) 节增至 \(neededPeriods) 节") }
            let message = "授课安排超出当前范围。导入前，请将" + changes.joined(separator: "，") + "。"
            throw Issue(message, line: firstOverflow, recovery: bounds)
        }
        return result
    }

    private struct Record {
        let line: Int
        let fields: [String]
    }

    /// Quoted commas, escaped quotes and pasted multiline cells retain their
    /// boundaries. A malformed row blocks the entire preview.
    private static func records(_ text: String) throws -> [Record] {
        let first = text.drop(while: \.isWhitespace).prefix(while: { !$0.isNewline })
        let separator: Character = first.contains("\t") ? "\t" : ","
        var rows = [Record]()
        var fields = [String]()
        var field = ""
        var quoted = false
        var closedQuote = false
        var line = 1
        var rowStart = 1

        func appendField() throws {
            guard fields.count < Column.allCases.count, field.utf8.count <= 4096 else {
                throw Issue("列数超出模板或单元格过长。含英文逗号的内容请用双引号括起。", line: rowStart)
            }
            fields.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            field = ""
            closedQuote = false
        }

        func appendRow() throws {
            try appendField()
            if fields.contains(where: { !$0.isEmpty }) {
                guard rows.count <= maximumRows else { throw Issue("一次最多导入 \(maximumRows) 行，请分批导入。") }
                rows.append(Record(line: rowStart, fields: fields))
            }
            fields = []
        }

        for character in text {
            if quoted {
                if character == "\"" { quoted = false; closedQuote = true }
                else if character.isNewline { field.append("\n"); line += 1 }
                else { field.append(character) }
            } else if character == separator {
                try appendField()
            } else if character.isNewline {
                try appendRow()
                line += 1
                rowStart = line
            } else if character == "\"" {
                if closedQuote { field.append("\"") }
                else if !field.isEmpty { throw Issue("请核对单元格的双引号。", line: rowStart) }
                quoted = true
                closedQuote = false
            } else if closedQuote {
                if !character.isWhitespace { throw Issue("双引号后出现多余字符。", line: rowStart) }
            } else {
                field.append(character)
            }
        }
        if quoted { throw Issue("单元格缺少结束双引号。", line: rowStart) }
        try appendRow()
        return rows
    }

    private static func compact(_ value: String) -> String {
        let source = value.folding(options: .widthInsensitive, locale: Locale(identifier: "zh_CN"))
        var result = ""
        var gap = false
        for character in source {
            if character.isWhitespace { gap = true; continue }
            // Never turn a list pasted as "1 3" into week 13.
            if gap, result.last?.isNumber == true, character.isNumber { return "" }
            result.append(character)
            gap = false
        }
        return result
    }

    private static func day(_ value: String) -> Int? {
        var raw = compact(value)
        for prefix in ["星期", "周", "礼拜"] where raw.hasPrefix(prefix) {
            raw.removeFirst(prefix.count)
            break
        }
        if let number = positive(raw), number <= 7 { return number - 1 }
        if raw == "天" { return 6 }
        return ["一", "二", "三", "四", "五", "六", "日"].firstIndex(of: raw)
    }

    private static func positive(_ value: String) -> Int? {
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(value), number > 0 else { return nil }
        return number
    }

    private static func period(_ value: String) -> Int? {
        var raw = compact(value)
        if raw.hasPrefix("第") { raw.removeFirst() }
        if raw.hasSuffix("节") { raw.removeLast() }
        return positive(raw)
    }

    private static func weekSet(_ value: String, totalWeeks: Int) -> (weeks: Set<Int>, requiredWeeks: Int)? {
        let raw = compact(value)
        if ["每周", "全周", "整学期", "全学期"].contains(raw) { return (Set(1...totalWeeks), totalWeeks) }
        if ["单周", "双周"].contains(raw) {
            let limit = max(totalWeeks, raw == "双周" ? 2 : 1)
            let result = Set((1...limit).filter { $0.isMultiple(of: 2) == (raw == "双周") })
            return (result, limit)
        }

        var requiredWeeks = 1
        var result = Set<Int>()
        let pieces = raw.split(omittingEmptySubsequences: false) { ",、;".contains($0) }
        for piece in pieces {
            var segment = String(piece)
            if segment.hasSuffix("周") { segment.removeLast() }
            var even: Bool?
            for marker in ["(单周)", "(双周)", "(单)", "(双)", "单", "双"] where segment.hasSuffix(marker) {
                even = marker.contains("双")
                segment.removeLast(marker.count)
                break
            }
            if segment.hasSuffix("周") { segment.removeLast() }
            if segment.hasPrefix("第") { segment.removeFirst() }
            let edges = segment.split(omittingEmptySubsequences: false) { "-~–—至".contains($0) }
            guard (1...2).contains(edges.count), let lower = positive(String(edges[0])),
                  let upper = positive(String(edges[edges.count - 1])), lower <= upper, upper <= maximumWeeks else { return nil }
            // "1-22周(单)" still declares a 22-week range, even if the last lecture is in week 21.
            requiredWeeks = max(requiredWeeks, upper)
            let weeks = (lower...upper).filter { week in
                even.map { week.isMultiple(of: 2) == $0 } ?? true
            }
            guard !weeks.isEmpty else { return nil }
            result.formUnion(weeks)
        }
        return result.isEmpty ? nil : (result, requiredWeeks)
    }
}
