import Foundation

/// 一门被解析出来的课程，尚未绑定到具体学期。
public struct ParsedCourse: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var teacher: String
    public var room: String
    /// 0 = 周一。
    public var weekday: Int
    public var startPeriod: Int
    public var endPeriod: Int
    /// 周次集合；空表示未指定，调用方按整学期处理。
    public var weeks: Set<Int>

    public init(title: String, teacher: String = "", room: String = "",
                weekday: Int, startPeriod: Int, endPeriod: Int, weeks: Set<Int> = []) {
        self.title = title
        self.teacher = teacher
        self.room = room
        self.weekday = weekday
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.weeks = weeks
    }
}

/// 教务系统在课程名与教室后面常附加标注符号，例如「高等数学 A-2★」里的星号、
/// 「同和楼 409(多)」里的「(多)」。这些是教务页面的展示注记，不是课程信息本身，
/// 导入时需要剥离，否则会一路带进课表、组件和实时活动。
enum CellTextCleaner {
    /// 尾部注记：括号内的「多 / 单 / 双 / 连 / 上 / 下」等单字，以及常见符号。
    static func clean(_ text: String) -> String {
        var result = text
        // 反复剥离，因为可能叠加多层，如「课程(多)★」。
        for _ in 0..<4 {
            let before = result
            result = stripTrailingMarks(result)
            result = stripTrailingNotes(result)
            if result == before { break }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// 去掉尾部的 ★ ☆ ● ○ ◆ ◇ ※ 与空格。
    private static func stripTrailingMarks(_ text: String) -> String {
        let marks: Set<Character> = ["★", "☆", "●", "○", "◆", "◇", "※", "·", "*"]
        var result = text
        while let last = result.last, marks.contains(last) {
            result.removeLast()
        }
        return result
    }

    /// 去掉尾部的短括号注记，例如「(多)」「（单）」「[连]」。
    ///
    /// 只在括号内是一到两个字、且不含课程性词汇时剥离，避免误删
    /// 「英语(二)」这类真实课程名后缀。
    private static func stripTrailingNotes(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last,
              let open = matchingOpen(for: last) else { return text }
        guard let openIndex = trimmed.lastIndex(of: open) else { return text }
        let inner = trimmed[trimmed.index(after: openIndex)..<trimmed.index(before: trimmed.endIndex)]
        let content = inner.trimmingCharacters(in: .whitespaces)
        // 只识别明确的注记词。白名单而非黑名单，避免误伤「英语(二)」这类真实后缀。
        let known: Set<String> = ["多", "单", "双", "连", "上", "下", "合", "选", "必", "实验", "理论"]
        guard known.contains(content) else { return text }
        return String(trimmed[..<openIndex])
    }

    private static func matchingOpen(for close: Character) -> Character? {
        switch close {
        case ")": "("
        case "）": "（"
        case "]": "["
        case "】": "【"
        default: nil
        }
    }

    private static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
    }
}

/// 一次解析的结果，包含失败原因，便于告诉用户「哪里看不出来」而不是笼统失败。
public struct ParseOutcome: Equatable, Sendable {
    public var courses: [ParsedCourse]
    public var warnings: [String]

    public init(courses: [ParsedCourse], warnings: [String] = []) {
        self.courses = courses
        self.warnings = warnings
    }

    public static let empty = ParseOutcome(courses: [], warnings: [])
}

/// 只记录仍有有效周次的课程。整条无法导入时使用解析器原有的跳过提示。
struct WeekClippingNotice {
    private var titles: [String] = []

    mutating func record(_ title: String) {
        if titles.count < 3 && !titles.contains(title) { titles.append(title) }
    }

    func appendWarning(to warnings: inout [String], totalWeeks: Int) {
        guard !titles.isEmpty else { return }
        let names = titles.prefix(2).map { "「\($0.prefix(22))」" }.joined(separator: "、")
        let subjects = names + (titles.count > 2 ? "等课程" : "")
        warnings.append("\(subjects)有部分周次超出本学期，仅导入第 1 至 \(totalWeeks) 周内的安排。请在「学期与作息」中核对总周数。")
    }
}

public enum ParseFailure: LocalizedError, Equatable {
    case noTimetableFound
    case noCoursesRecognised
    case allRowsUnparseable(Int)

    public var errorDescription: String? {
        switch self {
        case .noTimetableFound:
            "没有在当前页面找到课表结构。请确认复制的是课表页面，而不是登录页或首页。"
        case .noCoursesRecognised:
            "找到了表格，但没有识别出任何课程。可能是页面需要先登录，或课表用了图片渲染。"
        case .allRowsUnparseable(let count):
            "识别到 \(count) 个单元格，但没有一个能确定星期和节次。请换一种导入方式。"
        }
    }
}

/// 与界面无关的课表文本解析。
///
/// 设计目标是覆盖尽可能多的教务系统而不为每所学校写选择器：
/// 教务课表在结构上高度相似 —— 行是节次、列是星期、单元格里是「课程名/教师/教室/周次」。
/// 因此这里识别**结构**而不是识别具体的 HTML 类名。
///
/// 所有解析都是纯函数，可以脱离网络与界面单独测试。
public enum TimetableTextParser {

