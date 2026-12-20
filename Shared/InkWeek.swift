import Foundation

/// 一个学期中所选教学周的视图数据。所有统计都按课次实际开始的那一天归属。
struct InkWeek: Sendable {
    let items: [CourseOccurrence]
    let focus: CourseOccurrence?
    let completed: Int
    let activeIDs: Set<String>
    let conflictIDs: Set<String>
    let completedIDs: Set<String>
    let hasWeekend: Bool
    let isThisWeek: Bool
    private let counts: [Int]

    /// The store has already sorted the semester by the actual start time.
    /// A swipe should only inspect the lessons in the requested week.
    init(sortedSemester: [CourseOccurrence], week: Int, semesterStart: Date, now: Date,
         isCurrentTerm: Bool) {
        let calendar = ScheduleRules.calendar
        func lowerBound(_ date: Date) -> Int {
            var low = 0, high = sortedSemester.count
            while low < high {
                let mid = low + (high - low) / 2
                if sortedSemester[mid].start < date { low = mid + 1 }
                else { high = mid }
            }
            return low
        }
        let items: [CourseOccurrence]
        if (1...53).contains(week),
           let start = calendar.date(byAdding: .day, value: (week - 1) * 7,
                                     to: calendar.startOfDay(for: semesterStart)),
           let end = calendar.date(byAdding: .day, value: 7, to: start) {
            items = Array(sortedSemester[lowerBound(start)..<lowerBound(end)])
        } else { items = [] }
        self.init(occurrences: items, week: week, semesterStart: semesterStart, now: now,
                  isCurrentTerm: isCurrentTerm)
    }

    init(occurrences: [CourseOccurrence], week: Int, semesterStart: Date, now: Date,
         isCurrentTerm: Bool = true) {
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
            conflictIDs = []
            completedIDs = []
            hasWeekend = false
            isThisWeek = false
            counts = daily
            return
        }

        let current = isCurrentTerm && start <= now && now < end
        var lessons: [CourseOccurrence] = []
        var finished = Set<String>()
        var active = Set<String>()
        for lesson in occurrences where start <= lesson.start && lesson.start < end && lesson.start < lesson.end {
            lessons.append(lesson)
            let day = (calendar.component(.weekday, from: lesson.start) + 5) % 7
            daily[day] += 1
            if lesson.end <= now {
                finished.insert(lesson.id)
            } else if current && lesson.start <= now {
                active.insert(lesson.id)
            }
        }
        // 仅排序选中周。未结束的第一节必然先于所有未来课，重叠课遵循组件的同一顺序。
        lessons.sort(by: ScheduleRules.chronological)
        items = lessons
        focus = current ? lessons.first(where: { $0.end > now }) : nil
        completed = finished.count
        completedIDs = finished
        activeIDs = active
        // A short cell may share a touch area with a neighbour. Only mark
        // genuine time overlaps, including lessons displayed outside the grid.
        var overlapping = Set<String>()
        var furthest: CourseOccurrence?
        for item in lessons {
            if let prior = furthest, item.start < prior.end {
                overlapping.insert(prior.id)
                overlapping.insert(item.id)
            }
            if item.end > (furthest?.end ?? .distantPast) { furthest = item }
        }
        conflictIDs = overlapping
        hasWeekend = daily[5] + daily[6] > 0
        isThisWeek = current
        counts = daily
    }

    /// 周一为 0，周日为 6。
    func count(on day: Int) -> Int {
        counts.indices.contains(day) ? counts[day] : 0
    }

    /// Follow the calendar at midnight only when the page was following this week.
    static func followingWeek(selected: Int, previousDay: Date, newDay: Date,
                              semesterStart: Date, totalWeeks: Int) -> Int {
        let previous = ScheduleRules.week(on: previousDay, semesterStart: semesterStart)
        let next = ScheduleRules.week(on: newDay, semesterStart: semesterStart)
        guard previous == selected, next > 0, next <= totalWeeks else { return selected }
        return next
    }
}
