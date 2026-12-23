import Foundation
import Testing
@testable import ScheduleCore

struct ImportPlanSafetyTests {
    private func math(_ weeks: Set<Int> = Set(1...16), teacher: String = "陈老师", room: String = "A302") -> ParsedCourse {
        ParsedCourse(title: "高等数学", teacher: teacher, room: room,
                     weekday: 0, startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private let sports = ParsedCourse(title: "体育", weekday: 1, startPeriod: 3, endPeriod: 3)

    @Test func equivalentFullTermsAreOneRowInEitherOrder() {
        for rows in [[math([]), math(), sports], [math(), math([]), sports]] {
            let plan = ImportPlanner.plan(.init(courses: rows), existing: [], totalWeeks: 16)
            #expect(plan.courses == [rows[0], sports])
            #expect(plan.alternativeCourses.isEmpty)
            #expect(plan.sourceIndices == [0, 2])
            #expect(plan.addedCount == 2)
            #expect(plan.conflicts.isEmpty)
            #expect(plan.warnings.isEmpty)
            #expect(plan.wasEdited)
        }
    }

    @Test func equivalentWeeksDoNotHideContradictoryDetails() {
        let rows = [math([]), math(room: "B205"), sports]
        let plan = ImportPlanner.plan(.init(courses: rows), existing: [], totalWeeks: 16)
        #expect(plan.courses == [sports])
        #expect(plan.alternativeCourses == [rows[0], rows[1]])
        #expect(plan.sourceIndices == [2])
        #expect(plan.warnings.contains { $0.contains("教室") })
        #expect(plan.wasEdited)
    }

    @Test func sixteenAlternativesStayUnselectedUntilOneIsChosen() {
        let choices = (1...16).map { math(teacher: "教师\($0)", room: "A\($0)") }
        let source = ParseOutcome(courses: choices)
        let plan = ImportPlanner.plan(source, existing: [], totalWeeks: 20)
        #expect(!plan.isApplicable)
        #expect(plan.alternativeCourses == choices)
        #expect(plan.sourceIndices.isEmpty)
        #expect(plan.conflicts.isEmpty)
        #expect(plan.wasEdited)
        #expect(plan.warnings.contains { $0.contains("备选") && $0.contains("自动检查") })
        #expect(AcademicSystemProfile.refreshBaseline(source, matching: plan) == nil)

        let chosen = plan.replanned(with: [choices[7]])
        #expect(chosen.courses == [choices[7]])
        #expect(chosen.sourceIndices == [0])
        #expect(chosen.alternativeCourses.isEmpty)
        #expect(chosen.addedCount == 1)
        #expect(chosen.wasEdited)
        #expect(!chosen.warnings.contains { $0.contains("已跳过") })
        let subset = ParseOutcome(courses: chosen.courses)
        #expect(AcademicSystemProfile.refreshBaseline(subset, matching: chosen) == nil)

        let competing = plan.replanned(with: [choices[7], choices[2]])
        #expect(!competing.isApplicable)
        #expect(competing.alternativeCourses == [choices[7], choices[2]])
        #expect(competing.warnings.filter { $0.contains("备选") }.count == 1)
    }

    @Test func choosingAnAlternativeRechecksExistingDetailsWeeksAndConflicts() {
        let existing = math([1])
        let other = ParsedCourse(title: "物理", weekday: 0, startPeriod: 2, endPeriod: 3, weeks: [1])
        let first = math([1, 25], teacher: "", room: "B205")
        let second = math([1], teacher: "李老师", room: "C301")
        let clipped = math([1], teacher: "", room: "B205")
        let invalid = math([25], room: "D101")
        let source = ParseOutcome(courses: [first, sports, second, clipped, invalid])
        let plan = ImportPlanner.plan(source, existing: [existing, other], totalWeeks: 20)
        #expect(plan.courses == [sports])
        #expect(plan.sourceIndices == [1])
        #expect(plan.alternativeCourses == [clipped, second])
        #expect(plan.conflicts.isEmpty)
        let chosen = plan.replanned(with: [sports, clipped])
        #expect(chosen.courses == [sports, math([1], room: "B205")])
        #expect(chosen.sourceIndices == [0, 1])
        #expect(chosen.addedCount == 1)
        #expect(chosen.updatedCount == 1)
        #expect(chosen.conflicts.count == 1)
        #expect(chosen.conflicts.first?.other == other)
        #expect(chosen.warnings.contains { $0.contains("部分周次") })
        #expect(chosen.warnings.contains { $0.contains("陈老师") })
    }

    @Test func recoveringPeriodsExposesNewAlternativesWithoutSelectingAnyOrRestoringEarlierOnes() {
        let early = [math([1]), math([1], room: "B205")]
        let late = ParsedCourse(title: "晚课", teacher: "林老师", weekday: 1, startPeriod: 11, endPeriod: 12)
        var lateOther = late
        lateOther.teacher = "王老师"
        let input = ParseOutcome(courses: [math([1, 23]), lateOther, sports, early[1], late, lateOther])
        var plan = ImportPlanner.plan(input, existing: [], totalWeeks: 20)
        plan.warnings.append("授权提示")
        #expect(plan.courses == [sports])
        #expect(plan.alternativeCourses == early)
        #expect(plan.periodRecovery?.requiredCount == 12)

        let extended = plan.replanned(with: plan.courses, periodCount: 12)
        #expect(extended.courses == [sports])
        #expect(extended.alternativeCourses == [lateOther, late])
        #expect(extended.periodRecovery == nil)
        #expect(extended.warnings.contains("授权提示"))
        #expect(extended.warnings.filter { $0.contains("备选") }.count == 1)
        #expect(extended.wasEdited)

        let chosen = extended.replanned(with: [early[0], late])
        #expect(chosen.courses == [early[0], late])
        #expect(chosen.alternativeCourses.isEmpty)
        #expect(chosen.sourceIndices == [0, 1])
        #expect(chosen.warnings.filter { $0.contains("部分周次") }.count == 1)
        #expect(chosen.wasEdited)
    }

    @Test func missingFieldsInPastedSchedulePreserveBothOldValues() {
        let incoming = TimetableTextParser.parseLines("周一 第1-2节 高等数学 1-16周")
        let plan = ImportPlanner.plan(incoming, existing: [math()], totalWeeks: 20)
        #expect(plan.courses == [math()])
        #expect(plan.previousCourse(for: math()) == math())
        #expect(plan.warnings.contains { $0.contains("保留") && $0.contains("陈老师") && $0.contains("A302") })
        #expect(plan.unchangedCount == 1)
        #expect(plan.updatedCount == 0)
        #expect(plan.addedCount == 0)
        #expect(plan.wasEdited)
    }

    @Test func missingAndPlaceholderFieldsArePreservedIndependently() {
        let roomChange = math(teacher: " \n", room: "B205")
        let roomPlan = ImportPlanner.plan(.init(courses: [roomChange]), existing: [math()], totalWeeks: 20)
        #expect(roomPlan.courses == [math(room: "B205")])
        #expect(roomPlan.updatedCount == 1)
        #expect(roomPlan.warnings.contains { $0.contains("陈老师") })

        let teacherChange = math(teacher: "王老师", room: "教室待定")
        let plan = ImportPlanner.plan(.init(courses: [teacherChange]), existing: [math()], totalWeeks: 20)
        #expect(plan.courses == [math(teacher: "王老师")])
        #expect(plan.warnings.contains { $0.contains("A302") })
        #expect(plan.warnings.contains { $0.contains("陈老师") && $0.contains("王老师") })
        #expect(plan.updatedCount == 1)
        #expect(plan.wasEdited)
    }

    @Test func teacherChangeHasComparisonAndKeepsExactCourseIdentity() {
        let changed = math(teacher: "王老师", room: "B205")
        let plan = ImportPlanner.plan(.init(courses: [changed]), existing: [math()], totalWeeks: 20)
        #expect(plan.courses == [changed])
        #expect(plan.previousCourse(for: changed) == math())
        #expect(plan.updatedCount == 1)
        #expect(plan.unchangedCount == 0)
        #expect(plan.addedCount == 0)
        #expect(plan.warnings.contains { $0.contains("陈老师") && $0.contains("王老师") && $0.contains("待办") })
        #expect(plan.conflicts.isEmpty)
    }

    @Test func reimportCountsUnchangedSeparatelyWithoutChangingIdentityRules() {
        for incoming in [math(), math([])] {
            let plan = ImportPlanner.plan(.init(courses: [incoming, sports]), existing: [math()], totalWeeks: 16)
            #expect(plan.replacedCount == 1)
            #expect(plan.unchangedCount == 1)
            #expect(plan.updatedCount == 0)
            #expect(plan.addedCount == 1)
            #expect(plan.summary.contains("无变化"))
            #expect(!plan.summary.contains("替换"))
            #expect(!plan.wasEdited)
            #expect(plan.warnings.isEmpty)
            #expect(plan.previousCourse(for: sports) == nil)
        }
        #expect(!ImportPlanner.sameIdentity(math(), math([]), totalWeeks: 18))
    }

    @Test func extendingTermAddsOnlyTheMissingWeeksAndSubsequentImportsAreSafe() {
        let extended = math(Set(1...18))
        let tail = math([17, 18])
        for incoming in [extended, math([])] {
            let plan = ImportPlanner.plan(.init(courses: [incoming]), existing: [math()], totalWeeks: 18)
            #expect(plan.courses == [tail])
            #expect(plan.coveredWeeks[tail] == Set(1...16))
            #expect(plan.conflicts.isEmpty)
            #expect(plan.addedCount == 1)
            #expect(plan.replacedCount == 0)
            #expect(plan.wasEdited)
            #expect(plan.warnings.contains { $0.contains("1-16") && $0.contains("17-18") })
            let same = plan.replanned(with: plan.courses)
            #expect(same.courses == plan.courses)
            #expect(same.coveredWeeks == plan.coveredWeeks)
            #expect(same.warnings == plan.warnings)
            let replay = ImportPlanner.plan(.init(courses: plan.courses), existing: [math()], totalWeeks: 18)
            #expect(replay.courses == plan.courses)
            #expect(replay.conflicts == plan.conflicts)
            let repeated = ImportPlanner.plan(.init(courses: [incoming]), existing: [math(), tail], totalWeeks: 18)
            #expect(!repeated.isApplicable)
            #expect(repeated.warnings.contains { $0.contains("无需重复") })
            #expect(repeated.wasEdited)
        }
        let longer = ImportPlanner.plan(.init(courses: [math([])]), existing: [tail, math()], totalWeeks: 20)
        #expect(longer.courses == [math([19, 20])])
    }

    @Test func ambiguousExpansionDoesNotChooseARecordOrWriteDuplicateWeeks() {
        let incoming = ParseOutcome(courses: [math([]), sports])
        for existing in [[math(room: "B205")], [math(teacher: "王老师")], [math(), math([15, 16])]] {
            let plan = ImportPlanner.plan(incoming, existing: existing, totalWeeks: 18)
            #expect(plan.courses == [sports])
            #expect(plan.sourceIndices == [1])
            #expect(plan.warnings.contains { $0.contains("扩周") })
            #expect(plan.wasEdited)
        }
        let duplicate = ImportPlanner.plan(.init(courses: [math()]), existing: [math(), math(room: "B205")], totalWeeks: 20)
        #expect(duplicate.courses.isEmpty)
        #expect(duplicate.previousCourse(for: math()) == nil)
        #expect(duplicate.warnings.contains { $0.contains("无法确定") })
    }

    @Test func sameBatchMayRepeatTheOriginalButCannotCompeteForAddedWeeks() {
        let extended = math(Set(1...18))
        let tail = math([17, 18])
        for rows in [[math(), extended], [extended, math()]] {
            let plan = ImportPlanner.plan(.init(courses: rows), existing: [math()], totalWeeks: 18)
            #expect(Set(plan.courses) == [math(), tail])
            #expect(plan.unchangedCount == 1)
            #expect(plan.addedCount == 1)
            #expect(plan.conflicts.isEmpty)
        }
        let competing = math(Set(1...17))
        let blocked = ImportPlanner.plan(.init(courses: [competing, extended]), existing: [math()], totalWeeks: 18)
        #expect(blocked.courses.isEmpty)
        #expect(blocked.wasEdited)
    }

    @Test func tailRechecksOnlyNewConflictsAndMapsBothSides() {
        let oldOnly = ParsedCourse(title: "物理", weekday: 0, startPeriod: 2, endPeriod: 3, weeks: [1])
        let newOnly = ParsedCourse(title: "化学", weekday: 0, startPeriod: 2, endPeriod: 3, weeks: [18])
        let plan = ImportPlanner.plan(.init(courses: [math([]), newOnly]), existing: [math(), oldOnly], totalWeeks: 18)
        #expect(plan.courses == [math([17, 18]), newOnly])
        #expect(plan.conflicts.count == 1)
        #expect(plan.conflicts.first?.fromSameImport == true)
        #expect(plan.conflicts.first?.incoming == math([17, 18]))
        #expect(plan.conflicts.first?.other == newOnly)
        let filtered = plan.replanned(with: [newOnly])
        #expect(filtered.conflicts.isEmpty)
        #expect(filtered.coveredWeeks.isEmpty)
        #expect(filtered.warnings.isEmpty)
        #expect(filtered.wasEdited)
    }

    @Test func replanRetainsAuthenticationAndOnlyRestoresDeferredRows() throws {
        let late = ParsedCourse(title: "晚课", weekday: 3, startPeriod: 11, endPeriod: 12)
        let impossible = ParsedCourse(title: "无效节次", weekday: 4, startPeriod: 19, endPeriod: 21)
        let input = ParseOutcome(courses: [sports, late, math(teacher: "", room: ""), impossible],
                                 warnings: ["原始解析提示"])
        var plan = ImportPlanner.plan(input, existing: [math()], totalWeeks: 20)
        plan.targetTermID = "term"
        plan.warnings.append("未建立自动检查")
        #expect(plan.deferredCourses == [late])
        #expect(plan.sourceIndices == [0, 2])
        let selected = plan.replanned(with: [math()])
        #expect(selected.basis == plan.basis)
        #expect(selected.periodRecovery?.requiredCount == 12)
        #expect(selected.warnings.contains { $0.contains("保留") })
        #expect(selected.targetTermID == "term")
        let raw = try #require(selected.recoverySource)
        #expect(raw.courses == [math(teacher: "", room: ""), late])

        let revised = selected.replanned(with: [math(room: "B205")], periodCount: 12)
        #expect(revised.courses == [math(room: "B205"), late])
        #expect(revised.basis?.periodCount == 12)
        #expect(revised.sourceIndices == [0, 1])
        #expect(revised.updatedCount == 1)
        #expect(revised.deferredCourses.isEmpty)
        #expect(revised.periodRecovery == nil)
        #expect(revised.wasEdited)
        #expect(revised.warnings.contains("原始解析提示"))
        #expect(revised.warnings.contains("未建立自动检查"))
        #expect(!revised.warnings.contains { $0.contains("保留") || $0.contains("暂未列入") })
        let again = revised.replanned(with: revised.courses)
        #expect(again.courses == revised.courses)
        #expect(again.warnings == revised.warnings)
    }

    @Test func anyExplicitEditOrSubsetInvalidatesAutomaticBinding() {
        let plan = ImportPlanner.plan(.init(courses: [math(), sports]), existing: [], totalWeeks: 20)
        #expect(!plan.wasEdited)
        #expect(plan.replanned(with: plan.courses).wasEdited)
        #expect(plan.replanned(with: [sports]).wasEdited)
        #expect(!plan.replanned(with: []).isApplicable)
        let changed = plan.replanned(with: [sports, math(), math()])
        #expect(changed.sourceIndices == [0, 1])
        #expect(changed.courses == [sports, math()])
        #expect(changed.wasEdited)
        let clipped = ImportPlanner.plan(.init(courses: [math([1, 21])]), existing: [], totalWeeks: 20)
        #expect(clipped.wasEdited)
        #expect(clipped.replanned(with: clipped.courses).warnings == clipped.warnings)
    }
}
