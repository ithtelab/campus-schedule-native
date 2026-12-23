import Foundation

/// 一条安排占一行的学生课表。横向课表、逐行描述仍交给 TimetableTextParser。
enum StudentTableImport {
    typealias Numbering = AcademicSystemProfile.WeekdayNumbering
    private static let maximumRows = 400

    struct Issue: LocalizedError, Sendable {
        let line: Int?
        let message: String

        init(_ message: String, line: Int? = nil) {
            self.line = line
            self.message = message
        }

        var errorDescription: String? {
            guard let line else { return message }
            return "第 \(line) 行，\(message)"
        }
    }

    enum Field: String, CaseIterable, Sendable {
        case title = "课程名称", weekday = "星期", start = "开始节", end = "结束节"
        case periods = "节次", weeks = "周次", teacher = "教师", room = "地点"

        static func matching(_ label: String) -> Self? {
            let key = label.folding(options: .widthInsensitive, locale: nil)
                .lowercased().filter { !$0.isWhitespace && $0 != "_" }
            switch key {
            case "课程名称", "课名", "课程名", "课程", "名称", "科目", "course", "coursename", "title", "name": return .title
            case "星期", "星期几", "上课星期", "上课日", "周几", "weekday", "day", "dayofweek": return .weekday
            case "开始节数", "开始节", "起始节", "起始节次", "开始节次", "首节", "start", "startperiod": return .start
            case "结束节数", "结束节", "结束节次", "终止节", "终止节次", "末节", "end", "endperiod": return .end
            case "节次", "上课节次", "起止节次", "节数", "period", "periods": return .periods
            case "周次", "上课周", "上课周次", "教学周", "周数", "week", "weeks": return .weeks
            case "教师", "老师", "任课教师", "授课教师", "教师姓名", "teacher", "teachername": return .teacher
            case "地点", "上课教室", "上课地点", "场地", "教室", "room", "location", "classroom": return .room
            default: return nil
            }
        }
    }

    struct Mapping: Equatable, Sendable {
        var hasHeader: Bool
        var combinedPeriods: Bool
        var columns: [Field: Int]

        var required: [Field] {
            combinedPeriods ? [.title, .weekday, .periods, .weeks] : [.title, .weekday, .start, .end, .weeks]
        }

        var fields: [Field] { required + [.teacher, .room] }
    }

    struct Row: Sendable {
        let line: Int
        let cells: [String]
    }

    struct Table: Identifiable, Sendable {
        let id = UUID()
        let delimiter: Character
        let heading: Row?
        let rows: [Row]
        let suggestedMapping: Mapping

        var columnCount: Int { rows.first?.cells.count ?? 0 }

        func suggestion(hasHeader: Bool) -> Mapping {
            let first = rows.first?.cells ?? []
            return hasHeader ? headerMapping(first) : dataMapping(first)
        }

        func unusedColumns(_ mapping: Mapping) -> [Int] {
            let used = Set(mapping.fields.compactMap { mapping.columns[$0] })
            return (0..<columnCount).filter { !used.contains($0) }
        }

