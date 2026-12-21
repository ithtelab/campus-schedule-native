import Foundation
import Testing
@testable import ScheduleCore

struct AcademicChangeImpactTests {
    private let start = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!

    private func week(_ number: Int) -> Date {
        ScheduleRules.calendar.date(byAdding: .day, value: (number - 1) * 7, to: start)!
    }

    private func course(_ id: String, _ weeks: Set<Int>, end: Int = 2) -> SearchableCourse {
        SearchableCourse(id: id, title: "高等数学", teacher: "", room: "A302", weekday: 0,
                         startPeriod: end - 1, endPeriod: end, weeks: weeks)
    }

    private func changes(_ courses: [SearchableCourse], exceptions: [CourseException] = [],
                         tasks: [CourseTask] = [], periods: Int = 10, weeks: Int = 16) -> [AcademicChangeImpact] {
        AcademicChangeImpact.evaluate(courses: courses, semesterStart: start, totalWeeks: 20,
            exceptions: exceptions, tasks: tasks, periodCount: periods, weeks: weeks)
    }

    @Test func partialTrimNamesExactWeeksAndOnlyRemovedAdjustments() throws {
        let item = course("main", [1, 16, 17, 18, 20])
        let exceptions = [
            CourseException(courseID: item.id, day: week(16), cancelled: true),
            CourseException(courseID: item.id, day: week(17), cancelled: true),
            CourseException(courseID: item.id, day: week(20), start: week(18), end: week(18).addingTimeInterval(3600))
        ]
        let result = changes([item], exceptions: exceptions, tasks: [CourseTask(courseID: item.id)])
        let change = try #require(result.first)
        #expect(!change.removesCourse)
        #expect(change.removedWeeks == [17, 18, 20])
        #expect(change.detail.contains("17-18,20 周"))
        #expect(change.adjustmentCount == 2)
        #expect(!change.crossesBoundary)
        #expect(change.taskCount == 0)
    }

    @Test func entireRemovalIncludesLinkedRecordsEvenWhenNamesMatch() throws {
        let afternoon = course("a", [16, 18], end: 10)
        let morning = course("b", [1, 16])
        let change = CourseException(courseID: afternoon.id, day: week(16), start: week(18), end: week(18).addingTimeInterval(3600))
        let tasks = [CourseTask(courseID: "a"), CourseTask(courseID: "b"), CourseTask(courseID: "a", isCompleted: true)]
        let result = changes([afternoon, morning], exceptions: [change], tasks: tasks, periods: 9)
        #expect(result.count == 1)
        let removed = try #require(result.first)
        #expect(removed.id == "a")
        #expect(removed.removesCourse)
        #expect(removed.removedWeeks == [16, 18])
        #expect(removed.taskCount == 2)
        #expect(removed.adjustmentCount == 1)
        #expect(!removed.crossesBoundary)
    }

    @Test func courseWithNoWeeksLeftWouldBeRemoved() {
        let affected = changes([course("later", [17, 19]), course("retained", [16])])
        #expect(affected.map(\.id) == ["later"])
        #expect(affected.first?.removesCourse == true)
    }

    @Test func movingIntoOrOutOfTruncatedWeeksBlocksPartialRemoval() throws {
        let a = course("a", [1, 16])
        let b = course("b", [1, 18])
        let exceptions = [
            CourseException(courseID: "a", day: week(16), start: week(17), end: week(17).addingTimeInterval(3600)),
            CourseException(courseID: "b", day: week(18), start: week(15), end: week(15).addingTimeInterval(3600))
        ]
        let result = changes([a, b], exceptions: exceptions)
        #expect(result.filter(\.crossesBoundary).map(\.id) == ["a", "b"])
        let first = try #require(result.first)
        #expect(first.removedWeeks.isEmpty)
        #expect(first.detail.contains("恢复"))
        #expect(changes([a, b], exceptions: exceptions, weeks: 18).isEmpty)
    }

    @Test func lastSundayStaysInTermAndNextMondayIsOutside() {
        let original = course("a", [1, 16])
        let sunday = week(17).addingTimeInterval(-3600)
        var adjustment = CourseException(courseID: "a", day: week(16), start: sunday, end: sunday.addingTimeInterval(1800))
        #expect(changes([original], exceptions: [adjustment]).isEmpty)
        adjustment.start = week(17)
        adjustment.end = week(17).addingTimeInterval(1800)
        #expect(changes([original], exceptions: [adjustment]).first?.crossesBoundary == true)
    }

    @Test func growingAReasonableTermNeverDropsCoursesOrTasks() {
        let courses = [course("a", [1, 19]), course("b", Set(1...20), end: 10)]
        #expect(changes(courses, tasks: [CourseTask(courseID: "b")], periods: 11, weeks: 21).isEmpty)
        #expect(changes([]).isEmpty)
    }
}
