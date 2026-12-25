import CoreFoundation
import Foundation

struct TeachingImportRow: Equatable, Sendable {
    let course: ParsedCourse
    let teaching: TeachingAssignment
    var line: Int? = nil

    // A CSV header or a blank line must not change the identity of an assignment.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.course == rhs.course && lhs.teaching == rhs.teaching
    }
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

    struct WeekExtension: Equatable, Sendable {
        let index: Int
        let originalWeeks: Set<Int>
        let row: TeachingImportRow
        var addedWeeks: Set<Int> { row.course.weeks.subtracting(originalWeeks) }
    }

    struct Changes: Equatable, Sendable {
        let additions: [TeachingImportRow]
        let extensions: [WeekExtension]
        let skipped: Int
        /// 原表中已由调课或换课覆盖的周次，供预览逐行核对。
        let matchedAdjustments: [TeachingImportRow]
        var isEmpty: Bool { additions.isEmpty && extensions.isEmpty }
    }

    /// 调课仍占用原课程的 ID 和备课周次。用实际上课的周、星期和完整时段查重，
    /// 不把这些临时安排加入可扩展的课程列表，也不改写原课程。
    struct AdjustedLessons {
        private struct Slot: Hashable {
            let week: Int
            let weekday: Int
            let first: Int
            let last: Int
        }

        private struct Lesson {
            let title: String
            let room: String
            let teaching: TeachingAssignment

            func matches(_ row: TeachingImportRow) -> Bool {
                guard title == row.course.title, teaching.taskCode == row.teaching.taskCode,
                      Set(teaching.groups) == Set(row.teaching.groups) else { return false }
                // 跨校区换教室时，单次地点会写成「西校区 · B205」，原课程校区依旧是东校区。
                guard room.contains("校区") else {
                    return room == row.course.room && teaching.campus == row.teaching.campus
                }
                let campus = row.teaching.campus
                if campus.isEmpty { return room == row.course.room }
                let prefix = campus.contains("校区") ? campus : campus + "校区"
                if room == row.course.room { return room.hasPrefix(prefix) }
                var place = row.course.room
                if place.hasPrefix(campus + " ") {
                    place = String(place.dropFirst(campus.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
                }
                return room == prefix + " · " + place
            }
        }

        private var lessons = [Slot: [Lesson]]()

        init(termID: String, start: Date, periods: [(id: Int, start: String, end: String)],
             assignments: [String: TeachingAssignment], occurrences: [CourseOccurrence]) {
            let calendar = ScheduleRules.calendar
            for item in occurrences where item.termID == termID && item.isTeaching == true && item.wasRescheduled {
                guard let assignment = assignments[item.courseID], !assignment.groups.isEmpty,
                      item.start < item.end, calendar.isDate(item.start, inSameDayAs: item.end),
                      let first = periods.first(where: { ScheduleRules.date(day: item.start, time: $0.start) == item.start }),
                      let last = periods.first(where: { ScheduleRules.date(day: item.end, time: $0.end) == item.end }),
                      first.id <= last.id else { continue }
                let slot = Slot(week: ScheduleRules.week(on: item.start, semesterStart: start),
                                weekday: (calendar.component(.weekday, from: item.start) + 5) % 7,
                                first: first.id, last: last.id)
                lessons[slot, default: []].append(Lesson(title: item.title, room: item.room, teaching: assignment))
            }
        }

        func coveredWeeks(for row: TeachingImportRow) -> Set<Int> {
            let course = row.course
            return course.weeks.filter { week in
                let slot = Slot(week: week, weekday: course.weekday, first: course.startPeriod, last: course.endPeriod)
                return lessons[slot]?.contains(where: { $0.matches(row) }) == true
            }
        }
    }

    /// Match against the proposed timetable as well as saved courses. Only a
    /// strict superset may extend one unambiguous existing lesson. Its position
    /// identifies the course whose ID, notes and exceptions must survive.
    static func changes(for rows: [TeachingImportRow], existing: [TeachingImportRow],
                        adjusted: AdjustedLessons? = nil) throws -> Changes {
        var proposed = existing
        var matchedAdjustments = [TeachingImportRow]()
        for input in rows {
            var entry = input.course
            if let weeks = adjusted?.coveredWeeks(for: input), !weeks.isEmpty {
                var matched = input.course
                matched.weeks = weeks
                matchedAdjustments.append(TeachingImportRow(course: matched, teaching: input.teaching, line: input.line))
                entry.weeks.subtract(weeks)
                if entry.weeks.isEmpty { continue }
            }
            let row = TeachingImportRow(course: entry, teaching: input.teaching, line: input.line)
            let info = row.teaching
            let groups = Set(info.groups)
            let peers = proposed.indices.filter { index in
                let old = proposed[index]
                guard old.course.weekday == entry.weekday, old.course.startPeriod == entry.startPeriod,
                      old.course.endPeriod == entry.endPeriod,
                      !old.course.weeks.isDisjoint(with: entry.weeks) else { return false }
                let sameTask = !info.taskCode.isEmpty && old.teaching.taskCode == info.taskCode
                let sharedGroup = old.course.title == entry.title && !groups.isDisjoint(with: old.teaching.groups)
                return sameTask || sharedGroup
            }
            guard let index = peers.first else {
                proposed.append(row)
                continue
            }
            var covered = Set<Int>()
            for peer in peers {
                let prior = proposed[peer]
                guard prior.course.title == entry.title, prior.course.room == entry.room,
                      Set(prior.teaching.groups) == groups,
                      info.taskCode.isEmpty || prior.teaching.taskCode == info.taskCode,
                      info.campus.isEmpty || prior.teaching.campus == info.campus else {
                    let source = prior.line.map { "第 \($0) 行" } ?? "已有授课安排"
                    throw Issue("「\(entry.title)」与\(source)重叠。请核对课程、教学班、地点、校区和教学任务编号，原记录未改动。", line: row.line)
                }
                covered.formUnion(prior.course.weeks)
            }
            if entry.weeks.isSubset(of: covered) { continue }
            guard peers.count == 1 else {
                throw Issue("「\(entry.title)」对应多条授课安排。请分别补齐各条安排的周次，以保留各自的备课记录。", line: row.line)
            }
            let old = proposed[index]
            guard old.course.weeks.isSubset(of: input.course.weeks) else {
                let prior = old.line.map { "第 \($0) 行" } ?? "已有授课安排"
                let overlap = old.course.weeks.intersection(entry.weeks).sorted().map(String.init).joined(separator: "、")
                throw Issue("「\(entry.title)」与\(prior)的第 \(overlap) 周重复。若要增加周次，请填入包含原有周次的完整安排。", line: row.line)
            }
            var course = old.course
            course.weeks.formUnion(entry.weeks)
            proposed[index] = TeachingImportRow(course: course, teaching: old.teaching, line: row.line)
        }
        let additions = Array(proposed.dropFirst(existing.count))
        let extensions = existing.indices.compactMap { index -> WeekExtension? in
            let weeks = existing[index].course.weeks
            guard proposed[index].course.weeks != weeks else { return nil }
            return WeekExtension(index: index, originalWeeks: weeks, row: proposed[index])
        }
        return Changes(additions: additions, extensions: extensions,
                       skipped: rows.count - additions.count - extensions.count, matchedAdjustments: matchedAdjustments)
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
            !text.contains("\0"), !text.contains("\u{FFFD}") else {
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
        guard !text.contains("\0"), !text.contains("\u{FFFD}") else {
            throw Issue("内容中有无法识别的字符，请将表格另存为 UTF-8 编码后重试。")
        }
        let source = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let rows = try records(source)
        guard let first = rows.first else { throw Issue("请先选取文件或粘贴授课安排。") }
        if ScheduleTemplate.recognizesHeader(first.fields, for: .student) {
            throw Issue("这是学生课表。请切换到「我上课」导入，或填写包含教学班的授课模板。")
        }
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
                throw Issue("列数与模板不符。合班请用「/」，周次请写成「1、3、5」或用英文双引号括起。", line: row.line)
            }
            try checkWeekBoundary(row, columns: columns, totalWeeks: totalWeeks)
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
            return TeachingImportRow(course: course, teaching: assignment, line: row.line)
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
        let commaSeparated: Bool
        let quotedFields: Set<Int>
    }

    /// With two optional trailing fields an unquoted CSV week list can still
    /// look like a valid row. Never guess whether "3" is a week or a room.
    private static func checkWeekBoundary(_ row: Record, columns: [Column], totalWeeks: Int) throws {
        let values = row.fields
        guard row.commaSeparated, let week = columns.firstIndex(of: .weeks),
              !row.quotedFields.contains(week), week + 1 < values.count else { return }
        // Only a shorter, otherwise valid row can have shifted into optional
        // columns. Check by header position so reordered templates still work.
        for extra in 1...2 {
            let count = values.count - extra
            guard week < count, !columns.dropFirst(count).contains(where: \.required),
                  !row.quotedFields.contains(week + extra) else { break }
            let joined = values[week...(week + extra)].joined(separator: "、")
            guard weekSet(joined, totalWeeks: totalWeeks) != nil else { break }
            var shorter = values
            shorter.replaceSubrange(week...(week + extra), with: [joined])
            let fields = Dictionary(uniqueKeysWithValues: zip(columns, shorter))
            guard !columns.contains(where: { $0.required && fields[$0, default: ""].isEmpty }),
                  day(fields[.weekday, default: ""]) != nil,
                  let start = period(fields[.start, default: ""]),
                  let end = period(fields[.end, default: ""]), start <= end, end <= maximumPeriods else { continue }
            throw Issue("周次可能被英文逗号拆到了其他列。请写成「1、3、5」或 \"1,3,5\"。若数字确为地点，请给地点加英文双引号，或改用 TSV。", line: row.line)
        }
    }

    /// Quoted commas, escaped quotes and pasted multiline cells retain their
    /// boundaries. A malformed row blocks the entire preview.
    private static func records(_ text: String) throws -> [Record] {
        let first = text.drop(while: \.isWhitespace).prefix(while: { !$0.isNewline })
        let separator: Character = first.contains("\t") ? "\t" : ","
        var rows = [Record]()
        var fields = [String]()
        var quotedFields = Set<Int>()
        var field = ""
        var quoted = false
        var closedQuote = false
        var line = 1
        var rowStart = 1

        func appendField() throws {
            guard fields.count < Column.allCases.count, field.utf8.count <= 4096 else {
                throw Issue("列数超出模板或单元格过长。周次可写成「1、3、5」，含英文逗号的内容请用双引号括起。", line: rowStart)
            }
            if closedQuote { quotedFields.insert(fields.count) }
            fields.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            field = ""
            closedQuote = false
        }

        func appendRow() throws {
            try appendField()
            if fields.contains(where: { !$0.isEmpty }) {
                guard rows.count <= maximumRows else { throw Issue("一次最多导入 \(maximumRows) 行，请分批导入。") }
                rows.append(Record(line: rowStart, fields: fields, commaSeparated: separator == ",",
                                   quotedFields: quotedFields))
            }
            fields = []
            quotedFields.removeAll(keepingCapacity: true)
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
