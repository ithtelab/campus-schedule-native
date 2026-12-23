import Foundation

/// 课次 ID 由原课程和原日期组成。同一份课表导入另一学期时，这两项都可能相同。
struct CourseOccurrenceKey: Hashable, Sendable {
    let termID: String?
    let occurrenceID: String

    /// 沿用通知标识的长度前缀，兼容含有句点、冒号的教务 ID。
    var identifier: String {
        termID.map { "\($0.utf8.count):\($0).\(occurrenceID)" } ?? occurrenceID
    }

    /// 旧快照可能只标注整张课表的学期。新快照的每条课次各自带学期。
    func resolvingTerm(_ fallback: String?) -> Self {
        Self(termID: termID ?? fallback, occurrenceID: occurrenceID)
    }
}

struct CourseOccurrence: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var courseID: String
    var title: String
    var room: String
    /// 教师。实时活动与组件在课前需要显示，不然用户看不出是哪门课的老师。
    var teacher: String = ""
    var start: Date
    var end: Date
    var nextTitle: String?
    var nextRoom: String?
    var remindersEnabled = true

    /// 这条安排相对课程原定时间发生了调整。
    ///
    /// 学生按原时间地点跑一趟才发现改了，因此界面必须显式提示。
    var wasRescheduled = false
    /// 原定教室，仅在 `wasRescheduled` 且教室变化时有值。
    var originalRoom: String?
    /// 是否属于单双周课程中的一种。用于课表角标。
    var weekPattern: WeekPattern = .everyWeek
    var termID: String?
    /// Use the role only. Class names and lesson notes stay out of system views.
    var isTeaching: Bool?

    var occurrenceKey: CourseOccurrenceKey { .init(termID: termID, occurrenceID: id) }
}

/// 课程的周次规律，只用于界面提示。
enum WeekPattern: String, Codable, Sendable {
    case everyWeek
    case odd
    case even
    case custom

    /// 从周次集合推断规律。空集合视为整学期。
    static func infer(from weeks: Set<Int>, totalWeeks: Int) -> WeekPattern {
        guard !weeks.isEmpty, weeks.count < totalWeeks else { return .everyWeek }
        let odd = Set(stride(from: 1, through: totalWeeks, by: 2))
        let even = Set(stride(from: 2, through: totalWeeks, by: 2))
        if weeks == odd { return .odd }
        if weeks == even { return .even }
        return .custom
    }

    /// 角标文案，整学期课程没有角标。
    var badge: String? {
        switch self {
        case .everyWeek: nil
        case .odd: "单"
        case .even: "双"
        case .custom: "部分周"
        }
    }
}

enum ScheduleRules {
    /// 由同一学期的实际课次判断。导入时已保留的冲突允许原样保留或缩短，
    /// 但不能占用原本不重叠的时间。已停课或新增的课次没有可保留的区间。
    static func newConflict(in schedule: [CourseOccurrence], replacing id: String?,
                            start: Date, end: Date) -> CourseOccurrence? {
        let current = id.flatMap { key in schedule.first { $0.id == key } }
        return schedule.first { other in
            guard other.id != id else { return false }
            let lower = max(start, other.start)
            let upper = min(end, other.end)
            guard lower < upper else { return false }
            guard let current else { return true }
            return lower < current.start || upper > current.end
        }
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// School dates are midnight in the timetable's calendar. A device in
    /// another time zone must not turn a Monday room change into Sunday.
    static func lessonDay(_ date: Date, includeYear: Bool = false, includeWeekday: Bool = true) -> String {
        var style = Date.FormatStyle.dateTime.month().day()
        if includeYear { style = style.year() }
        if includeWeekday { style = style.weekday(.abbreviated) }
        style.locale = Locale(identifier: "zh_Hans_CN")
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }
    static func week(on date: Date, semesterStart: Date) -> Int {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: semesterStart), to: calendar.startOfDay(for: date)).day ?? 0
        return days < 0 ? 0 : days / 7 + 1
    }
    static func date(day: Date, time: String) -> Date? {
        let pieces = time.split(separator: ":").compactMap { Int($0) }
        guard pieces.count == 2, (0...23).contains(pieces[0]), (0...59).contains(pieces[1]) else { return nil }
        return calendar.date(bySettingHour: pieces[0], minute: pieces[1], second: 0, of: day)
    }
    /// Groups indices of intersecting lessons. The clock strings are normalized to HH:mm.
    static func overlapGroups(_ times: [(start: String, end: String)]) -> [[Int]] {
        let sorted = times.indices.sorted { a, b in
            times[a].start == times[b].start ? a < b : times[a].start < times[b].start
        }
        var groups: [[Int]] = []
        var latestEnd = ""
        for index in sorted {
            let time = times[index]
            if let last = groups.indices.last, time.start < latestEnd {
                groups[last].append(index)
                latestEnd = max(latestEnd, time.end)
            } else {
                groups.append([index])
                latestEnd = time.end
            }
        }
        return groups
    }
    static func chronological(_ lhs: CourseOccurrence, _ rhs: CourseOccurrence) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.id != rhs.id { return lhs.id < rhs.id }
        return (lhs.termID ?? "") < (rhs.termID ?? "")
    }
    static func next(in items: [CourseOccurrence], now: Date) -> CourseOccurrence? {
        items.lazy.filter { $0.start < $0.end && $0.end > now }.min(by: chronological)
    }

    static func nextOnSameDay(after course: CourseOccurrence, in sortedItems: [CourseOccurrence]) -> CourseOccurrence? {
        guard let next = sortedItems.first(where: { $0.start >= course.end }),
              calendar.isDate(course.start, inSameDayAs: next.start) else { return nil }
        return next
    }
    static func mergeContinuous(_ items: [CourseOccurrence]) -> [CourseOccurrence] {
        var result: [CourseOccurrence] = []
        for item in items.sorted(by: chronological) {
            if let last = result.last,
               last.courseID == item.courseID, last.termID == item.termID,
               !last.wasRescheduled, !item.wasRescheduled,
               needsMove(from: last.room, to: item.room) == false,
               calendar.isDate(last.start, inSameDayAs: item.start),
               item.start >= last.end, item.start.timeIntervalSince(last.end) <= 15 * 60 {
                result[result.count - 1].end = item.end
            } else { result.append(item) }
        }
        return result
    }
    static func roomComparisonKey(_ room: String) -> String? {
        guard let text = CourseDisplay.room(room) else { return nil }
        return text.filter { !$0.isWhitespace && $0 != "·" }.lowercased()
    }

    static func needsMove(from room: String, to nextRoom: String) -> Bool? {
        guard let from = roomComparisonKey(room), let to = roomComparisonKey(nextRoom) else { return nil }
        return from != to
    }
}