        func parse(mapping: Mapping, totalWeeks: Int, numbering: Numbering = .automatic) throws -> ParseOutcome {
            guard (1...53).contains(totalWeeks) else { throw Issue("请先在「学期与作息」核对总周数。") }
            let data = rows.dropFirst(mapping.hasHeader ? 1 : 0)
            guard !data.isEmpty else { throw Issue("只有表头，请一并复制下面的课程行。") }
            guard data.count <= maximumRows else { throw Issue("每次最多导入 \(maximumRows) 条安排，请分批导入。") }
            let missing = mapping.required.filter { mapping.columns[$0] == nil }
            if !missing.isEmpty {
                throw Issue("请选择\(missing.map(\.rawValue).joined(separator: "、"))对应的列。")
            }
            var used = Set<Int>()
            for field in mapping.fields {
                guard let column = mapping.columns[field] else { continue }
                guard (0..<columnCount).contains(column) else { throw Issue("请重新选择「\(field.rawValue)」列。") }
                guard used.insert(column).inserted else { throw Issue("第 \(column + 1) 列重复使用了。每一列只能对应一个字段。") }
            }

            let courses = try data.map { row in
                try Task.checkCancellation()
                guard row.cells.count == columnCount else {
                    throw Issue("应有 \(columnCount) 列，实际有 \(row.cells.count) 列。请保留空列，周次用「1、3、5」或 \"1,3,5\"。", line: row.line)
                }
                func value(_ field: Field) -> String {
                    guard let index = mapping.columns[field] else { return "" }
                    return row.cells[index]
                }
                func text(_ field: Field) throws -> String {
                    let raw = value(field)
                    if field != .title && ["-", "无"].contains(raw) { return "" }
                    guard raw.count <= 100, raw.rangeOfCharacter(from: .controlCharacters) == nil,
                          !raw.hasPrefix("="), !raw.hasPrefix("+"), !raw.hasPrefix("@") else {
                        throw Issue("请核对「\(field.rawValue)」，使用 100 字以内的单行文本，去掉公式。", line: row.line)
                    }
                    return raw
                }
                let title = try text(.title)
                guard title.contains(where: \.isLetter) else {
                    throw Issue("请填写课程名称，不能只填数字或符号。", line: row.line)
                }
                if !mapping.hasHeader, delimiter == ",",
                   [Field.teacher, .room, .weeks].allSatisfy({ (1...53).contains(Int(value($0)) ?? 0) }) {
                    throw Issue("教师、地点和周次可能是被逗号拆开的周次。请写成「1、3、5」或 \"1,3,5\"，若数字各有含义请补充表头。", line: row.line)
                }
                guard let day = weekday(value(.weekday), numbering: numbering) else {
                    let digits = numbering == .mondayZero ? "0 至 6" : "1 至 7"
                    throw Issue("星期请填周一至周日，或 \(digits)。", line: row.line)
                }
                let start: Int, end: Int
                if mapping.combinedPeriods {
                    guard let range = periods(value(.periods)) else {
                        throw Issue("节次请填 1 至 20 的连续课节，如「第 1-2 节」。不连续的课节请分行。", line: row.line)
                    }
                    start = range.start
                    end = range.end
                } else {
                    guard let first = periods(value(.start)), first.start == first.end,
                          let last = periods(value(.end)), last.start == last.end, first.start <= last.end else {
                        throw Issue("开始节和结束节各填 1 至 20 的一个节号，结束节不能早于开始节。", line: row.line)
                    }
                    start = first.start
                    end = last.end
                }
                let weeks = try weekSet(value(.weeks), totalWeeks: totalWeeks, line: row.line)
                return try ParsedCourse(title: title, teacher: text(.teacher), room: text(.room),
                                        weekday: day, startPeriod: start, endPeriod: end, weeks: weeks)
            }
            return ParseOutcome(courses: courses)
        }
    }

    /// 只有确定为逐行表格后，才将格式错误报告给用户，避免拦截带逗号的课程描述。
    static func inspect(_ text: String) throws -> Table? {
        let source = text.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" })
        guard let initial = source.first, !"<[{".contains(initial), !source.hasPrefix("BEGIN:") else { return nil }
        guard let delimiter = detectDelimiter(in: source) else { return nil }
        let firstCell = source.prefix(while: { !$0.isNewline && $0 != delimiter })
        if initial != "\"", isSentence(String(firstCell)) { return nil }
        var rows = try records(text, delimiter: delimiter, keepBlankRows: false)
        var heading: Row?
        // Excel 合并标题有时占据单独一行。下一行有明确字段名时才将其标为标题。
        if rows.count > 1, rows[0].cells.filter({ !$0.isEmpty }).count == 1,
           headerMapping(rows[1].cells).columns.count >= 3 {
            heading = rows.removeFirst()
        }
        guard let first = rows.first?.cells, !TimetableTextParser.isGridHeader(first) else { return nil }
        let named = headerMapping(first)
        let data = dataMapping(first)
        // 「节次、星期」可能只是最上层的合并表头，实际星期列在下方。
        // 明细中的「周三、一、二」也像三个星期，须结合已识别的节次和周次列判断。
        let layout = data.columns.isEmpty ? named : data
        for row in rows.dropFirst() where TimetableTextParser.isGridHeader(row.cells) {
            func value(_ field: Field) -> String {
                guard let index = layout.columns[field], row.cells.indices.contains(index) else { return "" }
                return row.cells[index]
            }
            guard isDay(value(.weekday)), periods(value(layout.combinedPeriods ? .periods : .start)) != nil,
                  (try? weekSet(value(.weeks), totalWeeks: 53, line: row.line)) != nil else { return nil }
        }
        let knownHeader = named.columns.count >= 2 && named.columns.keys.contains {
            [.weekday, .start, .end, .periods, .weeks].contains($0)
        }
        guard first.count >= 4 else {
            if knownHeader {
                throw Issue("请在表格中分别填写课程名称、星期、节次和周次。整学期上课请填「每周」。", line: rows.first?.line)
            }
            return nil
        }
        if !knownHeader && first.contains(where: isSentence) { return nil }
        if first.first?.hasSuffix("月") == true && first.dropFirst().allSatisfy({ $0.isEmpty || Int($0) != nil }) {
            return nil
        }
        let standardRow = !data.columns.isEmpty
        let likelyHeader = !first.contains(where: isDay)
            && first.allSatisfy { $0.isEmpty || $0.contains(where: \.isLetter) }
            && rows.dropFirst().first.map { looksLikeData($0.cells) } == true
        guard knownHeader || standardRow || likelyHeader || looksLikeData(first) else { return nil }
        let mapping = !standardRow && (knownHeader || likelyHeader) ? named : data
        return Table(delimiter: delimiter, heading: heading, rows: rows, suggestedMapping: mapping)
    }

