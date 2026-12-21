import Foundation
import Testing
@testable import ScheduleCore

struct AcademicContinuityTests {
    private func row(_ room: String, title: String = "数学", day: Int = 0, weeks: Set<Int> = []) -> ParsedCourse {
        ParsedCourse(title: title, teacher: "老师", room: room, weekday: day, startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private func source(_ course: ParsedCourse, _ task: String, account: String = "same") -> AcademicVerifiedSource {
        AcademicVerifiedSource(studentTag: account, termTag: "spring", tasks: [course: task])
    }

    @Test func verifiedTaskAllowsReviewOfAnOtherwiseUnrecognizableRename() {
        let old = row("A"), new = row("A", title: "高等数学")
        let previous = source(old, "math")
        #expect(AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [new], previous: previous, incoming: source(new, "math")))
        #expect(!AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [new], previous: previous, incoming: source(new, "other")))
        #expect(!AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [new], previous: nil, incoming: source(new, "math")))
        #expect(!AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [new], previous: previous, incoming: source(new, "math", account: "another")))
    }

    @Test func sameNameDoesNotReplaceVerifiedOwnership() {
        let old = row("A")
        let previous = source(old, "math")
        #expect(!AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [old], previous: previous, incoming: nil))
        #expect(!AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [old], previous: previous, incoming: source(old, "math", account: "another")))
        #expect(AcademicRefreshDiff.hasContinuity(baseline: [old], latest: [row("B")], previous: nil, incoming: nil))
    }

    @Test func splitsAndMergesCannotBeAppliedAsIndependentCourseAdditions() {
        let series = row("A")
        let split: Set<ParsedCourse> = [row("A", weeks: [1, 3]), row("B", weeks: [2])]
        for diff in [AcademicRefreshDiff(baseline: [series], latest: split), AcademicRefreshDiff(baseline: split, latest: [series])] {
            let all = diff.changes(totalWeeks: 3)
            #expect(all.count == 3)
            #expect(all.allSatisfy { diff.affectedByReshaping([$0], totalWeeks: 3) })
            #expect(diff.affectedByReshaping(all, totalWeeks: 3))
        }
    }

    @Test func unrelatedRowsRemainSelectableDuringASplit() {
        let diff = AcademicRefreshDiff(baseline: [row("A"), row("C", day: 2)],
            latest: [row("A", weeks: [1, 3]), row("B", weeks: [2]), row("D", day: 2)])
        let separate = diff.changes(totalWeeks: 3).filter { $0.before?.weekday == 2 }
        #expect(separate.count == 1)
        #expect(!diff.affectedByReshaping(separate, totalWeeks: 3))
    }
}