    // MARK: - 周次、节次共用的数字区间

    private static let number = #"[0-9０-９]{1,19}"#
    private static let interval = #"(?:第\h*)?\#(number)(?:\h*[-－~～–—−至]\h*(?:第\h*)?\#(number))?"#
    private static let list = #"\#(interval)(?:\h*[,，、;；]\h*\#(interval)){0,52}"#
    private static let chinesePeriods = [
        "零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十",
        "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十"
    ]

    private static func intervals(_ raw: String) -> [ClosedRange<Int>]? {
        let text = raw.folding(options: .widthInsensitive, locale: nil)
            .filter { !$0.isWhitespace && $0 != "第" }
        var ranges: [ClosedRange<Int>] = []
        func value(_ literal: Substring) -> Int? {
            Int(literal) ?? chinesePeriods.firstIndex(of: String(literal))
        }
        for piece in text.split(omittingEmptySubsequences: false, whereSeparator: { ",，、;；".contains($0) }) {
            // 「第一二节」「第三四节」在行头常合写，仍须在下游验证连续性。
            if piece.count >= 2 && piece.allSatisfy({ "一二三四五六七八九".contains($0) }) {
                for character in piece {
                    guard let index = chinesePeriods.firstIndex(of: String(character)) else { return nil }
                    ranges.append(index...index)
                }
                continue
            }
            let ends = piece.split(omittingEmptySubsequences: false, whereSeparator: { "-－~～–—−至".contains($0) })
            guard (1...2).contains(ends.count), let first = ends.first, let last = ends.last,
                  let lower = value(first), let upper = value(last), lower >= 0, upper >= lower else { return nil }
            ranges.append(lower...upper)
        }
        return ranges
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> [Range<String.Index>] {
        guard let regex else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
    }

    // MARK: - 周次

    // 先匹配完整的周次表达式，再处理课程名中的空白。数字和「周」之间只允许横向空格，
    // 避免把上一行的数字教室和下一行的「周老师」连起来。
    private static let qualifier = #"[(（\[【]\s*[单双]\s*周?\s*[)）\]】]"#
    private static let weekExpression: NSRegularExpression? = {
        let suffix = #"周(?:\s*\#(qualifier)|\h*[单双]周?(?!\p{L}))?|(?:\#(qualifier)|[单双])\h*周?"#
        // 「302 单周」「1-201 双周」中的数字是房间号，「302 周老师」也没有周次。
        let room = #"(?!(?:[0-9０-９][-－])?[0-9０-９]{3,4}\h+(?:[单双]周|周\p{L}))"#
        let dated = #"(?<![0-9０-９A-Za-z])\#(room)\#(list)\h*(?:\#(suffix))"#
        let term = #"(?<![\p{L}\p{N}])(?:[单双]周|每周|全(?:部)?周|[整全]学期)(?![\p{L}\p{N}])"#
        return try? NSRegularExpression(pattern: #"\#(dated)|\#(term)|\#(qualifier)"#)
    }()

    private struct WeekPart {
        var ranges: [ClosedRange<Int>] = []
        var even: Bool?
        var fullTerm = false

        init?(_ raw: String) {
            even = raw.contains("双") ? true : raw.contains("单") ? false : nil
            fullTerm = ["每周", "全周", "全部周", "整学期", "全学期"].contains(raw)
            let numbers = raw.filter { !"周单双()（）[]【】".contains($0) }
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !fullTerm && !numbers.isEmpty {
                guard let parsed = TimetableTextParser.intervals(numbers) else { return nil }
                ranges = parsed
            }
        }
    }

    private struct WeekSelection {
        var weeks: Set<Int> = []
        var clipped = false
        var needsReview = false

        init?(_ parts: [WeekPart], totalWeeks: Int) {
            guard !parts.isEmpty else { return }
            let limit = min(max(totalWeeks, 1), 53)
            let dated = parts.filter { !$0.ranges.isEmpty }
            let modifiers = Set(parts.filter { $0.ranges.isEmpty }.compactMap(\.even))
            // 「高数（单周） 1-8周」「双周 1-8周」都是对范围加条件，不能先加满整个学期。
            guard modifiers.count <= 1, !(parts.contains(where: \.fullTerm) && !dated.isEmpty) else { return nil }
            let shared = modifiers.first
            if dated.isEmpty {
                weeks = Set((1...limit).filter { week in shared.map { week.isMultiple(of: 2) == $0 } ?? true })
                return
            }
            if shared != nil && dated.count > 1 { needsReview = true }
            for part in dated {
                if let shared, let even = part.even, even != shared { return nil }
                // 「1-8周，9-12周(单)」只限定后一段。省略前一个「周」时也展示展开结果供核对。
                if part.ranges.count > 1 && part.even != nil { needsReview = true }
                for (index, range) in part.ranges.enumerated() {
                    let even = index == part.ranges.count - 1 ? part.even ?? shared : shared
                    func includes(_ week: Int) -> Bool { even.map { week.isMultiple(of: 2) == $0 } ?? true }
                    // 先求实际末周，再判断是否超出学期。极大数字也只展开学期内的部分。
                    let last = range.upperBound - (includes(range.upperBound) ? 0 : 1)
                    if (last > limit && last >= range.lowerBound) || (range.lowerBound == 0 && includes(0)) {
                        clipped = true
                    }
                    let lower = max(1, range.lowerBound), upper = min(limit, range.upperBound)
                    guard lower <= upper else { continue }
                    for week in lower...upper where includes(week) {
                        if !weeks.insert(week).inserted { needsReview = true }
                    }
                }
            }
        }
    }

    /// 没写周次时返回 nil，写了但内容无效或全部超出学期时返回空集合。
    public static func parseWeeks(_ text: String, totalWeeks: Int = 20) -> Set<Int>? {
        var clipped = false
        return parseWeeks(text, totalWeeks: totalWeeks, clipped: &clipped)
    }

    static func parseWeeks(_ text: String, totalWeeks: Int, clipped: inout Bool) -> Set<Int>? {
        let field = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard field.contains("周") || field.contains("单") || field.contains("双")
                || field.contains("整学期") || field.contains("全学期") else { return nil }
        guard let parts = weekParts(field), let selection = WeekSelection(parts, totalWeeks: totalWeeks) else { return [] }
        if selection.clipped { clipped = true }
        return selection.weeks
    }

    private static func weekParts(_ field: String) -> [WeekPart]? {
        let source = ["单", "双"].contains(field) ? field + "周" : field
        var parts: [WeekPart] = []
        var cursor = source.startIndex
        func separator(_ value: Substring) -> Bool {
            value.allSatisfy { $0.isWhitespace || ",，、;；()（）[]【】".contains($0) }
        }
        for range in matches(weekExpression, in: source) {
            guard separator(source[cursor..<range.lowerBound]), let part = WeekPart(String(source[range])) else { return nil }
            parts.append(part)
            cursor = range.upperBound
        }
        return !parts.isEmpty && separator(source[cursor...]) ? parts : nil
    }

    // MARK: - 节次

    private static let periodNumber = #"(?:\#(number)|二十|十[一二三四五六七八九]?|[一二三四五六七八九](?:\h*[一二三四五六七八九]){0,8})"#
    private static let periodList = list.replacingOccurrences(of: number, with: periodNumber)
    private static let explicitPeriod = try? NSRegularExpression(pattern: #"(?<![0-9０-９])\#(periodList)\h*节"#)
    private static let barePeriod = try? NSRegularExpression(pattern: #"^\#(periodList)$"#)
    private static let leadingPeriod = try? NSRegularExpression(pattern: #"^\#(list)(?=\h+)"#)

    /// 一次校验整个节次列表。单一连续区间无法表示「1、3节」，不能默补第 2 节。
    public static func parsePeriods(_ text: String) -> (start: Int, end: Int)? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = value.contains("节") ? explicitPeriod : barePeriod
        let found = matches(pattern, in: value)
        guard found.count == 1, let match = found.first else { return nil }
        let numbers = String(value[match]).replacingOccurrences(of: "节", with: "")
        guard let ranges = intervals(numbers), let first = ranges.first, first.lowerBound > 0,
              first.upperBound <= 20 else { return nil }
        var end = first.upperBound
        for range in ranges.dropFirst() {
            guard range.lowerBound == end + 1, range.upperBound <= 20 else { return nil }
            end = range.upperBound
        }
        return (first.lowerBound, end)
    }

    // MARK: - 星期

    private static let chineseDays = ["一", "二", "三", "四", "五", "六", "日"]
    private static let englishDays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    private static let weekdayExpression = try? NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}])(?:(?:星期|周|礼拜)[一二三四五六日天]|mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)(?=第|[^\p{L}]|$)"#
    )

