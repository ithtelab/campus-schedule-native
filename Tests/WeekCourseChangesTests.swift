import Foundation
import Testing
@testable import ScheduleCore

struct WeekCourseChangesTests {
    private let calendar = ScheduleRules.calendar

    private func day(_ offset: Int, hour: Int = 0) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour))!
        return calendar.date(byAdding: .day, value: offset, to: monday)!
    }

    private func lesson(_ id: String, original: Int, actual: Int, hour: Int = 9) -> CourseOccurrence {
        CourseOccurrence(id: "\(id):\(Int(day(original).timeIntervalSince1970))", courseID: id,
                         title: "设计基础", room: "东校区 B205", start: day(actual, hour: hour),
                         end: day(actual, hour: hour + 1), wasRescheduled: actual != original)
    }

    private func schedule(_ week: Int, _ changes: [CourseException],
                          _ lessons: [CourseOccurrence]) -> WeekCourseChanges {
        WeekCourseChanges(week: week, semesterStart: day(0, hour: 13), exceptions: changes, occurrences: lessons)
    }

    @Test func cancelledIsDistinctFromAnUnscheduledWeekAndAnotherClassWithTheSameTitle() {
        let change = CourseException(courseID: "course:班1", day: day(6, hour: 22), cancelled: true)
        let regular = lesson("course:班2", original: 6, actual: 6)
        let first = schedule(1, [change], [regular])
        #expect(first.statuses(for: "course:班1") == [.cancelled(change)])
        #expect(first.statuses(for: "course:班2") == [.regular(regular)])
        #expect(schedule(2, [change], [regular]).statuses(for: "course:班1").isEmpty)
    }

    @Test func sameWeekRoomOnlyAndTimeChangesUseTheEffectiveLessonExactlyOnce() {
        var moved = lesson("a", original: 0, actual: 0)
        moved.wasRescheduled = true
        moved.originalRoom = "西校区 C406"
        let room = CourseException(courseID: "a", day: day(0), room: moved.room)
        let earlier = CourseException(courseID: "a", day: day(0), cancelled: true)
        let makeup = lesson("b", original: 1, actual: 6, hour: 19)
        let time = CourseException(courseID: "b", day: day(1), start: makeup.start, end: makeup.end)
        let first = schedule(1, [earlier, room, time], [moved, makeup])
        #expect(first.statuses(for: "a") == [.rescheduled(moved)])
        #expect(first.statuses(for: "b") == [.rescheduled(makeup)])
    }

    @Test func aMovedLessonAppearsOnBothSidesOfAMidnightWeekBoundary() {
        let moved = lesson("teach:01", original: 6, actual: 7, hour: 0)
        let change = CourseException(courseID: moved.courseID, day: day(6, hour: 10), start: moved.start, end: moved.end)
        let cancelled = CourseException(courseID: moved.courseID, day: day(13), cancelled: true)
        let changes = [change, cancelled]
        #expect(schedule(1, changes, [moved]).statuses(for: moved.courseID) == [.rescheduled(moved)])
        #expect(schedule(2, changes, [moved]).statuses(for: moved.courseID) == [.cancelled(cancelled), .incoming(moved)])
        #expect(schedule(3, changes, [moved]).statuses(for: moved.courseID).isEmpty)
    }

    @Test func tappingEitherCancellationTargetsItsOriginalOccurrenceEvenAfterAMove() throws {
        let id = "teacher:班1:课程"
        let first = CourseException(courseID: id, day: day(0, hour: 10), cancelled: true,
                                    start: day(8, hour: 14), end: day(8, hour: 15), room: "C406")
        let second = CourseException(courseID: id, day: day(7), cancelled: true)
        let records = [second, first]
        for (week, expected) in [(1, first), (2, second)] {
            let selected = try #require(schedule(week, records, []).statuses(for: id).first)
            guard case .cancelled(let change) = selected else {
                Issue.record("停课没有出现在原上课周")
                return
            }
            let row = try #require(change.cancelledDisplayOccurrence(title: "设计基础", startTime: "09:00",
                                                                     endTime: "10:00", room: "B205"))
            #expect(row.courseID == id)
            #expect(row.id == "\(id):\(Int(day((week - 1) * 7).timeIntervalSince1970))")
            #expect(row.room == (week == 1 ? "C406" : "B205"))
            #expect(row.start == (week == 1 ? day(8, hour: 14) : day(7, hour: 9)))
            #expect(!row.remindersEnabled)

            let detail = try #require(CourseAdjustment(courseID: row.courseID, occurrenceID: row.id,
                startTime: "09:00", endTime: "10:00", room: "B205", occurrences: [], exceptions: records))
            #expect(detail.cancelled)
            #expect(detail.exception?.id == expected.id)
            #expect(detail.scheduled.start == row.start)
            let restore = try #require(detail.change(cancelling: false, draft: detail.scheduled))
            #expect(restore.record.id == expected.id)
            #expect(restore.record.occurrenceID == row.id)
        }
    }

    @Test func regularAndMultipleIncomingLessonsRemainDistinctAndInOrder() {
        let regular = lesson("a", original: 7, actual: 7)
        let early = lesson("a", original: 14, actual: 8)
        let late = lesson("a", original: 0, actual: 13)
        let changes = [
            CourseException(courseID: "a", day: day(0), start: late.start, end: late.end),
            CourseException(courseID: "a", day: day(14), start: early.start, end: early.end)
        ]
        let lessons = [late, regular, early]
        let second = schedule(2, changes, lessons)
        #expect(second.statuses(for: "a") == [.regular(regular), .incoming(early), .incoming(late)])
        #expect(schedule(0, changes, lessons).statuses(for: "a").isEmpty)
        #expect(schedule(54, changes, lessons).statuses(for: "a").isEmpty)
    }
}
