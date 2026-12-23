import Foundation

/// 只传入同一学期的数据。搜索要同时说明原定的课去了哪里，以及从别周调进来的课。
struct WeekCourseChanges {
    enum Status: Equatable {
        case regular(CourseOccurrence)
        case cancelled(CourseException)
        case rescheduled(CourseOccurrence)
        case incoming(CourseOccurrence)
    }

    private var original: [String: Status] = [:]
    private var incoming: [String: [CourseOccurrence]] = [:]

    init(week: Int, semesterStart: Date, exceptions: [CourseException], occurrences: [CourseOccurrence]) {
        let calendar = ScheduleRules.calendar
        guard (1...53).contains(week),
              let first = calendar.date(byAdding: .day, value: (week - 1) * 7, to: calendar.startOfDay(for: semesterStart)),
              let end = calendar.date(byAdding: .day, value: 7, to: first) else { return }

        // 课次 ID 使用原日期。在原课停课、另一周的同一门课调入时，两条状态不能互相覆盖。
        let changes = Dictionary(exceptions.map { ($0.occurrenceID, $0) }, uniquingKeysWith: { _, latest in latest })
        for change in changes.values where change.cancelled && first <= change.day && change.day < end {
            original[change.courseID] = .cancelled(change)
        }
        for item in occurrences where item.start < item.end {
            let inWeek = first <= item.start && item.start < end
            if item.wasRescheduled, let change = changes[item.id] {
                if first <= change.day && change.day < end {
                    original[item.courseID] = .rescheduled(item)
                } else if inWeek {
                    incoming[item.courseID, default: []].append(item)
                }
            } else if inWeek {
                original[item.courseID] = item.wasRescheduled ? .rescheduled(item) : .regular(item)
            }
        }
    }

    func statuses(for courseID: String) -> [Status] {
        var result = original[courseID].map { [$0] } ?? []
        if let additions = incoming[courseID] {
            result += additions.sorted(by: ScheduleRules.chronological).map(Status.incoming)
        }
        return result
    }
}

extension CourseException {
    /// 仅供当天列表构造详情入口。停课前可能已改期，始终保留原课次 ID，不加入实际课表。
    func cancelledDisplayOccurrence(title: String, startTime: String, endTime: String, room baseRoom: String) -> CourseOccurrence? {
        guard cancelled,
              let start = start ?? ScheduleRules.date(day: day, time: startTime),
              let end = end ?? ScheduleRules.date(day: day, time: endTime), start < end else { return nil }
        return CourseOccurrence(id: occurrenceID, courseID: courseID, title: title, room: room ?? baseRoom,
                                start: start, end: end, remindersEnabled: false)
    }
}