    private static func dayNumber(_ marker: Substring) -> Int? {
        if let last = marker.last, last == "天" { return 6 }
        if let last = marker.last, let index = chineseDays.firstIndex(of: String(last)) { return index }
        return englishDays.firstIndex(of: marker.prefix(3).lowercased())
    }

    private static func weekdayRange(in text: String) -> Range<String.Index>? {
        let candidates = matches(weekdayExpression, in: text)
        // 同一行还出现英文简称时，明确的「周五」等中文标记优先。
        return candidates.first { "周星礼".contains(text[$0.lowerBound]) } ?? candidates.first
    }

    public static func parseWeekday(_ text: String) -> Int? {
        weekdayRange(in: text).flatMap { dayNumber(text[$0]) }
    }

    /// 「周一鸣」和「Money and Banking」都是正文。仅接受独立的星期列头和附带日期的列头。
    static func gridWeekday(_ text: String) -> Int? {
        let header = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let day = chineseDays.firstIndex(of: header) { return day }
        guard let marker = matches(weekdayExpression, in: header).first, marker.lowerBound == header.startIndex else { return nil }
        let trailing = header[marker.upperBound...]
        guard trailing.allSatisfy({ $0.isWhitespace || $0.isNumber || "年日月./-()（）".contains($0) }) else { return nil }
        return dayNumber(header[marker])
    }

