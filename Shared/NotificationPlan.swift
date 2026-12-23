import Foundation

struct CourseReminder: Equatable, Sendable {
    var date: Date
    var id: String
    var title: String
    var body: String
    var destination: URL? = nil
}

struct ReminderChanges {
    let obsolete: [String]
    let additions: [CourseReminder]

    static func prioritized(_ events: [CourseReminder], limit: Int) -> [CourseReminder] {
        Array(events.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            let firstIsExam = $0.id.hasPrefix("exam.")
            let secondIsExam = $1.id.hasPrefix("exam.")
            if firstIsExam != secondIsExam { return firstIsExam }
            return $0.id < $1.id
        }.prefix(max(0, limit)))
    }

    static func refillDate(desired: [CourseReminder], availableCount: Int, now: Date) -> Date? {
        guard availableCount > desired.count else { return nil }
        let earliest = now.addingTimeInterval(5 * 60)
        guard !desired.isEmpty else { return now.addingTimeInterval(6 * 3600) }
        let slot = desired[(desired.count - 1) / 3].date.addingTimeInterval(60)
        return max(earliest, slot)
    }

    init(pending: [String: CourseReminder], desired: [CourseReminder]) {
        let ids = Set(desired.map(\.id))
        obsolete = pending.keys.filter { !ids.contains($0) }
        additions = desired.filter { pending[$0.id] != $0 }
    }
}

enum NotificationPlan {
    /// 短课若会在上课前或刚开课时预告下课，改在实际下课时提醒。
    static func endLeadMinutes(for course: CourseOccurrence, requested: Int) -> Int {
        guard requested > 0, Double(requested) * 60 < course.end.timeIntervalSince(course.start) else { return 0 }
        return requested
    }

    static func make(courses: [CourseOccurrence], now: Date, enabled: Bool, lead: Int,
                     endEnabled: Bool, endLead: Int, limit: Int = 60) -> [CourseReminder] {
        var events: [CourseReminder] = []
        let valid = courses.filter { $0.start < $0.end && $0.end > now }
        let lessons = endEnabled
            ? CourseLivePlan.mergedHandoffs(in: valid.sorted(by: ScheduleRules.chronological), hideMuted: true)
            : valid
        for course in lessons where course.remindersEnabled {
            let key = course.occurrenceKey.identifier
            let destination = CourseDeepLink.url(courseID: course.courseID, termID: course.termID, occurrenceID: course.id)
            if enabled {
                events.append(.init(date: course.start.addingTimeInterval(-Double(max(0, lead)) * 60),
                    id: key + ".start", title: (course.isTeaching == true ? "即将授课 · " : "即将上课 · ") + course.title,
                    body: CourseDisplay.room(course.room) ?? (ScheduleRules.time(course.start) + (course.isTeaching == true ? " 授课" : " 上课")),
                    destination: destination))
            }
            if endEnabled {
                let next = course.nextTitle.flatMap { title -> String? in
                    guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                    return "下一节：" + CourseDisplay.details([title, CourseDisplay.room(course.nextRoom)])
                }
                let advance = endLeadMinutes(for: course, requested: endLead)
                let early = advance > 0
                let fireDate = course.end.addingTimeInterval(-Double(advance) * 60)
                let endTitle = course.isTeaching == true
                    ? (early ? "即将结束授课 · " : "授课结束 · ")
                    : (early ? "即将下课 · " : "下课了 · ")
                events.append(.init(date: fireDate,
                    id: key + ".end", title: endTitle + course.title,
                    body: next ?? (early ? "本次课程即将结束" : "本次课程已结束"), destination: destination))
            }
        }
        return Array(events.filter { $0.date > now }.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }.prefix(max(0, limit)))
    }
}

enum WidgetTimelinePlan {
    static func dates(courses: [CourseOccurrence], now: Date, leadMinutes: Int = 10) -> [Date] {
        let tomorrow = ScheduleRules.calendar.date(byAdding: .day, value: 1, to: ScheduleRules.calendar.startOfDay(for: now))!
        let horizon = tomorrow.addingTimeInterval(86400)
        var dates: Set<Date> = [now, tomorrow]
        for course in courses where course.end > now && course.start < horizon {
            let preparation = course.start.addingTimeInterval(-Double(min(120, max(0, leadMinutes))) * 60)
            if preparation > now { dates.insert(preparation) }
            if course.start > now { dates.insert(course.start) }
            dates.insert(course.end)
        }
        return dates.sorted()
    }
}
