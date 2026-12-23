import Foundation

/// 同学之间交换的独立文档。只允许下列字段离开设备，禁止复用备份、课程模型或页面快照的编码。
struct ClassmateSchedule: Codable, Equatable, Sendable {
    static let fileExtension = "kejiance"
    static let identifier = "com.ithtelab.campustimetable.schedule"
    static let maximumBytes = 1_048_576
    static let maximumLessons = 300
    private static let version = 1

    struct Period: Codable, Equatable, Sendable {
        let start: String
        let end: String
    }

    struct Term: Codable, Equatable, Sendable {
        let firstMonday: String
        let totalWeeks: Int
        let periods: [Period]

        init(startDate: Date, totalWeeks: Int, periods: [Period]) {
            let parts = ScheduleRules.calendar.dateComponents([.year, .month, .day], from: startDate)
            self.firstMonday = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            self.totalWeeks = totalWeeks
            self.periods = periods
        }

        var startDate: Date? {
            let cal = ScheduleRules.calendar
            let parts = firstMonday.split(separator: "-", omittingEmptySubsequences: false)
            guard firstMonday.utf8.count == 10, parts.count == 3,
                  let year = Int(parts[0]), (1900...2200).contains(year),
                  let month = Int(parts[1]), let day = Int(parts[2]),
                  let date = cal.date(from: DateComponents(year: year, month: month, day: day)),
                  cal.component(.weekday, from: date) == 2,
                  Term(startDate: date, totalWeeks: totalWeeks, periods: []).firstMonday == firstMonday
            else { return nil }
            return date
        }

        fileprivate var isValid: Bool {
            guard startDate != nil, (1...53).contains(totalWeeks), (1...20).contains(periods.count) else { return false }
            var last = ""
            for period in periods {
                guard ClassmateSchedule.isTime(period.start), ClassmateSchedule.isTime(period.end),
                      period.start < period.end, last <= period.start else { return false }
                last = period.end
            }
            return true
        }

        func mismatch(with target: Term) -> String? {
            if firstMonday != target.firstMonday { return "第一周周一不同" }
            if totalWeeks != target.totalWeeks { return "学期周数不同" }
            if periods != target.periods { return "上下课时间不同" }
            return nil
        }
    }

    /// 保留实际调整，原课次用周次定位。临时地点和常规地点遵从同一分享选项。
    struct Change: Codable, Equatable, Sendable {
        let originalWeek: Int
        let cancelled: Bool
        let newDayOffset: Int?
        let start: String?
        let end: String?
        let room: String?
    }

    struct Lesson: Codable, Equatable, Sendable {
        let title: String
        let weekday: Int
        let startPeriod: Int
        let endPeriod: Int
        let weeks: [Int]
        let room: String?
        let teacher: String?
        let changes: [Change]

        var course: ParsedCourse {
            ParsedCourse(title: title, teacher: teacher ?? "", room: room ?? "", weekday: weekday,
                         startPeriod: startPeriod, endPeriod: endPeriod, weeks: Set(weeks))
        }

        fileprivate func keeping(weeks included: Set<Int>) -> Self {
            Self(title: title, weekday: weekday, startPeriod: startPeriod, endPeriod: endPeriod,
                 weeks: weeks.filter(included.contains), room: room, teacher: teacher,
                 changes: changes.filter { included.contains($0.originalWeek) })
        }

        /// 校验节次后调用。隐藏地点时，纯换教室不能变成锁死原作息的一次调课。
        fileprivate func withVisibleChanges(in term: Term) -> Self {
            let visible = changes.filter { change in
                change.cancelled || change.newDayOffset != (change.originalWeek - 1) * 7 + weekday
                    || change.start != term.periods[startPeriod - 1].start
                    || change.end != term.periods[endPeriod - 1].end
                    || (change.room != nil && change.room != room)
            }
            return Self(title: title, weekday: weekday, startPeriod: startPeriod, endPeriod: endPeriod,
                        weeks: weeks, room: room, teacher: teacher, changes: visible)
        }
    }

    struct Source {
        let localID: String
        let course: ParsedCourse
    }