    static func isGridHeader(_ row: [String]) -> Bool {
        let days = Set(row.compactMap(gridWeekday))
        return days.count >= 2 || (days.count == 1 && row.contains { isPeriodHeading($0) || $0 == "时间/星期" })
    }

    private static func isPeriodHeading(_ text: String) -> Bool {
        let label = text.lowercased().filter { !$0.isWhitespace }
        return ["节次", "节数", "课节", "课次", "节", "上课节次", "上课节数", "起止节次", "节次/星期", "星期/节次",
                "period", "periods"].contains(label)
    }

    /// 普通横表与 HTML 跨行共用节次列。仅「No | Mon | Tue …」这类单一行头可把序号当节号。
    private struct GridColumns {
        let days: [Int?]
        var metadata: Set<Int> = []
        var periods: [Int] = []
        var other: [Int] = []

        init(_ header: [String]) {
            days = header.map(gridWeekday)
            let nonDays = header.indices.filter { days[$0] == nil }
            for index in nonDays {
                let title = header[index]
                let label = title.lowercased().filter { !$0.isWhitespace }
                let sequence = ["序号", "编号", "行号", "序", "no", "no.", "#", "index"].contains(label)
                if isPeriodHeading(title) || (sequence && nonDays.count == 1) {
                    periods.append(index)
                } else if sequence || ["时段", "时间段", "午别", "上课时段"].contains(label) {
                    metadata.insert(index)
                } else {
                    other.append(index)
                }
            }
        }

        func periodColumn(in row: [String]) -> Int? {
            // 表头点明节次时，即使该格缺失或不连续，也不回退到其他列的裸数字。
            let available = (periods.isEmpty ? other : periods).filter { row.indices.contains($0) }
            let marked = available.filter { cellContainsPeriod(row[$0]) }
            let candidates = marked.isEmpty ? available.filter { parsePeriods(row[$0]) != nil } : marked
            // colspan 展开后可能出现两个完全相同的节次格。值不一致时交由用户核对。
            guard let first = candidates.first,
                  candidates.dropFirst().allSatisfy({ row[$0] == row[first] }) else { return nil }
            return first
        }
    }

    static func gridPeriodColumn(_ row: [String], header: [String]) -> Int? {
        GridColumns(header).periodColumn(in: row)
    }

    static func gridPeriod(_ row: [String], header: [String]) -> (start: Int, end: Int)? {
        gridPeriodColumn(row, header: header).flatMap { parsePeriods(row[$0]) }
    }

    // MARK: - 课程单元格

    /// 需要返回单门课的调用方不能静默丢掉同格的其他课程。
    public static func parseCourseCell(_ raw: String, totalWeeks: Int = 20) -> ParsedCourse? {
        guard !hasEncodingError(raw) else { return nil }
        var result = ParsedRows(totalWeeks: totalWeeks)
        result.read(raw, columnDay: 0, rowPeriod: (1, 1), location: "")
        return result.courses.count == 1 ? result.courses.first : nil
    }

    private static func explicitTeacher(_ text: String) -> Bool {
        ["老师", "教师", "教授", "讲师"].contains { text.hasSuffix($0) }
    }

    static func isTeacherName(_ text: String) -> Bool {
        if explicitTeacher(text) { return true }
        let allHan = text.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
        guard allHan, (2...4).contains(text.count) else { return false }
        let courseHints = ["数学", "高数", "英语", "物理", "化学", "体育", "思政", "历史", "地理", "生物",
                           "程序", "设计", "写作", "导论", "实验", "原理", "分析", "概论", "基础", "代数", "自习"]
        return !courseHints.contains { text.contains($0) }
    }

    private static func campus(_ text: String) -> Bool {
        text.hasSuffix("校区") || ["东区", "西区", "南区", "北区", "中区"].contains(text)
    }

    static func looksLikeRoom(_ text: String) -> Bool {
        // 「室内设计」「图书馆学」中的地点字样不能把课程名变成教室。
        let value = CellTextCleaner.clean(text)
        if ["楼", "室", "馆", "机房", "操场"].contains(where: { value.hasSuffix($0) }) { return true }
        let pattern = #"(?:楼|室|馆|机房|操场)[ ·\-A-Za-z]*[0-9]+[A-Za-z]?$|^(?:实验[ ·-]*)?(?:[A-Za-z]-?|[0-9]-)?[0-9]{2,4}[A-Za-z]?$"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private struct Draft {
        var title: [String] = []
        var teachers: [String] = []
        var room: [String] = []
        var weeks: [WeekPart] = []
        var period: Period?
    }

