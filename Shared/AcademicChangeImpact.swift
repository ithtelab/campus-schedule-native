import Foundation

/// 用保存时相同的节次、周次裁剪规则预检。课程有剩余周次时保留待办。
struct AcademicChangeImpact: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let removedWeeks: Set<Int>
    let removesCourse: Bool
    let adjustmentCount: Int
    let taskCount: Int
    let crossesBoundary: Bool
    let detail: String

    static func evaluate(courses: [SearchableCourse], semesterStart: Date, totalWeeks: Int,
                         exceptions: [CourseException], tasks: [CourseTask],
                         periodCount: Int, weeks: Int) -> [Self] {
        let adjusted = ArchiveMapping.adjustCourses(courses, totalWeeks: weeks, periodCount: periodCount,
            periodsOf: { ($0.startPeriod, $0.endPeriod) }, weeksOf: { $0.weeks },
            apply: { course, remaining in
                var retained = course
                retained.weeks = remaining
                return retained
            })
        let retained = Dictionary(adjusted.kept.map { ($0.id, $0.weeks) }, uniquingKeysWith: { first, _ in first })
        let adjustments = Dictionary(grouping: exceptions, by: \.courseID)
        let tasksByCourse = Dictionary(grouping: tasks, by: \.courseID)

        // 修改开学日会同步平移原日期和调课日期，二者相对于学期的周次不变。
        func inside(_ date: Date) -> Bool {
            let week = ScheduleRules.week(on: date, semesterStart: semesterStart)
            return week > 0 && week <= weeks
        }

        return courses.compactMap { course in
            let removesCourse = retained[course.id] == nil
            let removedWeeks = course.weeks.subtracting(retained[course.id] ?? [])
            let changes = adjustments[course.id] ?? []
            let crossesBoundary = !removesCourse && changes.contains { item in
                guard !item.cancelled, let moved = item.start else { return false }
                return inside(item.day) != inside(moved)
            }
            let adjustmentCount = changes.filter { removesCourse || !inside($0.day) }.count
            let taskCount = removesCourse ? (tasksByCourse[course.id]?.count ?? 0) : 0
            guard removesCourse || !removedWeeks.isEmpty || adjustmentCount > 0 || crossesBoundary else { return nil }

            let periods = course.startPeriod == course.endPeriod
                ? "第 \(course.startPeriod) 节" : "第 \(course.startPeriod)–\(course.endPeriod) 节"
            var parts = ["\(CourseSearch.weekdayName(course.weekday)) · \(periods)"]
            if crossesBoundary {
                parts.append("原日期和调课日期分处新学期范围内外。请先在课程详情里恢复这次调课。")
            } else {
                let label = CourseSearch.weeksText(removedWeeks, totalWeeks: max(1, totalWeeks))
                if removesCourse {
                    parts.append("整门课将移除（\(label)）。")
                } else if !removedWeeks.isEmpty {
                    parts.append("移除 \(label) 的安排，保留其他周次。")
                }
                var associated: [String] = []
                if adjustmentCount > 0 { associated.append("\(adjustmentCount) 条调停课记录") }
                if taskCount > 0 { associated.append("\(taskCount) 项待办") }
                if !associated.isEmpty { parts.append("同时移除" + associated.joined(separator: "、") + "。") }
            }
            return .init(id: course.id, title: course.title, removedWeeks: removedWeeks, removesCourse: removesCourse,
                         adjustmentCount: adjustmentCount, taskCount: taskCount, crossesBoundary: crossesBoundary,
                         detail: parts.joined(separator: "\n"))
        }
    }
}