    /// 首行可能是合并标题，只查看前两个记录。引号内的逗号、制表符和换行都是单元格内容。
    private static func detectDelimiter(in source: Substring) -> Character? {
        var commas = 0, tabs = 0, lines = 0
        var quoted = false, hasContent = false
        for character in source {
            if character == "\"" { quoted.toggle(); hasContent = true; continue }
            if quoted { continue }
            if character == "\t" { tabs += 1 }
            else if character == "," { commas += 1 }
            else if character.isNewline {
                if !hasContent { tabs = 0; commas = 0; continue }
                if tabs >= 2 || commas >= 2 || lines == 1 { break }
                lines += 1
                tabs = 0
                commas = 0
                hasContent = false
            } else if !character.isWhitespace { hasContent = true }
        }
        if tabs >= 2 { return "\t" }
        return commas >= 2 ? "," : nil
    }

    static func parse(_ text: String, totalWeeks: Int, numbering: Numbering = .automatic) throws -> ParseOutcome? {
        guard let table = try inspect(text) else { return nil }
        return try table.parse(mapping: table.suggestedMapping, totalWeeks: totalWeeks, numbering: numbering)
    }

    /// HTML 明细表也可复用此列识别逻辑，重名列保持未选中。
    static func headerMapping(_ first: [String]) -> Mapping {
        let labels = first.map(Field.matching)
        var columns = [Field: Int]()
        for field in Field.allCases {
            let matches = labels.indices.filter { labels[$0] == field }
            if matches.count == 1 { columns[field] = matches.first }
        }
        let combined = columns[.periods] != nil && columns[.start] == nil && columns[.end] == nil
        return Mapping(hasHeader: true, combinedPeriods: combined, columns: columns)
    }

    /// 无表头时只预选位置明确的格式。其余列由用户逐一对应，首行始终保留。
    private static func dataMapping(_ cells: [String]) -> Mapping {
        var columns = [Field: Int]()
        if [5, 7].contains(cells.count), isDay(cells[1]), periods(cells[2]) != nil, periods(cells[3]) != nil {
            // WakeUp 课程名称、星期、开始节数、结束节数、老师、地点、周数。
            columns = [.title: 0, .weekday: 1, .start: 2, .end: 3, .weeks: cells.count - 1]
            if cells.count == 7 { columns[.teacher] = 4; columns[.room] = 5 }
        } else if [4, 6].contains(cells.count), isDay(cells[0]), periods(cells[1]) != nil,
                  let last = cells.last, last.first?.isNumber == true || last.contains("周") || last.hasPrefix("第") {
            columns = [.weekday: 0, .periods: 1, .title: 2, .weeks: cells.count - 1]
            if cells.count == 6 { columns[.teacher] = 3; columns[.room] = 4 }
        }
        return Mapping(hasHeader: false, combinedPeriods: columns[.periods] != nil, columns: columns)
    }

    private static func looksLikeData(_ cells: [String]) -> Bool {
        guard cells.count >= 4, cells.contains(where: isDay),
              cells.contains(where: { $0.contains(where: \.isLetter) }) else { return false }
        return cells.filter { periods($0) != nil || $0.hasSuffix("周") }.count >= 2
    }

    /// 「周一 第1节 高数 1,3,5,7,9周」含数字和节次。「Mon Seminar」则可为完整的课程名。
    private static func isSentence(_ cell: String) -> Bool {
        guard cell.contains("节") || cell.contains(where: \.isNumber) else { return false }
        return !isDay(cell) && TimetableTextParser.parseWeekday(cell) != nil
    }

    private static func isDay(_ raw: String) -> Bool {
        weekday(raw, numbering: .automatic) != nil || raw == "0"
    }

    private static func weekday(_ raw: String, numbering: Numbering) -> Int? {
        var day = raw.folding(options: .widthInsensitive, locale: nil).lowercased()
        var monday = numbering == .mondayZero ? 0 : 1
        for prefix in ["星期", "礼拜", "周"] where day.hasPrefix(prefix) {
            day.removeFirst(prefix.count)
            day = day.trimmingCharacters(in: .whitespaces)
            monday = 1
            break
        }
        if day.count <= 2, day.allSatisfy(\.isNumber), let number = Int(day),
           (monday...(monday + 6)).contains(number) { return number - monday }
        switch day {
        case "一", "mon", "monday": return 0
        case "二", "tue", "tuesday": return 1
        case "三", "wed", "wednesday": return 2
        case "四", "thu", "thursday": return 3
        case "五", "fri", "friday": return 4
        case "六", "sat", "saturday": return 5
        case "日", "天", "sun", "sunday": return 6
        default: return nil
        }
    }