    private struct Detail {
        let title: String
        let teacher: String
        let schedule: String
        let room: String

        /// 只识别完整的「[周次]教师[地点]」或「教师/周次/地点」，课名中的斜杠保持原样。
        private static let brackets = try? NSRegularExpression(
            pattern: #"[\[［【]([^\[\]［］【】]*周[^\[\]［］【】]*)[\]］】]([^\[\]［］【】]+)[\[［【]([^\[\]［］【】]+)[\]］】]"#
        )

        typealias Entry = (line: String, detail: Detail?)

        static func entries(in line: String) -> [Entry] {
            guard line.contains("周") else { return [(line, nil)] }
            var entries: [Entry] = []
            var cursor = line.startIndex
            // 复制时换行可能丢失。每个完整的「[周次]教师[地点]」标志一条明细结束。
            if let brackets {
                for found in brackets.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let span = Range(found.range, in: line) else { return [(line, nil)] }
                    func field(_ index: Int) -> String {
                        guard let range = Range(found.range(at: index), in: line) else { return "" }
                        return line[range].trimmingCharacters(in: .whitespaces)
                    }
                    let title = line[cursor..<span.lowerBound].trimmingCharacters(in: .whitespaces)
                    entries.append(("", Detail(title: title, teacher: field(2), schedule: field(1), room: field(3))))
                    cursor = span.upperBound
                }
            }
            let remainder = line[cursor...].trimmingCharacters(in: .whitespaces)
            guard !remainder.isEmpty else { return entries }
            let fields = remainder.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "／" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
            if fields.count == 3, fields[1].contains("周") {
                entries.append(("", Detail(title: "", teacher: fields[0], schedule: fields[1], room: fields[2])))
            } else {
                entries.append((remainder, nil))
            }
            return entries
        }

