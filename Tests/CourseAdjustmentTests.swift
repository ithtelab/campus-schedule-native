import Foundation
import Testing
@testable import ScheduleCore

struct CourseAdjustmentTests {
    private let courseID = "science:2026:math"
    private let wednesday = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 9))!
    private var key: String { "\(courseID):\(Int(wednesday.timeIntervalSince1970))" }

    private func at(_ time: String, days: Int = 0) -> Date {
        let day = ScheduleRules.calendar.date(byAdding: .day, value: days, to: wednesday)!
        return ScheduleRules.date(day: day, time: time)!
    }

    private var friday: CourseAdjustment.Slot {
        .init(start: at("14:00", days: 2), end: at("15:35", days: 2), room: "理科楼 C406")
    }

    private func instance(_ slot: CourseAdjustment.Slot) -> CourseOccurrence {
        CourseOccurrence(id: key, courseID: courseID, title: "高数", room: slot.room,
                         start: slot.start, end: slot.end)
    }

    private func lesson(_ occurrences: [CourseOccurrence], _ exceptions: [CourseException]) -> CourseAdjustment? {
        CourseAdjustment(courseID: courseID, occurrenceID: key,
                         startTime: "08:00", endTime: "09:35", room: "B205",
                         occurrences: occurrences, exceptions: exceptions)
    }

    @Test func cancellingMovedClassUsesSavedFridayAndKeepsWednesdayIdentity() throws {
        let moved = CourseException(courseID: courseID, day: wednesday, start: friday.start,
                                    end: friday.end, room: friday.room)
        let current = try #require(lesson([instance(friday)], [moved]))
        let draft = CourseAdjustment.Slot(start: at("16:00", days: 3), end: at("17:35", days: 3), room: "草稿")
        let cancel = try #require(current.change(cancelling: true, draft: draft))
        #expect(cancel.action == .cancel)
        #expect(cancel.record.cancelled)
        #expect(cancel.slot == friday)
        #expect(cancel.slot.summary.contains("14:00–15:35"))
        #expect(cancel.slot.summary.contains("C406"))
        #expect(cancel.record.id == moved.id)
        #expect(cancel.record.occurrenceID == key)
        #expect(cancel.record.day == wednesday)

        let data = try JSONEncoder().encode(cancel.record)
        let persisted = try JSONDecoder().decode(CourseException.self, from: data)
        let cancelled = try #require(lesson([], [persisted]))
        #expect(cancelled.scheduled == friday)
        #expect(cancelled.original.start == at("08:00"))
        #expect(cancelled.change(cancelling: true, draft: draft) == nil)

        let resume = try #require(cancelled.change(cancelling: false, draft: cancelled.scheduled))
        #expect(resume.action == .resume)
        #expect(!resume.deleting)
        #expect(resume.record == moved)

        let original = try #require(cancelled.change(cancelling: false, draft: cancelled.original))
        #expect(original.action == .restore)
        #expect(original.deleting)
        #expect(original.record == persisted)
        #expect(original.slot.room == "B205")
        #expect(original.slot.start == at("08:00"))

        let another = try #require(cancelled.change(cancelling: false, draft: draft))
        #expect(another.action == .replaceCancellation)
        #expect(another.record.occurrenceID == key)
        #expect(!another.record.cancelled && another.record.start == draft.start)
    }

    @Test func legacyCancellationsAndRoomOnlyMovesUseTheRightClassroom() throws {
        let before = CourseException(courseID: courseID, day: wednesday, cancelled: true)
        let old = try #require(lesson([], [before]))
        #expect(old.scheduled == old.original)
        let restore = try #require(old.change(cancelling: false, draft: old.original))
        #expect(restore.deleting && restore.record == before)
        let room = CourseAdjustment.Slot(start: at("08:00"), end: at("09:35"), room: "信息楼 302")
        let roomOnly = CourseException(courseID: courseID, day: wednesday, room: room.room)
        let current = try #require(lesson([instance(room)], [roomOnly]))
        let change = try #require(current.change(cancelling: true, draft: current.original))
        let stopped = try #require(lesson([], [change.record]))
        #expect(stopped.scheduled == room)
        #expect(stopped.original.room == "B205")
        #expect(stopped.change(cancelling: false, draft: room)?.action == .resume)
    }

    @Test func laterSeriesEditCannotRewriteTheCancelledLesson() throws {
        let original = CourseAdjustment.Slot(start: at("08:00"), end: at("09:35"), room: "B205")
        let selected = try #require(lesson([instance(original)], []))
        let stop = try #require(selected.change(cancelling: true, draft: original))
        let changed = try #require(CourseAdjustment(courseID: courseID, occurrenceID: key,
                                                   startTime: "10:00", endTime: "11:35", room: "C406",
                                                   occurrences: [], exceptions: [stop.record]))
        #expect(changed.scheduled == original)
        #expect(changed.original.room == "C406")
        #expect(changed.original.start == at("10:00"))
        #expect(changed.change(cancelling: false, draft: original)?.action == .resume)
        #expect(changed.change(cancelling: false, draft: changed.original)?.action == .restore)
    }

    @Test func staleOrAmbiguousSelectionNeverFallsThroughToAnotherWeek() throws {
        var other = instance(friday)
        other.id = "\(courseID):\(Int(at("00:00", days: 7).timeIntervalSince1970))"
        #expect(lesson([other], []) == nil)
        #expect(lesson([instance(friday)], []) == nil)
        let original = CourseAdjustment.Slot(start: at("08:00"), end: at("09:35"), room: "B205")
        #expect(lesson([instance(original), instance(original)], []) == nil)
        let duplicate = CourseException(courseID: courseID, day: wednesday, cancelled: true)
        #expect(lesson([], [duplicate, duplicate]) == nil)
        #expect(lesson([instance(original)], [duplicate]) == nil)
        let valid = try #require(lesson([other, instance(original)], []))
        #expect(valid.scheduled == original)
        #expect(valid.change(cancelling: false, draft: original) == nil)
    }

    @Test func oldRecordsKeepTheLastEditForEachOriginalSchoolDayInOrder() throws {
        let move = CourseException(id: UUID(uuidString: "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF")!,
                                   courseID: courseID, day: at("00:10"), start: friday.start,
                                   end: friday.end, room: friday.room)
        let stop = CourseException(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!,
                                   courseID: courseID, day: at("23:45"), cancelled: true,
                                   start: friday.start, end: friday.end, room: friday.room)
        let otherCourse = CourseException(courseID: "science:2026:other", day: wednesday, room: "A101")
        let nextDay = CourseException(courseID: courseID, day: at("00:00", days: 1), cancelled: true)
        let records = [move, otherCourse, stop, nextDay]
        let effective = CourseAdjustment.effectiveExceptions(records)
        #expect(effective == [otherCourse, stop, nextDay])
        #expect(CourseAdjustment.effectiveExceptions(effective) == effective)
        #expect(CourseAdjustment.effectiveExceptions(Array(records.reversed())) == [nextDay, otherCourse, move])

        let stopped = try #require(lesson([], records))
        #expect(stopped.exception == stop)
        #expect(stopped.scheduled == friday)
        let restore = try #require(stopped.change(cancelling: false, draft: stopped.original))
        #expect(restore.deleting && restore.record == stop)
        #expect(lesson([instance(friday)], records) == nil)

        let moved = try #require(lesson([instance(friday)], Array(records.reversed())))
        #expect(moved.exception == move)
        #expect(!moved.cancelled)
        let cancel = try #require(moved.change(cancelling: true, draft: moved.original))
        #expect(cancel.record.id == move.id)
        #expect(cancel.record.occurrenceID == key)
    }

    @Test func restoringCancelledSlotReportsEveryCourseAndExamWithTheirOwnLocations() throws {
        let stop = CourseException(courseID: courseID, day: wednesday, cancelled: true,
                                   start: friday.start, end: friday.end, room: friday.room)
        let cancelled = try #require(lesson([], [stop]))
        let course = CourseOccurrence(id: "shared-id", courseID: courseID, title: "高数（另一周）", room: "A102",
                                      start: at("08:15"), end: at("09:00"))
        let exam = Exam(id: "shared-id", courseTitle: "英语听力", date: wednesday,
                        startTime: "08:30", endTime: "09:15", room: "语音室 3")
        let blocker = CourseOccurrence(id: "other", courseID: "other", title: "物理", room: "待定",
                                       start: at("09:20"), end: at("10:00"))
        let fridayExam = Exam(courseTitle: "力学", date: friday.start,
                              startTime: "14:50", endTime: "16:00", room: "D301")
        let exams = [fridayExam, exam]
        let courses = [blocker, course]
        let hits = cancelled.conflicts(for: cancelled.original, courses: courses, exams: exams)
        try #require(hits.count == 3)
        #expect(hits.map(\.item.kind) == [.course, .exam, .course])
        #expect(hits.map(\.room) == ["A102", "语音室 3", "待定"])
        #expect(hits[0].summary.contains("高数（另一周）"))
        #expect(hits[1].summary.contains("考试「英语听力」"))
        #expect(hits[1].summary.contains("08:30–09:15 · 语音室 3"))
        #expect(hits[2].summary.contains("地点待确认"))
        let undoHits = cancelled.conflicts(for: friday, courses: courses, exams: exams)
        #expect(undoHits.map(\.room) == ["D301"])
        let alternate = CourseAdjustment.Slot(start: at("10:00"), end: at("11:35"), room: "A102")
        #expect(cancelled.conflicts(for: alternate, courses: courses, exams: exams).isEmpty)
    }

    @Test func preexistingOverlapAllowsRoomChangesButNotExtraMinutes() throws {
        let current = instance(.init(start: at("08:00"), end: at("09:35"), room: "B205"))
        let blocker = CourseOccurrence(id: "other", courseID: "other", title: "物理", room: "A102",
                                       start: at("09:20"), end: at("10:00"))
        let schedule = [current, blocker]
        let selected = try #require(lesson(schedule, []))
        let roomOnly = CourseAdjustment.Slot(start: current.start, end: current.end, room: "C406")
        #expect(selected.conflicts(for: roomOnly, courses: schedule, exams: []).isEmpty)
        let longer = CourseAdjustment.Slot(start: current.start, end: at("09:40"), room: "C406")
        #expect(selected.conflicts(for: longer, courses: schedule, exams: []).map(\.item.id) == ["other"])
    }
}
