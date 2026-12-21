import Foundation
import Testing
@testable import ScheduleCore

struct ScheduleConflictsTests {
    private let monday = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!

    private func when(_ time: String, day: Int = 0) -> Date {
        let date = ScheduleRules.calendar.date(byAdding: .day, value: day, to: monday)!
        return ScheduleRules.date(day: date, time: time)!
    }

    private func lesson(_ id: String, _ start: String, _ end: String, day: Int = 0) -> CourseOccurrence {
        CourseOccurrence(id: id, courseID: id, title: "课程 \(id)", room: "A302",
                         start: when(start, day: day), end: when(end, day: day))
    }

    private func exam(_ id: String, _ start: String, _ end: String, day: Int = 0) -> Exam {
        Exam(id: id, courseTitle: "考试 \(id)", date: when("00:00", day: day), startTime: start, endTime: end)
    }

    @Test func longExamOverlapsEveryOccupiedPeriodButNotAdjacentLessons() {
        let courses = [lesson("past", "07:30", "08:00"), lesson("2", "09:00", "09:45"),
                       lesson("1", "08:00", "08:50"), lesson("next", "10:00", "10:45"),
                       lesson("tomorrow", "09:00", "09:45", day: 1)]
        let exams = [exam("self", "08:00", "10:00"), exam("another", "09:30", "11:00")]
        let result = ScheduleConflicts.overlaps(start: when("08:00"), end: when("10:00"),
            courses: courses, exams: exams, excludingExamID: "self")
        #expect(result.map(\.id) == ["1", "2", "another"])
        #expect(result.map(\.kind) == [.course, .course, .exam])
        #expect(result.first?.summary.contains("9月7日 08:00–08:50") == true)
    }

    @Test func sameIDAcrossDifferentKindsDoesNotHideAConflict() {
        let courses = [lesson("same", "09:00", "10:00")]
        let exams = [exam("same", "09:00", "10:00")]
        let excludingExam = ScheduleConflicts.overlaps(start: when("09:00"), end: when("10:00"),
            courses: courses, exams: exams, excludingExamID: "same")
        let excludingLesson = ScheduleConflicts.overlaps(start: when("09:00"), end: when("10:00"),
            courses: courses, exams: exams, excludingOccurrenceID: "same")
        #expect(excludingExam.map(\.kind) == [.course])
        #expect(excludingLesson.map(\.kind) == [.exam])
    }

    @Test func invalidRangesCannotProduceConflicts() {
        let courses = [lesson("empty", "09:00", "09:00"), lesson("negative", "09:30", "08:30")]
        let exams = [exam("backwards", "10:00", "09:00"), exam("badTime", "9:00", "10:00")]
        #expect(ScheduleConflicts.overlaps(start: when("08:00"), end: when("11:00"), courses: courses, exams: exams).isEmpty)
        #expect(ScheduleConflicts.overlaps(start: when("09:00"), end: when("09:00"),
            courses: [lesson("valid", "08:00", "10:00")], exams: []).isEmpty)
        #expect(ScheduleConflicts.newOverlaps(before: [], after: courses, exams: exams).isEmpty)
    }

    @Test func movedAndCancelledLessonsFreeTheirOldSlotAndRestoringCanConflict() {
        let original = lesson("original", "08:00", "09:35")
        var moved = lesson("original", "13:30", "15:00", day: 2)
        moved.wasRescheduled = true
        let exams = [exam("mon", "09:00", "11:00"), exam("wed", "14:00", "16:00", day: 2)]
        #expect(ScheduleConflicts.overlaps(start: when("09:00"), end: when("11:00"), courses: [moved], exams: []).isEmpty)
        #expect(ScheduleConflicts.newOverlaps(before: [original], after: [moved], exams: exams).map(\.id) == ["wed"])
        #expect(ScheduleConflicts.newOverlaps(before: [moved], after: [], exams: exams).isEmpty)
        #expect(ScheduleConflicts.newOverlaps(before: [], after: [original], exams: exams).map(\.id) == ["mon"])
    }

    @Test func onlyNewMinutesOfOverlapRequireConfirmation() {
        let courses = [lesson("course", "08:00", "09:35")]
        let start = when("09:00")
        let end = when("10:00")
        let hits = ScheduleConflicts.overlaps(start: start, end: end, courses: courses, exams: [])
        #expect(ScheduleConflicts.newOverlaps(hits, start: start, end: end,
            previousStart: when("08:45"), previousEnd: when("09:35")).isEmpty)
        #expect(ScheduleConflicts.newOverlaps(hits, start: start, end: end,
            previousStart: when("09:10"), previousEnd: when("10:00")) == hits)
        #expect(ScheduleConflicts.newOverlaps(hits, start: start, end: end, previousStart: nil, previousEnd: nil) == hits)
        #expect(ScheduleConflicts.newOverlaps(hits, start: when("09:35"), end: end, previousStart: nil, previousEnd: nil).isEmpty)
    }

    @Test func editingTitleOrReducingOverlapsDoesNotWarnAgain() {
        let existing = lesson("a", "08:00", "09:35")
        let other = lesson("b", "09:00", "10:00")
        let exams = [exam("e", "09:00", "10:00")]
        var changed = existing
        changed.title = "只改名称"
        let before = [existing, other]
        #expect(ScheduleConflicts.newOverlaps(before: before, after: [changed, other], exams: exams).isEmpty)
        changed.end = when("09:30")
        #expect(ScheduleConflicts.newOverlaps(before: before, after: [changed, other], exams: exams).isEmpty)
        changed.end = when("09:40")
        let expanded = ScheduleConflicts.newOverlaps(before: before, after: [changed, other], exams: exams)
        #expect(expanded.map(\.id) == ["e", "b"])
    }

    @Test func laterCourseCanBeTheSourceOfTheConflict() {
        let existing = lesson("first", "08:00", "09:35")
        let later = lesson("second", "09:35", "10:00")
        let moved = lesson("second", "09:00", "10:00")
        let hits = ScheduleConflicts.newOverlaps(before: [existing, later], after: [existing, moved], exams: [])
        #expect(hits.map(\.id) == ["first"])
    }

    @Test func batchedChangeDeduplicatesTargetsAndIgnoresExistingExamPairs() {
        let examA = exam("e1", "08:00", "10:00")
        let examB = exam("e2", "08:15", "09:00")
        let a = lesson("b", "08:00", "09:00")
        let b = lesson("a", "08:00", "09:35")
        let forward = ScheduleConflicts.newOverlaps(before: [], after: [a, b], exams: [examA, examB])
        let reverse = ScheduleConflicts.newOverlaps(before: [], after: [b, a], exams: [examB, examA])
        #expect(forward == reverse)
        #expect(forward.map(\.id) == ["e1", "b", "e2"])
        #expect(ScheduleConflicts.newOverlaps(before: [], after: [], exams: [examA, examB]).isEmpty)
    }
}