        func draft(for course: String) -> Draft? {
            let teachers = teacher.split(omittingEmptySubsequences: false, whereSeparator: { "、,，".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard !teachers.isEmpty, teachers.allSatisfy({ name in
                name.contains(where: \.isLetter) && name.allSatisfy { $0.isLetter || "· .-".contains($0) }
            }), looksLikeRoom(room) || room.contains(where: \.isNumber) else { return nil }

            var weeks = schedule
            var period: Period?
            let spans = matches(explicitPeriod, in: schedule)
            if let span = spans.first {
                guard spans.count == 1, span.upperBound == schedule.endIndex,
                      let value = parsePeriods(String(schedule[span])) else { return nil }
                period = value
                weeks.removeSubrange(span)
            }
            guard let parts = weekParts(weeks) else { return nil }
            return Draft(title: [course], teachers: teachers, room: [room], weeks: parts, period: period)
        }
    }

    private enum CellLayout {
        case ordinary
        case detailed([Draft], notes: [String])
        case incomplete
    }

    /// 一行课名可以对应多行排课明细。先按排课行划分，避免局部的「7-8节」覆盖整格。
    private static func layout(in text: String) -> CellLayout {
        guard text.contains("周"), text.contains(where: { "[［【/／".contains($0) }) else { return .ordinary }
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let entries = lines.flatMap { Detail.entries(in: $0) }
        guard entries.contains(where: { $0.detail != nil }) else { return .ordinary }
        // 单行「课程名 教师/周次/地点」仍按普通课程字段解析。
        if entries.count == 1, let detail = entries[0].detail, detail.title.isEmpty { return .ordinary }
        var current = ""
        var waitingForDetail = false
        var groups: [Draft] = []
        var notes: [String] = []
        func isTitle(_ value: String) -> Bool {
            // 残缺的「教师/周次」不能成为下一条有效明细的课名。
            !value.isEmpty && !value.contains("周次") && !value.contains("节次")
                && !cellContainsPeriod(value) && matches(weekExpression, in: value).isEmpty
        }
        for (line, detail) in entries {
            if let detail {
                if !detail.title.isEmpty {
                    guard !waitingForDetail, isTitle(detail.title) else { return .incomplete }
                    current = detail.title
                }
                guard !current.isEmpty, let group = detail.draft(for: current) else { return .incomplete }
                groups.append(group)
                waitingForDetail = false
            } else if line.range(of: #"^【(?:备注|提示|说明|附注|注|注意)[：:].+】$"#, options: .regularExpression) != nil {
                notes.append(line)
            } else {
                guard !waitingForDetail, isTitle(line) else { return .incomplete }
                current = line
                waitingForDetail = true
            }
        }
        guard !groups.isEmpty, !waitingForDetail else { return .incomplete }
        return .detailed(groups, notes: notes)
    }

    /// 按原顺序保留「课名、字段、周次、下一门课名」的边界。
    /// 两个连续的周次属于同一门课，周次之间出现新课名则分开处理。
    private static func drafts(in text: String) -> [Draft]? {
        let spans = matches(weekExpression, in: text)
        var result: [Draft] = []
        var current = Draft()
        var cursor = text.startIndex
        for index in 0...spans.count {
            let end = index < spans.count ? spans[index].lowerBound : text.endIndex
            var fragment = String(text[cursor..<end])
            // 如「设计基础1班[4-16周]陈老师[2号教学楼212]」「陈老师/1-8周/艺术楼429」。
            // 只在已知的字段边界分隔斜杠，以保留 C/C++ 等课程名。
            if index > 0 {
                fragment = fragment.replacingOccurrences(of: #"^[\s)）\]】,，、;；/／]+"#, with: "", options: .regularExpression)
            }
            if index < spans.count {
                fragment = fragment.replacingOccurrences(of: #"[\s(（\[【,，、;；/／]+$"#, with: "", options: .regularExpression)
            }
            fragment = fragment.replacingOccurrences(of: #"[\[【]([^\]】]+)[\]】]"#, with: " $1 ", options: .regularExpression)
            for line in fragment.split(whereSeparator: \.isNewline) {
                let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
                for (position, word) in words.enumerated() {
                    // 无效的周次、孤立的数字范围不能成为课程名的一部分或被默认成每周。
                    let plain = word.trimmingCharacters(in: CharacterSet(charactersIn: "（）()[]【】"))
                    guard !plain.hasSuffix("周"), !plain.hasPrefix("周次"),
                          word.range(of: #"^第?[0-9０-９]+(?:[-－~～–—−至][0-9０-９]*)?(?:周.*)?$"#,
                                     options: .regularExpression) == nil || looksLikeRoom(word) else { return nil }
                    if word == "·", !current.room.isEmpty { current.room.append(word); continue }
                    if looksLikeRoom(word) || campus(word) {
                        if let last = current.room.last, last.contains(where: \.isNumber),
                           word.contains(where: \.isNumber), !last.hasSuffix("楼") { return nil }
                        current.room.append(word)
                    } else if explicitTeacher(word) {
                        current.teachers.append(word)
                    } else if !current.title.isEmpty, current.teachers.isEmpty, isTeacherName(word),
                              !(position == 0 && index < spans.count && current.weeks.last?.ranges.isEmpty == false) {
                        current.teachers.append(word)
                    } else {
                        let hasDetails = !current.teachers.isEmpty || !current.room.isEmpty
                        if !current.title.isEmpty && (hasDetails || position == 0) {
                            // 只有新的课程块才允许起另一门课。没有可靠分界时整格交给用户核对。
                            guard position == 0,
                                  (!current.weeks.isEmpty && index < spans.count)
                                    || word.contains("《") || words.dropFirst().contains(where: explicitTeacher) else {
                                return nil
                            }
                            result.append(current)
                            current = Draft()
                        }
                        current.title.append(word)
                    }
                }
            }
            if index < spans.count {
                let span = spans[index]
                guard let part = WeekPart(String(text[span])) else { return nil }
                current.weeks.append(part)
                cursor = span.upperBound
            }
        }
        result.append(current)
        return result
    }

    private typealias Period = (start: Int, end: Int)

    private static let encodingError = ParseOutcome(
        courses: [], warnings: ["文字编码无法识别，请将原文件另存为 UTF-8 后重新导入。"]
    )

    private static func hasEncodingError(_ text: String) -> Bool {
        text.contains("\u{FFFD}") || text.contains("\0")
    }

    private static func excerpt(_ raw: String) -> String {
        let prefix = raw.prefix(88).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return "「\(prefix)\(raw.count > 88 ? "…" : "")」"
    }

    /// 表格与逐行文本共用同一套校验。先完整解析一个单元格，再一次性加入结果。
    private struct ParsedRows {
        let totalWeeks: Int
        var courses: [ParsedCourse] = []
        var warnings: [String] = []
        var clipped = WeekClippingNotice()

        mutating func read(_ source: String, columnDay: Int?, rowPeriod: Period?, location: String) {
            var text = source.replacingOccurrences(of: "\u{FEFF}", with: "")
                .replacingOccurrences(of: "\u{200B}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let reference = location + excerpt(text)
            if let columnDay, readDetails(text, day: columnDay, period: rowPeriod, reference: reference) { return }
            var day = columnDay
            if let marker = weekdayRange(in: text) {
                // 网格中的星期通常只在列头。英文缩写只有作为独立一行或与节次连用时才是标记。
                let isolated = text.split(whereSeparator: \.isNewline).contains {
                    $0.trimmingCharacters(in: .whitespaces) == String(text[marker])
                }
                let after = text[marker.upperBound...].trimmingCharacters(in: .whitespaces)
                let besidePeriod = matches(explicitPeriod, in: after).first?.lowerBound == after.startIndex
                let chineseMarker = "周星礼".contains(text[marker.lowerBound])
                if columnDay == nil || chineseMarker || isolated || besidePeriod {
                    day = dayNumber(text[marker])
                    text.replaceSubrange(marker, with: " ")
                    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            guard let day else {
                warnings.append("\(reference)缺少可识别的星期，已跳过。")
                return
            }

            var period = rowPeriod
            let found = matches(explicitPeriod, in: text)
            if let match = found.first {
                guard found.count == 1, let value = parsePeriods(String(text[match])) else {
                    warnings.append("\(reference)节次不连续或超出范围，请分行填写每个连续时段。")
                    return
                }
                period = value
                text.replaceSubrange(match, with: " ")
            } else if columnDay == nil, let match = matches(leadingPeriod, in: text).first,
                      let value = parsePeriods(String(text[match])), value.start != value.end {
                period = value
                text.replaceSubrange(match, with: " ")
                warnings.append("\(reference)未写「节」，按第 \(value.start)-\(value.end) 节预览，请核对。")
            }
            guard let period else {
                warnings.append("\(reference)缺少有效节次，已跳过。请填写「第1-2节」等连续节次。")
                return
            }
            if columnDay == nil, readDetails(text, day: day, period: period, reference: reference) { return }

            let uncertain = "\(reference)无法区分课程、教师、地点或周次，已跳过。请核对原文，每门课分行填写。"
            guard let groups = drafts(in: text),
                  groups.count == 1 || groups.allSatisfy({ !$0.weeks.isEmpty }) else {
                warnings.append(uncertain)
                return
            }
            append(groups, day: day, fallback: period, reference: reference)
        }

        private mutating func readDetails(_ text: String, day: Int, period: Period?, reference: String) -> Bool {
            switch layout(in: text) {
            case .ordinary:
                return false
            case .incomplete:
                warnings.append("\(reference)课程明细不完整，已跳过。请逐门核对课名、教师、周次、节次及地点。")
            case .detailed(let groups, let notes):
                append(groups, day: day, fallback: period, reference: reference)
                for note in notes {
                    warnings.append("\(reference)含附注\(excerpt(note))，未自动写入，请核对。")
                }
            }
            return true
        }

        private mutating func append(_ groups: [Draft], day: Int, fallback: Period?, reference: String) {
            var pending: [ParsedCourse] = []
            var clippedTitles: [String] = []
            for group in groups {
                guard let period = group.period ?? fallback else {
                    warnings.append("\(reference)缺少有效节次，已跳过。请核对节次列及每行课程明细。")
                    return
                }
                let title = CellTextCleaner.clean(group.title.joined(separator: " "))
                guard !title.isEmpty, title.contains(where: \.isLetter) else {
                    warnings.append("\(reference)未找到有效的课程名，已跳过。")
                    return
                }
                guard let selection = WeekSelection(group.weeks, totalWeeks: totalWeeks),
                      group.weeks.isEmpty || !selection.weeks.isEmpty else {
                    warnings.append("\(reference)周次无效或不在本学期第 1 至 \(totalWeeks) 周内，已跳过。请核对周次和学期长度。")
                    return
                }
                if selection.needsReview {
                    let expanded = selection.weeks.sorted().map(String.init).joined(separator: "、")
                    warnings.append("\(reference)周次有重叠或单双周范围不明确。「\(title)」按第 \(expanded) 周预览，请核对。")
                }
                if selection.clipped { clippedTitles.append(title) }
                let room = CellTextCleaner.clean(group.room.joined(separator: " "))
                pending.append(ParsedCourse(title: title, teacher: group.teachers.joined(separator: "、"), room: room,
                                            weekday: day, startPeriod: period.start, endPeriod: period.end,
                                            weeks: selection.weeks))
            }
            for title in clippedTitles { clipped.record(title) }
            courses.append(contentsOf: pending)
        }

        mutating func outcome(empty: String) -> ParseOutcome {
            if courses.isEmpty && warnings.isEmpty { warnings.append(empty) }
            clipped.appendWarning(to: &warnings, totalWeeks: totalWeeks)
            return ParseOutcome(courses: deduplicate(courses), warnings: warnings)
        }
    }

    // MARK: - 表格式课表

    /// 保留制表符占位和引号内换行。没有横向星期表头的内容仍由逐行或竖表导入器处理。
    public static func parseTSV(_ text: String, totalWeeks: Int = 20) -> ParseOutcome {
        guard text.contains("\t") else { return .empty }
        do {
            let table = try StudentTableImport.readRows(text, delimiter: "\t")
            let rows = table.map { row in row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
            guard rows.contains(where: isGridHeader) else { return .empty }
            return parseGrid(rows, totalWeeks: totalWeeks)
        } catch {
            return ParseOutcome(courses: [], warnings: [error.localizedDescription])
        }
    }

    /// 校历的「月、周、星期」表头很像横向课表，但对应日期格密集出现 1 至 31。
    static func looksLikeCalendar(_ rows: [[String]]) -> Bool {
        guard let header = rows.firstIndex(where: isGridHeader) else { return false }
        let columns = rows[header].indices.filter { gridWeekday(rows[header][$0]) != nil }
        guard columns.count >= 3 else { return false }
        let hasMonths = rows[header].contains { ["月份", "月", "周数", "周次", "日期"].contains($0) }
        var dates = 0
        var occupied = 0
        for row in rows.dropFirst(header + 1) {
            for column in columns where row.indices.contains(column) {
                let value = row[column].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { continue }
                occupied += 1
                if let day = Int(value.trimmingCharacters(in: CharacterSet(charactersIn: "日号"))),
                   (1...31).contains(day) { dates += 1 }
            }
        }
        return dates >= (hasMonths || dates == occupied ? 3 : 5) && dates * 2 >= occupied
    }

    public static func parseGrid(_ rows: [[String]], totalWeeks: Int = 20) -> ParseOutcome {
        guard !rows.contains(where: { $0.contains(where: hasEncodingError) }) else { return encodingError }
        guard let header = rows.firstIndex(where: isGridHeader) else {
            return ParseOutcome(courses: [], warnings: ["没有识别到星期列头，请连同节次和星期表头一起复制。"])
        }
        if looksLikeCalendar(rows) {
            return ParseOutcome(courses: [], warnings: ["这张表像校历，星期列内主要是日期。请改选带课程名称和节次的课表。"])
        }
        let columns = GridColumns(rows[header])
        let days = columns.days
        var result = ParsedRows(totalWeeks: totalWeeks)
        for rowNumber in rows.indices where rowNumber > header {
            let row = rows[rowNumber]
            let periodColumn = columns.periodColumn(in: row)
            let rowPeriod = periodColumn.flatMap { parsePeriods(row[$0]) }
            for (column, raw) in row.enumerated() {
                var cell = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cell.isEmpty, !columns.metadata.contains(column) else { continue }
                let location = "第 \(rowNumber + 1) 行第 \(column + 1) 列"
                guard days.indices.contains(column), let day = days[column] else {
                    if let periodColumn, rowPeriod != nil, days.indices.contains(column),
                       row[column] == row[periodColumn] { continue }
                    if ["上午", "下午", "晚上", "中午", "早晨"].contains(cell) { continue }
                    if rowPeriod == nil && (columns.periods.contains(column) || cellContainsPeriod(cell)) {
                        result.warnings.append("\(location)\(excerpt(cell))节次无效、不连续或有多列候选，请核对节次列。")
                    } else {
                        result.warnings.append("\(location)\(excerpt(cell))没有对应星期列，已跳过。请核对表头和空列。")
                    }
                    continue
                }

                // HTML 的跨行格末尾附有覆盖的完整节次，对格内所有课程生效。
                var fallback = rowPeriod
                if let split = cell.lastIndex(where: \.isNewline) {
                    let last = String(cell[cell.index(after: split)...]).trimmingCharacters(in: .whitespaces)
                    if matches(explicitPeriod, in: last).first == (last.startIndex..<last.endIndex),
                       let period = parsePeriods(last) {
                        fallback = period
                        cell = String(cell[..<split])
                    }
                }
                result.read(cell, columnDay: day, rowPeriod: fallback, location: location)
            }
        }
        return result.outcome(empty: header == rows.count - 1 ? "只找到表头，没有课程数据。" : "表格里没有课程内容。")
    }

    static func cellContainsPeriod(_ cell: String) -> Bool {
        !matches(explicitPeriod, in: cell).isEmpty
    }

    static func deduplicate(_ courses: [ParsedCourse]) -> [ParsedCourse] {
        // 保留同一时段教师或教室不同的行，由 ImportPlanner 提示冲突。
        var seen = Set<ParsedCourse>()
        return courses.filter { seen.insert($0).inserted }
    }

    // MARK: - 自由文本

    public static func parseLines(_ text: String, totalWeeks: Int = 20) -> ParseOutcome {
        guard !hasEncodingError(text) else { return encodingError }
        var result = ParsedRows(totalWeeks: totalWeeks)
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (offset, line) in lines.enumerated() {
            // 分号既可能分隔两门课，也可能分隔两段周次。
            var entries: [String] = []
            for fragment in line.split(whereSeparator: { $0 == ";" || $0 == "；" }) {
                let part = fragment.trimmingCharacters(in: .whitespaces)
                guard !part.isEmpty else { continue }
                if !entries.isEmpty, parseWeekday(part) == nil,
                   parseWeeks(part, totalWeeks: totalWeeks) != nil || matches(barePeriod, in: part).count == 1 {
                    entries[entries.count - 1] += "；" + part
                } else {
                    entries.append(part)
                }
            }
            for entry in entries {
                result.read(entry, columnDay: nil, rowPeriod: nil, location: "第 \(offset + 1) 行")
            }
        }
        return result.outcome(empty: "没有找到同时包含星期和节次的行。")
    }
}
