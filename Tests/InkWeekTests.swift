import Foundation
import Testing
@testable import ScheduleCore

struct InkWeekTests {
    // 2026-12-28 是周一。第一教学周跨年，开学记录故意带有非零时分。
    private let calendar = ScheduleRules.calendar
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour, minute: minute))!
        return calendar.date(byAdding: .day, value: day, to: monday)!
    }

    private func lesson(_ id: String, _ day: Int, _ hour: Int, minutes: Int = 60) -> CourseOccurrence {
        let start = date(day, hour)
        return CourseOccurrence(id: id, courseID: id, title: id, room: "B205", start: start,
                                end: start.addingTimeInterval(Double(minutes) * 60))
    }

    private func summary(_ lessons: [CourseOccurrence], at now: Date, week: Int = 1) -> InkWeek {
        InkWeek(occurrences: lessons, week: week, semesterStart: date(0, 14, 30), now: now)
    }

    @Test func roomChangeAndSmallerImportedOverlapRemainEditable() {
        let a = lesson("a", 0, 8, minutes: 95)
        let b = lesson("b", 0, 9, minutes: 60)
        let schedule = [a, b]
        #expect(ScheduleRules.newConflict(in: schedule, replacing: a.id, start: a.start, end: a.end) == nil)
        #expect(ScheduleRules.newConflict(in: schedule, replacing: a.id, start: date(0, 7), end: date(0, 9, 10)) == nil)
        let wider = ScheduleRules.newConflict(in: schedule, replacing: a.id, start: a.start, end: date(0, 9, 36))
        #expect(wider?.id == b.id)
        // A shorter collision in a different part of the day is still a new collision.
        let shifted = ScheduleRules.newConflict(in: schedule, replacing: a.id, start: date(0, 9, 31), end: date(0, 9, 39))
        #expect(shifted?.id == b.id)
    }

    @Test func newAndRestoredLessonsCannotInheritAnotherSlotsConflict() {
        let a = lesson("a", 0, 8)
        var other = lesson("b", 0, 9)
        other.courseID = a.courseID
        let schedule = [a, other]
        #expect(ScheduleRules.newConflict(in: schedule, replacing: nil, start: a.start, end: a.end)?.id == a.id)
        #expect(ScheduleRules.newConflict(in: schedule, replacing: "cancelled", start: other.start, end: other.end)?.id == other.id)
        #expect(ScheduleRules.newConflict(in: schedule, replacing: a.id, start: other.start, end: other.end)?.id == other.id)
        #expect(ScheduleRules.newConflict(in: schedule, replacing: a.id, start: a.start, end: other.start) == nil)
        #expect(ScheduleRules.newConflict(in: schedule, replacing: nil, start: other.end, end: date(0, 11)) == nil)
    }

    @Test func midnightBelongsToExactlyOneWeek() {
        let lessons = [lesson("next", 7, 0), lesson("before", -1, 23),
                       lesson("sun", 6, 23), lesson("mon", 0, 0)]
        let monday = summary(lessons, at: date(0))
        #expect(monday.isThisWeek)
        #expect(monday.items.map(\.id) == ["mon", "sun"])
        #expect(monday.focus?.id == "mon")
        #expect(monday.count(on: 0) == 1)
        #expect(monday.count(on: 6) == 1)
        let sunday = summary(lessons, at: date(7).addingTimeInterval(-0.5))
        #expect(sunday.focus?.id == "sun")
        #expect(sunday.completed == 1)
        let next = summary(lessons, at: date(7), week: 2)
        #expect(next.items.map(\.id) == ["next"])
        #expect(next.focus?.id == "next")
        #expect(!next.hasWeekend)
    }

    @Test func focusCrossesDaysAndIncludesWeekendWithoutSpillingIntoNextWeek() {
        let lessons = [lesson("next", 7, 8), lesson("sat", 5, 14), lesson("wed", 2, 9)]
        #expect(summary(lessons, at: date(1, 20)).focus?.id == "wed")
        let after = summary(lessons, at: date(2, 10))
        #expect(after.focus?.id == "sat")
        #expect(after.activeIDs.isEmpty)
        #expect(after.hasWeekend)
        #expect(after.count(on: 5) == 1)
        let done = summary(lessons, at: date(5, 15))
        #expect(done.focus == nil)
        #expect(done.completed == 2)
        #expect(done.activeIDs.isEmpty)
    }

    @Test func overlappingCoursesAllRemainActiveWithDeterministicFocus() {
        let lessons = [lesson("b", 0, 9), lesson("c", 0, 10), lesson("a", 0, 9, minutes: 120)]
        let during = summary(lessons, at: date(0, 9))
        #expect(during.items.map(\.id) == ["a", "b", "c"])
        #expect(during.focus?.id == "a")
        #expect(during.activeIDs == Set(["a", "b"]))
        #expect(during.count(on: 0) == 3)
        #expect(during.completed == 0)
        let handoff = summary(lessons, at: date(0, 10))
        #expect(handoff.focus?.id == "a")
        #expect(handoff.activeIDs == Set(["a", "c"]))
        #expect(handoff.completed == 1)
    }

    @Test func overlappingSemesterDoesNotAdvertiseAnotherLiveCourse() {
        let summary = InkWeek(occurrences: [lesson("old", 0, 9)], week: 1,
                              semesterStart: date(0), now: date(0, 9, 10), isCurrentTerm: false)
        #expect(summary.items.count == 1)
        #expect(summary.count(on: 0) == 1)
        #expect(summary.focus == nil)
        #expect(summary.activeIDs.isEmpty)
        #expect(!summary.isThisWeek)
    }

    @Test func nestedOverlapsDoNotMarkAdjacentOrUnrelatedLessons() {
        let schedule = summary([lesson("short", 0, 9), lesson("before", 0, 8),
                                lesson("long", 0, 9, minutes: 180), lesson("late", 0, 11),
                                lesson("after", 0, 12), lesson("tomorrow", 1, 9)], at: date(0, 9))
        #expect(schedule.conflictIDs == Set(["short", "long", "late"]))
        #expect(schedule.completedIDs == Set(["before"]))
    }

    @Test func mondayFollowsTheActualWeekAndPreservesManualBrowsing() {
        func afterMidnight(_ week: Int, total: Int = 20) -> Int {
            InkWeek.followingWeek(selected: week, previousDay: date(6), newDay: date(7),
                                  semesterStart: date(0), totalWeeks: total)
        }
        #expect(afterMidnight(1) == 2)
        #expect(afterMidnight(3) == 3)
        #expect(afterMidnight(1, total: 1) == 1)
    }

    @Test func pagedSemesterMatchesFullScanForEveryWeek() {
        let terms = (0..<53).flatMap { week in
            [lesson("first\(week)", week * 7, 0), lesson("last\(week)", week * 7 + 6, 23)]
        }
        for number in 1...53 {
            let page = InkWeek(sortedSemester: terms, week: number, semesterStart: date(0, 12),
                               now: date(35), isCurrentTerm: true)
            let scan = summary(terms, at: date(35), week: number)
            #expect(page.items == scan.items)
            #expect(page.focus == scan.focus)
            #expect(page.completedIDs == scan.completedIDs)
        }
    }

    @Test func viewingAnotherWeekNeverClaimsACurrentClass() {
        let lessons = [lesson("first", 0, 8), lesson("second", 7, 8)]
        let past = summary(lessons, at: date(7, 8))
        #expect(!past.isThisWeek)
        #expect(past.completed == 1)
        #expect(past.focus == nil)
        #expect(past.activeIDs.isEmpty)
        let future = summary(lessons, at: date(0, 8), week: 2)
        #expect(future.items.map(\.id) == ["second"])
        #expect(!future.isThisWeek)
        #expect(future.completed == 0)
        #expect(future.focus == nil)
        let beforeTerm = summary(lessons, at: date(0).addingTimeInterval(-1))
        #expect(!beforeTerm.isThisWeek)
        #expect(beforeTerm.focus == nil)
    }

    @Test func invalidLessonsAndOutOfRangeIndexesAreSafe() {
        let empty = summary([lesson("zero", 6, 9, minutes: 0), lesson("reversed", 5, 9, minutes: -1)],
                            at: date(5, 8))
        #expect(empty.isThisWeek)
        #expect(empty.items.isEmpty)
        #expect(empty.focus == nil)
        #expect(!empty.hasWeekend)
        #expect(empty.count(on: -1) == 0)
        #expect(empty.count(on: 7) == 0)
        for invalid in [0, -1, Int.max] {
            let preview = summary([lesson("mon", 0, 8)], at: date(0, 8), week: invalid)
            #expect(!preview.isThisWeek)
            #expect(preview.items.isEmpty)
            #expect(preview.count(on: 0) == 0)
        }
    }
}