    enum Issue: LocalizedError, Equatable {
        case tooLarge, empty, invalidFile, unsupported, calendar, invalidLesson, invalidChange, duplicated, otherTerm
        var errorDescription: String? {
            switch self {
            case .tooLarge: "分享文件过大。请分批分享，每次最多 300 条、1 MB。"
            case .empty: "请至少选一条课程安排。"
            case .invalidFile: "文件不是完整的课间册分享课表，请让同学重新分享。"
            case .unsupported: "这份课表使用了新版格式，请更新课间册后再打开。"
            case .calendar: "开学日期或作息无效，请检查分享方的学期设置。"
            case .invalidLesson: "课名、星期、节次或周次不完整，请核对原课表后再分享。"
            case .invalidChange: "调停课记录与课程不匹配，请核对原课表后再分享。"
            case .duplicated: "有同名课程在同一周、同一节重复。请核对后分开分享。"
            case .otherTerm: "两份课表的学期或作息不同，请另存为一个新学期。"
            }
        }
    }

    private let format: String
    private let schema: Int
    let term: Term
    private(set) var lessons: [Lesson]

    init(term: Term, selected: [Source], exceptions: [CourseException],
         includeRooms: Bool = false, includeTeachers: Bool = false) throws {
        guard term.isValid, let first = term.startDate else { throw Issue.calendar }
        guard !selected.isEmpty else { throw Issue.empty }
        guard selected.count <= Self.maximumLessons else { throw Issue.tooLarge }
        let cal = ScheduleRules.calendar
        let byCourse = Dictionary(grouping: exceptions, by: \.courseID)
        format = Self.identifier
        schema = Self.version
        self.term = term
        lessons = try selected.map { source in
            let course = source.course
            guard course.startPeriod >= 1, course.endPeriod >= course.startPeriod,
                  course.endPeriod <= term.periods.count else { throw Issue.invalidLesson }
            let edits = try (byCourse[source.localID] ?? []).map { item -> Change in
                let week = ScheduleRules.week(on: item.day, semesterStart: first)
                guard (cal.component(.weekday, from: item.day) + 5) % 7 == course.weekday else { throw Issue.invalidChange }
                if item.cancelled {
                    return Change(originalWeek: week, cancelled: true, newDayOffset: nil,
                                  start: nil, end: nil, room: nil)
                }
                guard let start = item.start ?? ScheduleRules.date(day: item.day, time: term.periods[course.startPeriod - 1].start),
                      let end = item.end ?? ScheduleRules.date(day: item.day, time: term.periods[course.endPeriod - 1].end),
                      cal.isDate(start, inSameDayAs: end),
                      let offset = cal.dateComponents([.day], from: first, to: cal.startOfDay(for: start)).day
                else { throw Issue.invalidChange }
                return Change(originalWeek: week, cancelled: false, newDayOffset: offset,
                              start: ScheduleRules.time(start), end: ScheduleRules.time(end),
                              room: includeRooms ? CourseDisplay.room(item.room) : nil)
            }.sorted { $0.originalWeek < $1.originalWeek }
            return Lesson(title: course.title, weekday: course.weekday, startPeriod: course.startPeriod,
                          endPeriod: course.endPeriod,
                          weeks: course.weeks.isEmpty ? Array(1...term.totalWeeks) : course.weeks.sorted(),
                          room: includeRooms ? CourseDisplay.room(course.room) : nil,
                          teacher: includeTeachers ? CourseDisplay.teacher(course.teacher) : nil, changes: edits)
        }
        try validate()
        lessons = lessons.map { $0.withVisibleChanges(in: term) }
    }

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(self)
        guard bytes.count <= Self.maximumBytes else { throw Issue.tooLarge }
        return bytes
    }

    static func read(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw Issue.tooLarge }
        struct Header: Decodable { let format: String; let schema: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: bytes),
              header.format == identifier else { throw Issue.invalidFile }
        guard header.schema == version else { throw Issue.unsupported }
        guard var schedule = try? decoder.decode(Self.self, from: bytes) else { throw Issue.invalidFile }
        try schedule.validate()
        let term = schedule.term
        schedule.lessons = schedule.lessons.map { $0.withVisibleChanges(in: term) }
        return schedule
    }

    private static func isTime(_ clock: String) -> Bool {
        let bytes = Array(clock.utf8)
        return bytes.count == 5 && bytes[2] == 58 && bytes.enumerated().allSatisfy {
            $0.offset == 2 || (48...57).contains($0.element)
        } && ScheduleArchive.isClockTime(clock)
    }

    private static func validText(_ value: String?) -> Bool {
        guard let value else { return true }
        return value.utf8.count <= 512 && value.unicodeScalars.allSatisfy { scalar in
            !CharacterSet.newlines.contains(scalar) && scalar.value >= 32 &&
                !(0x7f...0x9f).contains(scalar.value) && !(0x202a...0x202e).contains(scalar.value)
                && !(0x2066...0x2069).contains(scalar.value)
        }
    }

    private func validate() throws {
        guard format == Self.identifier, schema == Self.version else { throw Issue.invalidFile }
        guard term.isValid else { throw Issue.calendar }
        guard !lessons.isEmpty else { throw Issue.empty }
        guard lessons.count <= Self.maximumLessons else { throw Issue.tooLarge }
        var covered: [Slot: Set<Int>] = [:]
        for lesson in lessons {
            guard Self.validText(lesson.title), Self.validText(lesson.room), Self.validText(lesson.teacher),
                  !lesson.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (0...6).contains(lesson.weekday), lesson.startPeriod >= 1,
                  lesson.startPeriod <= lesson.endPeriod, lesson.endPeriod <= term.periods.count,
                  !lesson.weeks.isEmpty, lesson.weeks.count <= term.totalWeeks,
                  lesson.weeks == Set(lesson.weeks).sorted(), lesson.weeks.allSatisfy({ (1...term.totalWeeks).contains($0) })
            else { throw Issue.invalidLesson }
            let key = Slot(lesson.course)
            guard covered[key, default: []].isDisjoint(with: lesson.weeks) else { throw Issue.duplicated }
            covered[key, default: []].formUnion(lesson.weeks)
            var edited: Set<Int> = []
            for change in lesson.changes {
                guard lesson.weeks.contains(change.originalWeek), edited.insert(change.originalWeek).inserted,
                      Self.validText(change.room) else { throw Issue.invalidChange }
                if change.cancelled {
                    guard change.start == nil, change.end == nil, change.newDayOffset == nil,
                          change.room == nil else { throw Issue.invalidChange }
                } else {
                    guard let offset = change.newDayOffset, (0..<(7 * term.totalWeeks)).contains(offset),
                          let start = change.start, let end = change.end,
                          Self.isTime(start), Self.isTime(end), start < end else { throw Issue.invalidChange }
                }
            }
        }
    }

    private struct Slot: Hashable {
        let title: String
        let weekday: Int
        let start: Int
        let end: Int

        init(_ course: ParsedCourse) {
            title = course.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            weekday = course.weekday
            start = course.startPeriod
            end = course.endPeriod
        }
    }

    struct Addition: Equatable, Sendable {
        let index: Int
        let missing: Lesson?
        let skippedWeeks: Set<Int>
    }

    /// 接收同学的课表只补空缺。即使对方有新地点或停课记录，也不修改本机已存在的那次课。
    func additions(to target: Term, existing: [ParsedCourse]) throws -> [Addition] {
        try validate()
        guard term.mismatch(with: target) == nil else { throw Issue.otherTerm }
        var covered: [Slot: Set<Int>] = [:]
        for item in existing {
            let weeks = item.weeks.isEmpty ? Set(1...term.totalWeeks) : item.weeks
            covered[Slot(item), default: []].formUnion(weeks)
        }
        return lessons.enumerated().map { index, lesson in
            let skip = covered[Slot(lesson.course), default: []].intersection(lesson.weeks)
            let needed = Set(lesson.weeks).subtracting(skip)
            return Addition(index: index, missing: needed.isEmpty ? nil : lesson.keeping(weeks: needed), skippedWeeks: skip)
        }
    }
}
