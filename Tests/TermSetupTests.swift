import Foundation
import Testing
@testable import ScheduleCore

struct TermSetupTests {
    private typealias Plan = NewTermPlan<ArchivedPeriod>
    private let calendar = ScheduleRules.calendar

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var custom: [ArchivedPeriod] {
        [.init(index: 1, start: "07:50", end: "08:35"),
         .init(index: 2, start: "13:15", end: "14:00"),
         .init(index: 3, start: "21:30", end: "22:15"),
         .init(index: 4, start: "23:20", end: "23:55")]
    }

    private var current: Plan.Source {
        .init(term: .init(id: "current", name: "新学期", startDate: day(2026, 9, 7), totalWeeks: 18),
              role: .student, periods: Array(custom.prefix(2)))
    }

    private var earlier: Plan.Source {
        .init(term: .init(id: "earlier", name: "春季", startDate: day(2026, 3, 2), totalWeeks: 16),
              role: .student, periods: custom)
    }

    @Test func reusingAnOlderCalendarLeavesTheNewNameAndStartIntact() {
        var plan = Plan(current: current, terms: [earlier.term, current.term])
        #expect(plan.name == "新学期 2")
        #expect(plan.weeks == 18)
        #expect(plan.source == current)
        let newStart = plan.start
        #expect(newStart > current.term.endDate)
        plan.name = "下一学期"
        plan.use(earlier)
        #expect(plan.weeks == 16)
        #expect(plan.source?.periods == custom)
        #expect(plan.name == "下一学期")
        #expect(plan.start == newStart)
        plan.weeks = 17
        #expect(plan.preview.totalWeeks == 17)
        #expect(plan.source?.term.totalWeeks == 16)
        #expect(plan.issue(currentID: current.id, currentRole: .student, sources: [earlier, current]) == nil)
        plan.use(nil)
        #expect(plan.weeks == 20)
        #expect(plan.source == nil)
    }

    @Test func changedOwnerOrChangedSourceRequiresASecondLook() {
        var plan = Plan(current: current, terms: [current.term, earlier.term])
        let teacher = Plan.Source(term: earlier.term, role: .teacher, periods: custom)
        plan.use(teacher)
        #expect(plan.source == current)
        #expect(plan.weeks == 18)
        plan.use(earlier)
        #expect(plan.issue(currentID: earlier.id, currentRole: .student, sources: [earlier, current]) != nil)
        #expect(plan.issue(currentID: current.id, currentRole: .teacher, sources: [earlier, current]) != nil)
        #expect(plan.issue(currentID: current.id, currentRole: .student, sources: [current]) != nil)
        #expect(plan.issue(currentID: current.id, currentRole: .student, sources: [teacher, current]) != nil)
        var changed = custom
        changed[1].start = "13:10"
        let revised = Plan.Source(term: earlier.term, role: .student, periods: changed)
        #expect(plan.issue(currentID: current.id, currentRole: .student, sources: [revised, current]) != nil)
        plan.use(revised)
        #expect(plan.issue(currentID: current.id, currentRole: .student, sources: [revised, current]) == nil)
    }

    @Test func holidaySelectionUsesTheSchoolMondayAndDropsOutOfRangeSuggestions() {
        let sunday = day(2027, 2, 7, hour: 23)
        var plan = Plan(current: current, terms: [current.term], suggestedDay: sunday)
        #expect(plan.start == day(2027, 2, 1))
        plan.weeks = 1
        #expect(calendar.startOfDay(for: plan.preview.endDate) == day(2027, 2, 7))
        #expect(plan.courseDay(in: plan.preview) == day(2027, 2, 7))
        plan.start = day(2027, 2, 8)
        #expect(plan.courseDay(in: plan.preview) == nil)
    }

    @Test func calibrationRoundTripsAcrossNewYearAndEveryWeekday() {
        let monday = day(2026, 12, 28)
        for offset in 0..<7 {
            let date = calendar.date(byAdding: .day, value: offset, to: monday)!
            #expect(TermSelection.firstMonday(containing: date) == monday)
            for week in [1, 2, 18, 53] {
                let start = TermSelection.firstMonday(containing: date, inWeek: week)
                #expect(calendar.component(.weekday, from: start) == 2)
                #expect(ScheduleRules.week(on: date, semesterStart: start) == week)
                let term = TermSummary(id: "sample", name: "预览", startDate: start, totalWeeks: week)
                #expect(calendar.startOfDay(for: term.endDate) == day(2027, 1, 3))
            }
        }
    }

    @Test func previewExcludesItselfAndAdjacentTermsButDetectsBothOverlapDirections() {
        let week = TermSummary(id: "one", name: "短学期", startDate: day(2026, 9, 7), totalWeeks: 1)
        let adjacent = TermSummary(id: "two", name: "下周", startDate: day(2026, 9, 14), totalWeeks: 1)
        let long = current.term
        #expect(week.overlappingTerms(in: [week, adjacent, long]) == [long])
        #expect(long.overlappingTerms(in: [week, adjacent, long]) == [week, adjacent])
    }

    @Test func repeatedResizePreservesCustomBreaksAndManualEdits() {
        var clock = PeriodDraft(custom)
        let resize: ([ArchivedPeriod], Int) -> [ArchivedPeriod]? = { Array($0.prefix($1)) }
        clock.resize(to: 1, extending: resize)
        #expect(clock.canRestore)
        #expect(clock.periods.count == 1)
        clock.periods[0].start = "07:40"
        clock.resize(to: 3, extending: resize)
        clock.periods[2].end = "22:20"
        clock.resize(to: 2, extending: resize)
        clock.resize(to: 4, extending: resize)
        var expected = custom
        expected[0].start = "07:40"
        expected[2].end = "22:20"
        #expect(clock.periods == expected)
        #expect(!clock.canRestore)
    }

    @Test func failedExtensionAndPartialImportKeepUnclaimedTimes() {
        var clock = PeriodDraft(custom)
        clock.resize(to: 1) { Array($0.prefix($1)) }
        let failed = clock.resize(to: 5) { _, _ in nil }
        #expect(!failed)
        #expect(clock.periods == Array(custom.prefix(1)))
        clock.acceptExpansion(clock.periods)
        let imported = ArchivedPeriod(index: 2, start: "10:20", end: "11:00")
        clock.acceptExpansion([custom[0], imported])
        clock.resize(to: 4) { Array($0.prefix($1)) }
        #expect(clock.periods == [custom[0], imported, custom[2], custom[3]])
        #expect(!clock.canRestore)
    }
}