    private static func periods(_ raw: String) -> (start: Int, end: Int)? {
        // 去掉末尾的「节」，使用完整匹配，避免把一整句课程描述当作节次。
        var value = raw
        if value.hasSuffix("节") { value.removeLast() }
        guard !value.contains("节") else { return nil }
        return TimetableTextParser.parsePeriods(value)
    }

    private static func weekSet(_ raw: String, totalWeeks: Int, line: Int) throws -> Set<Int> {
        let field = raw.folding(options: .widthInsensitive, locale: nil)
        let invalid = Issue("周次请填第 1 至 \(totalWeeks) 周内的范围，如「1-8周(单)、9-16」或「每周」。", line: line)
        guard !field.isEmpty, field.count <= 220 else { throw invalid }
        var weeks = Set<Int>()
        for piece in field.split(omittingEmptySubsequences: false, whereSeparator: { ",、;".contains($0) }) {
            var value = piece.trimmingCharacters(in: .whitespaces)
            if value == "全部" { value = "每周" }
            if value.last?.isNumber == true { value.append("周") }
            let limits = value.split(whereSeparator: { !$0.isNumber })
            guard limits.count <= 2, limits.allSatisfy({ (1...totalWeeks).contains(Int($0) ?? 0) }) else { throw invalid }
            var clipped = false
            guard let selected = TimetableTextParser.parseWeeks(value, totalWeeks: totalWeeks, clipped: &clipped),
                  !selected.isEmpty, !clipped else { throw invalid }
            if let repeated = weeks.intersection(selected).min() {
                throw Issue("第 \(repeated) 周重复，请核对周次范围。", line: line)
            }
            weeks.formUnion(selected)
        }
        guard !weeks.isEmpty else { throw invalid }
        return weeks
    }

    /// TSV 横向周表也使用这个读取器。空列不可省略，单元格中的换行不另起一行。
    static func readRows(_ text: String, delimiter: Character) throws -> [[String]] {
        try records(text, delimiter: delimiter, keepBlankRows: true).map(\.cells)
    }

    private static func records(_ text: String, delimiter: Character, keepBlankRows: Bool) throws -> [Row] {
        guard text.utf8.count <= 1_048_576 else { throw Issue("内容超过 1 MB，请分批导入。") }
        guard !text.contains("\0"), !text.contains("\u{FFFD}") else {
            throw Issue("文字编码无法识别，请将表格另存为 UTF-8 后重试。")
        }
        var result = [Row]()
        var cells = [String]()
        var value = ""
        var quoted = false, closed = false, gapAfterQuote = false
        var line = 1, start = 1

        func finishCell() throws {
            guard cells.count < 60, value.utf8.count <= 4096 else {
                throw Issue("列数超过 60 列或单元格过长，请只保留课表需要的内容。", line: start)
            }
            cells.append(keepBlankRows ? value : value.trimmingCharacters(in: .whitespacesAndNewlines))
            value = ""
            closed = false
            gapAfterQuote = false
        }
        func finishRow() throws {
            try finishCell()
            if keepBlankRows || cells.contains(where: { !$0.isEmpty }) {
                // 另留表头与合并标题各一行，课程数在映射确定后校验。
                guard result.count < maximumRows + 2 else { throw Issue("每次最多导入 \(maximumRows) 条安排，请分批导入。") }
                result.append(Row(line: start, cells: cells))
            }
            cells.removeAll(keepingCapacity: true)
        }
        for character in text.dropFirst(text.hasPrefix("\u{FEFF}") ? 1 : 0) {
            if quoted {
                if character == "\"" { quoted = false; closed = true }
                else if character.isNewline { value.append("\n"); line += 1 }
                else { value.append(character) }
            } else if character == delimiter {
                try finishCell()
            } else if character.isNewline {
                try finishRow()
                line += 1
                start = line
            } else if character == "\"" {
                guard !gapAfterQuote else { throw Issue("请核对双引号之间的空格。", line: start) }
                if closed { value.append("\"") }
                else if value.allSatisfy(\.isWhitespace) { value = "" }
                else { throw Issue("请核对单元格中的双引号。", line: start) }
                quoted = true
                closed = false
            } else if closed {
                if !character.isWhitespace { throw Issue("双引号结束后有多余内容。", line: start) }
                gapAfterQuote = true
            } else {
                value.append(character)
            }
        }
        guard !quoted else { throw Issue("单元格缺少结束双引号。", line: start) }
        if !cells.isEmpty || !value.isEmpty || closed { try finishRow() }
        return result
    }
}
