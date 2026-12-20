import Foundation

/// 一个学期中所选教学周的视图数据。所有统计都按课次实际开始的那一天归属。
struct InkWeek: Sendable {
    let items: [CourseOccurrence]
    let focus: CourseOccurrence?
    let completed: Int
    let activeIDs: Set<String>
    let hasWeekend: Bool
    let isThisWeek: Bool
    private let counts: [Int]

    init(occurrences: [CourseOccurrence], week: Int, semesterStart: Date, now: Date) {
        let calendar = ScheduleRules.calendar
        var daily = Array(repeating: 0, count: 7)
        // 周次范围与归档一致。开学前的第 0 周不能被误认成第 1 周。
        guard (1...53).contains(week),
              let start = calendar.date(byAdding: .day, value: (week - 1) * 7,
                                        to: calendar.startOfDay(for: semesterStart)),
              let end = calendar.date(byAdding: .day, value: 7, to: start) else {
            items = []
            focus = nil
            completed = 0
            activeIDs = []
            hasWeekend = false
            isThisWeek = false
            counts = daily
            return
        }

        let current = start <= now && now < end
        var lessons: [CourseOccurrence] = []
        var finished = 0
        var active = Set<String>()
        for lesson in occurrences where start <= lesson.start && lesson.start < end && lesson.start < lesson.end {
            lessons.append(lesson)
            let day = (calendar.component(.weekday, from: lesson.start) + 5) % 7
            daily[day] += 1
            if lesson.end <= now {
                finished += 1
            } else if current && lesson.start <= now {
                active.insert(lesson.id)
            }
        }
        // 仅排序选中周。未结束的第一节必然先于所有未来课，重叠课遵循组件的同一顺序。
        lessons.sort(by: ScheduleRules.chronological)
        items = lessons
        focus = current ? lessons.first(where: { $0.end > now }) : nil
        completed = finished
        activeIDs = active
        hasWeekend = daily[5] + daily[6] > 0
        isThisWeek = current
        counts = daily
    }

    /// 周一为 0，周日为 6。
    func count(on day: Int) -> Int {
        counts.indices.contains(day) ? counts[day] : 0
    }
}
