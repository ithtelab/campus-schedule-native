import Foundation

/// 搜索当前学期的课程。同一教学任务的多个时段合并展示，不同班分开。
public enum CourseSearch {

    /// 一条搜索结果：一门课及其全部上课时段。
    public struct Variant: Equatable, Sendable, Identifiable {
        public let id: String
        public let slot: String
        public let weeksText: String
    }

    public struct Hit: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var teacher: String
        public var room: String
        public var teaching: TeachingAssignment? = nil
        public var variants: [Variant]
        public var slots: [String] { variants.map(\.slot) }
    }

    private struct GroupKey: Hashable {
        let title: String
        let teacher: String
        let room: String
        let teaching: TeachingAssignment?
    }

    /// 固定课程与单次调课共用匹配规则，例如 B205 能搜到「教学楼 B · 205」。
    public static func matches(query: String, title: String, teacher: String, room: String,
                               teaching: TeachingAssignment? = nil) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || title.localizedCaseInsensitiveContains(text)
            || CourseDisplay.teacher(teacher)?.localizedCaseInsensitiveContains(text) == true { return true }
        func compact(_ value: String) -> String {
            value.filter { !$0.isWhitespace && $0 != "·" && $0 != "•" }
        }
        let key = compact(text)
        func contains(_ value: String) -> Bool {
            value.localizedCaseInsensitiveContains(text)
                || (!key.isEmpty && compact(value).localizedCaseInsensitiveContains(key))
        }
        if let room = CourseDisplay.room(room), contains(room) { return true }
        guard let teaching else { return false }
        return contains(teaching.groupLabel) || contains(teaching.campus) || contains(teaching.taskCode)
    }

    /// 搜索课程。
    ///
    /// - Parameters:
    ///   - courses: 候选课程。
    ///   - query: 查询串，空串返回全部（按名称排序）。
    ///   - totalWeeks: 学期总周数，用于生成周次说明。
    public static func search(_ courses: [SearchableCourse], query: String,
                              totalWeeks: Int, limit: Int = 40) -> [Hit] {
        let matched = courses.filter { course in
            matches(query: query, title: course.title, teacher: course.teacher,
                    room: course.room, teaching: course.teaching)
        }

        // 合班顺序不影响分组，展示时沿用最早时段的原始班名顺序。
        let grouped = Dictionary(grouping: matched) { course in
            var assignment = course.teaching
            assignment?.groups.sort()
            return GroupKey(title: course.title, teacher: CourseDisplay.teacher(course.teacher) ?? "",
                            room: CourseDisplay.room(course.room) ?? "", teaching: assignment)
        }

        let hits: [Hit] = grouped.compactMap { key, group in
            let ordered = group.sorted {
                ($0.weekday, $0.startPeriod, $0.endPeriod, $0.id) < ($1.weekday, $1.startPeriod, $1.endPeriod, $1.id)
            }
            guard let first = ordered.first else { return nil }
            let variants = ordered.map { course in
                Variant(id: course.id, slot: "\(weekdayName(course.weekday)) 第\(course.startPeriod)–\(course.endPeriod)节",
                        weeksText: weeksText(course.weeks, totalWeeks: totalWeeks))
            }
            return Hit(id: first.id, title: key.title, teacher: key.teacher, room: key.room,
                       teaching: first.teaching, variants: variants)
        }
        return Array(hits.sorted { lhs, rhs in
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            if lhs.teacher != rhs.teacher { return lhs.teacher < rhs.teacher }
            let left = (lhs.teaching?.groupLabel ?? "", lhs.teaching?.campus ?? "",
                        lhs.teaching?.taskCode ?? "", lhs.room, lhs.id)
            let right = (rhs.teaching?.groupLabel ?? "", rhs.teaching?.campus ?? "",
                         rhs.teaching?.taskCode ?? "", rhs.room, rhs.id)
            return left < right
        }.prefix(limit))
    }

    /// 周次说明。整学期不啰嗦，单双周直接说。
    public static func weeksText(_ weeks: Set<Int>, totalWeeks: Int) -> String {
        guard !weeks.isEmpty else { return "整学期" }
        if weeks.count >= totalWeeks { return "整学期" }
        let odd = Set(stride(from: 1, through: totalWeeks, by: 2))
        let even = Set(stride(from: 2, through: totalWeeks, by: 2))
        if weeks == odd { return "单周" }
        if weeks == even { return "双周" }

        let sorted = weeks.sorted()
        var parts: [String] = []
        var start = sorted[0]
        var previous = sorted[0]
        for week in sorted.dropFirst() {
            if week == previous + 1 { previous = week; continue }
            parts.append(start == previous ? "\(start)" : "\(start)-\(previous)")
            start = week; previous = week
        }
        parts.append(start == previous ? "\(start)" : "\(start)-\(previous)")
        return parts.joined(separator: ",") + " 周"
    }

    public static func weekdayName(_ weekday: Int) -> String {
        let names = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]
        guard weekday >= 0, weekday < names.count else { return "未知" }
        return names[weekday]
    }
}

/// 搜索只关心这几个字段，避免把整个视图模型带进 Shared。
public struct SearchableCourse: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var teacher: String
    public var room: String
    public var weekday: Int
    public var startPeriod: Int
    public var endPeriod: Int
    public var weeks: Set<Int>
    public var teaching: TeachingAssignment?

    public init(id: String, title: String, teacher: String, room: String,
                weekday: Int, startPeriod: Int, endPeriod: Int, weeks: Set<Int>,
                teaching: TeachingAssignment? = nil) {
        self.id = id
        self.title = title
        self.teacher = teacher
        self.room = room
        self.weekday = weekday
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.weeks = weeks
        self.teaching = teaching
    }
}
