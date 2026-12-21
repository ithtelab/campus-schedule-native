import Foundation

/// A single lesson, addressed by the original local course and teaching day.
/// Never rewrite the room on the recurring course itself.
struct AcademicRoomChange: Equatable, Codable, Sendable {
    let courseID: String
    let week: Int
    let title: String
    let from: String
    let to: String
    let day: Date
}

enum AcademicRoomPlan {
    /// nil means the entire batch requires review. An empty list means there
    /// is no future move to apply, e.g. only the source row grouping changed.
    /// The caller verifies local ID bindings and passes only untouched,
    /// app-generated room exceptions in adjustments.
    static func changes(before: AcademicVerifiedSource, after: AcademicVerifiedSource,
                        local: [String: ParsedCourse], adjustments: [String: [Int: String]],
                        semesterStart: Date, totalWeeks: Int, periods: [ArchivedPeriod],
                        now: Date) -> [AcademicRoomChange]? {
        let calendar = ScheduleRules.calendar
        let monday = calendar.startOfDay(for: semesterStart)
        guard (1...53).contains(totalWeeks), calendar.component(.weekday, from: monday) == 2,
              validPeriods(periods), validTag(before.studentTag), validTag(before.termTag),
              before.sameAccountAndTerm(as: after),
              let original = lessons(in: before, totalWeeks: totalWeeks, periodCount: periods.count),
              let updated = lessons(in: after, totalWeeks: totalWeeks, periodCount: periods.count),
              original.count == updated.count,
              let ids = localIDs(for: original, local: local, adjustments: adjustments) else { return nil }

        var changes: [AcademicRoomChange] = []
        let oldSlots = original.keys.sorted()
        var previous: Slot?
        for slot in oldSlots {
            if let previous, previous.week == slot.week, previous.weekday == slot.weekday,
               previous.end >= slot.start { return nil }
            previous = slot
            guard let old = original[slot], let new = updated[slot],
                  old.task == new.task, old.title == new.title, old.teacher == new.teacher,
                  let id = ids[slot], let course = local[id],
                  let day = calendar.date(byAdding: .day, value: (slot.week - 1) * 7 + slot.weekday, to: monday),
                  let start = ScheduleRules.date(day: day, time: periods[slot.start - 1].start) else { return nil }

            // A school may rewrite a full series retrospectively. Its archive
            // can then disagree with our past rooms even on the next check.
            guard start > now else { continue }
            let current = adjustments[id]?[slot.week] ?? course.room
            guard validRoom(current), ScheduleRules.needsMove(from: current, to: old.room) == false,
                  let moved = ScheduleRules.needsMove(from: current, to: new.room) else { return nil }
            guard moved else { continue }

            changes.append(AcademicRoomChange(courseID: id, week: slot.week, title: old.title,
                                              from: current, to: new.room, day: day))
        }
        return changes
    }

    private struct Slot: Hashable, Comparable {
        let week: Int
        let weekday: Int
        let start: Int
        let end: Int

        init(_ course: ParsedCourse, week: Int) {
            self.week = week
            weekday = course.weekday
            start = course.startPeriod
            end = course.endPeriod
        }

        static func < (lhs: Slot, rhs: Slot) -> Bool {
            (lhs.week, lhs.weekday, lhs.start, lhs.end) < (rhs.week, rhs.weekday, rhs.start, rhs.end)
        }
    }

    private struct Lesson {
        let task: String
        let title: String
        let teacher: String
        let room: String
    }

    /// Compare actual dated slots, not the number of rows on the website.
    /// A week-specific move can split one row into three or combine them again.
    private static func lessons(in source: AcademicVerifiedSource, totalWeeks: Int,
                                periodCount: Int) -> [Slot: Lesson]? {
        guard (1...400).contains(source.tasks.count) else { return nil }
        var result: [Slot: Lesson] = [:]
        for (course, task) in source.tasks {
            guard validTag(task), validTag(course.title), CourseDisplay.teacher(course.teacher) != nil,
                  validRoom(course.room), (0...6).contains(course.weekday),
                  course.startPeriod > 0, course.endPeriod >= course.startPeriod, course.endPeriod <= periodCount,
                  !course.weeks.isEmpty, course.weeks.allSatisfy({ (1...totalWeeks).contains($0) }) else { return nil }
            let lesson = Lesson(task: task, title: course.title, teacher: course.teacher, room: course.room)
            for week in course.weeks {
                let slot = Slot(course, week: week)
                guard result[slot] == nil else { return nil }
                result[slot] = lesson
            }
        }
        return result
    }

    /// Extra personal courses are fine. The weeks, weekday, periods and
    /// teacher of every linked course must still match all its source slots.
    private static func localIDs(for original: [Slot: Lesson], local: [String: ParsedCourse],
                                 adjustments: [String: [Int: String]]) -> [Slot: String]? {
        var result: [Slot: String] = [:]
        var linkedIDs = Set<String>()
        for (id, course) in local {
            let slots = course.weeks.map { Slot(course, week: $0) }
            guard slots.contains(where: { original[$0] != nil }) else { continue }
            guard validTag(id), validRoom(course.room) else { return nil }
            var task: String?
            for slot in slots {
                guard let lesson = original[slot], lesson.title == course.title, lesson.teacher == course.teacher,
                      result[slot] == nil, task == nil || task == lesson.task else { return nil }
                result[slot] = id
                task = lesson.task
            }
            linkedIDs.insert(id)
        }
        guard result.count == original.count else { return nil }
        for (id, rooms) in adjustments {
            guard linkedIDs.contains(id), let course = local[id],
                  rooms.allSatisfy({ course.weeks.contains($0.key) && validRoom($0.value) }) else { return nil }
        }
        return result
    }

    private static func validPeriods(_ periods: [ArchivedPeriod]) -> Bool {
        guard (1...20).contains(periods.count) else { return false }
        return periods.enumerated().allSatisfy { index, period in
            period.index == index + 1 && ScheduleArchive.isClockTime(period.start)
                && ScheduleArchive.isClockTime(period.end) && period.start < period.end
                && (index == 0 || periods[index - 1].end <= period.start)
        }
    }

    private static func validTag(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func validRoom(_ value: String) -> Bool {
        guard let room = CourseDisplay.room(value),
              room.rangeOfCharacter(from: .controlCharacters) == nil,
              room.rangeOfCharacter(from: CharacterSet(charactersIn: "/／|、,，;；?？")) == nil,
              room.rangeOfCharacter(from: .alphanumerics) != nil else { return false }
        let key = room.lowercased().filter { !$0.isWhitespace }
        guard !["tbd", "tba", "null", "nil", "无", "暂无", "未知", "不详", "另行通知"].contains(key) else { return false }
        return !["待定", "待确认", "待通知", "或"].contains { key.contains($0) }
    }
}
