import Foundation
import Testing
@testable import ScheduleCore

struct TeachingImportAdjustedTests {
    private let start = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
    private let design = "设计,甲/乙,周二,3,4,8,B205,东区,T01"
    private let physics = "物理,丙,周三,5,6,8,C301,东区,T02"
    private let periods: [(id: Int, start: String, end: String)] = [
        (3, "10:00", "10:45"), (4, "10:50", "11:35"), (5, "14:00", "14:45"), (6, "14:50", "15:35")
    ]

    private func rows(_ text: String) throws -> [TeachingImportRow] {
        try TeachingImport.parse(text, totalWeeks: 16, periodCount: 10)
    }

    private func moved(_ id: String = "a", week: Int = 8, weekday: Int = 2, room: String = "B205") -> CourseOccurrence {
        let day = ScheduleRules.calendar.date(byAdding: .day, value: (week - 1) * 7 + weekday, to: start)!
        var item = CourseOccurrence(id: "\(id):original-\(week)", courseID: id,
                                    title: id == "a" ? "设计" : "物理", room: room,
                                    start: ScheduleRules.date(day: day, time: weekday == 2 ? "14:00" : "10:00")!,
                                    end: ScheduleRules.date(day: day, time: weekday == 2 ? "15:35" : "11:35")!)
        item.wasRescheduled = true
        item.isTeaching = true
        item.termID = "teacher"
        return item
    }

    private func adjusted(_ occurrences: [CourseOccurrence]) -> TeachingImport.AdjustedLessons {
        TeachingImport.AdjustedLessons(
            termID: "teacher", start: start, periods: periods,
            assignments: ["a": TeachingAssignment(groups: ["甲", "乙"], campus: "东区", taskCode: "T01"),
                          "b": TeachingAssignment(groups: ["丙"], campus: "东区", taskCode: "T02")],
            occurrences: occurrences)
    }

    @Test func bothOriginalAndSwappedTemplatesRemainIdempotent() throws {
        let existing = try rows(design + "\n" + physics)
        for rooms in [false, true] {
            let roomA = rooms ? "C301" : "B205", roomB = rooms ? "B205" : "C301"
            let actual = adjusted([moved(room: roomA), moved("b", weekday: 1, room: roomB)])
            let fresh = try rows("设计,乙/甲,周三,5,6,8,\(roomA),东区,T01\n物理,丙,周二,3,4,8,\(roomB),东区,T02")
            let updated = try TeachingImport.changes(for: fresh, existing: existing, adjusted: actual)
            #expect(updated.isEmpty && updated.skipped == 2)
            #expect(updated.matchedAdjustments == fresh)
            let unchanged = try TeachingImport.changes(for: existing, existing: existing, adjusted: actual)
            #expect(unchanged.isEmpty && unchanged.skipped == 2)
            #expect(unchanged.matchedAdjustments.isEmpty)
        }
    }

    @Test func onlyMissingWeeksAreAddedAndReimportedRowsAreSkipped() throws {
        let existing = try rows("设计,甲/乙,周二,3,4,8、10,B205,东区,T01")
        let fresh = try rows("\n设计,乙/甲,周三,5,6,8-11,B205,东区,T01")
        let actual = adjusted([moved(week: 8), moved(week: 10)])
        let plan = try TeachingImport.changes(for: fresh, existing: existing, adjusted: actual)
        #expect(plan.skipped == 0 && plan.extensions.isEmpty && plan.additions.count == 1)
        #expect(plan.matchedAdjustments.first?.course.weeks == [8, 10])
        #expect(plan.additions.first?.course.weeks == [9, 11])
        #expect(plan.matchedAdjustments.first?.line == 2 && plan.additions.first?.line == 2)
        let again = try TeachingImport.changes(for: fresh, existing: existing + plan.additions, adjusted: actual)
        #expect(again.isEmpty && again.skipped == 1)
    }

    @Test func matchingActualWeekCannotExtendTheOriginalMovedCourse() throws {
        let existing = try rows(design + "\n设计,甲/乙,周三,5,6,9,B205,东区,T01")
        let fresh = try rows("设计,甲/乙,周三,5,6,8-10,B205,东区,T01")
        let plan = try TeachingImport.changes(for: fresh, existing: existing, adjusted: adjusted([moved()]))
        #expect(plan.additions.isEmpty && plan.extensions.count == 1)
        #expect(plan.extensions.first?.index == 1)
        #expect(plan.extensions.first?.addedWeeks == [10])
        #expect(plan.extensions.first?.row.course.weeks == [9, 10])
    }

    @Test func roomOnlyAdjustmentUsesTheActualCampusWithoutChangingTheBaseCourse() throws {
        let existing = try rows(design)
        let actual = adjusted([moved(weekday: 1, room: "西校区 · B205")])
        for campus in ["西", "西校区"] {
            let fresh = try rows("设计,甲/乙,周二,3,4,8,B205,\(campus),T01")
            let plan = try TeachingImport.changes(for: fresh, existing: existing, adjusted: actual)
            #expect(plan.isEmpty && plan.matchedAdjustments == fresh)
        }
        let ambiguous = try rows("设计,甲/乙,周二,3,4,8,B205,南校区,T01")
        #expect(throws: TeachingImport.Issue.self) {
            try TeachingImport.changes(for: ambiguous, existing: existing, adjusted: actual)
        }
        #expect(existing.first?.teaching.campus == "东区")
    }

    @Test func incompleteOrDifferentAssignmentAndTimeNeverSilentlyDisappear() throws {
        let actual = adjusted([moved()])
        for text in [
            "设计,甲,周三,5,6,8,B205,东区,T01",
            "设计,甲/乙,周三,5,6,8,B205,东区,T02",
            "设计,甲/乙,周三,5,6,8,B205,东区",
            "设计,甲/乙,周三,5,6,8,B205,,T01",
            "设计,甲/乙,周三,5,6,8,B205,西区,T01",
            "设计,甲/乙,周三,5,6,8,B206,东区,T01",
            "设计,甲/乙,周三,5,5,8,B205,东区,T01",
            "设计,甲/乙,周三,5,6,9,B205,东区,T01",
            "设计,甲/乙,周四,5,6,8,B205,东区,T01",
            "素描,甲/乙,周三,5,6,8,B205,东区,T01"
        ] {
            let fresh = try rows(text)
            let plan = try TeachingImport.changes(for: fresh, existing: rows(design), adjusted: actual)
            #expect(plan.additions == fresh && plan.matchedAdjustments.isEmpty)
        }
    }

    @Test func onlyAnExactAdjustedOccurrenceInThisTeachingTermCounts() throws {
        let fresh = try rows("设计,甲/乙,周三,5,6,8,B205,东区,T01")
        var wrongRole = moved(), wrongTerm = moved(), normal = moved(), shifted = moved()
        wrongRole.isTeaching = false
        wrongTerm.termID = "other"
        normal.wasRescheduled = false
        shifted.end = shifted.end.addingTimeInterval(1)
        let actual = adjusted([wrongRole, wrongTerm, normal, shifted])
        let plan = try TeachingImport.changes(for: fresh, existing: rows(design), adjusted: actual)
        #expect(plan.additions == fresh && plan.matchedAdjustments.isEmpty)
    }
}
