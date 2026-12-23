import Foundation
import Testing
@testable import ScheduleCore

struct FreeTimePlanTests {
    private let monday = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 12, day: 28))!

    private func day(_ offset: Int) -> Date {
        ScheduleRules.calendar.date(byAdding: .day, value: offset, to: monday)!
    }

    private func lesson(_ offset: Int, _ from: String, _ to: String, teaching: Bool = false) -> CourseOccurrence {
        CourseOccurrence(id: "相同课次", courseID: "相同课程", title: "课程名", room: "教室",
                         teacher: "任课老师", start: ScheduleRules.date(day: day(offset), time: from)!,
                         end: ScheduleRules.date(day: day(offset), time: to)!, remindersEnabled: false,
                         termID: teaching ? "授课学期" : "上课学期", isTeaching: teaching)
    }

    private func term(_ lessons: [CourseOccurrence] = [], weeks: Set<Int> = [1],
                      exams: [Exam] = []) -> FreeTimePlan.Term {
        .init(startDate: monday, scheduledWeeks: weeks, occurrences: lessons, exams: exams)
    }

    private func request(_ first: Int, _ last: Int, from: Int = 8 * 60, to: Int = 18 * 60) -> FreeTimePlan.Request {
        .init(firstDay: day(first), lastDay: day(last), startMinute: from, endMinute: to)
    }

    @Test func subtractsBothRolesAndExamsDespiteIdenticalIDsOrDisabledReminders() {
        let student = term([lesson(0, "09:00", "10:30"), lesson(0, "12:30", "13:00")])
        let teacher = term([lesson(0, "10:00", "12:00", teaching: true)],
                           exams: [Exam(courseTitle: "监考", date: monday, startTime: "12:00", endTime: "13:30")])
        let plan = FreeTimePlan(request: request(0, 0), terms: [teacher, student])
        #expect(plan.days.flatMap(\.slots).map(\.timeRange) == ["08:00–09:00", "13:30–18:00"])
        #expect(plan == FreeTimePlan(request: request(0, 0), terms: [student, teacher]))
    }

    @Test func clipsToDailyHoursAndKeepsFullyBusyDaysDistinctFromMissingData() {
        let courses = [lesson(0, "07:00", "08:00"), lesson(0, "18:00", "20:00"),
                       lesson(1, "07:30", "10:00"), lesson(1, "17:30", "20:00"),
                       lesson(2, "07:00", "22:00")]
        let plan = FreeTimePlan(request: request(0, 2), terms: [term(courses)])
        #expect(plan.days.map { $0.slots.map(\.timeRange) } == [
            ["08:00–18:00"], ["10:00–17:30"], []
        ])
        #expect(plan.unknownDayCount == 0)
    }

    @Test func originalWeekSurvivesCancellationAndOnlyTheActualMakeupDateIsAdded() {
        // Store 已移除停课，另一节课调到原课表未排课的下一周。
        var moved = lesson(8, "14:20", "15:10")
        moved.wasRescheduled = true
        let plan = FreeTimePlan(request: request(6, 9), terms: [term([moved])])
        #expect(plan.days.map(\.id) == [day(6), day(8)])
        #expect(plan.days.map { $0.slots.map(\.timeRange) } == [
            ["08:00–18:00"], ["08:00–14:20", "15:10–18:00"]
        ])
        #expect(plan.unknownDayCount == 2)
        let cancelled = FreeTimePlan(request: request(0, 0), terms: [term()])
        #expect(cancelled.days.flatMap(\.slots).map(\.timeRange) == ["08:00–18:00"])
    }

    @Test func emptyTermsAndUnscheduledWeeksDoNotImplyAvailability() {
        let empty = FreeTimePlan(request: request(0, 6), terms: [term(weeks: [])])
        #expect(empty.days.isEmpty)
        #expect(empty.unknownDayCount == 7)
        let future = FreeTimePlan(request: request(7, 13), terms: [term([lesson(0, "09:00", "10:00")])])
        #expect(future.days.isEmpty)
        #expect(future.unknownDayCount == 7)
        #expect(future.share(for: []) == nil)
    }

    @Test func anExamOnlySuppliesEvidenceForItsOwnDate() {
        let exam = Exam(courseTitle: "考试", date: day(5), startTime: "09:00", endTime: "11:00")
        let plan = FreeTimePlan(request: request(3, 7), terms: [term(weeks: [], exams: [exam])])
        #expect(plan.days.map(\.id) == [day(5)])
        #expect(plan.days.flatMap(\.slots).map(\.timeRange) == ["08:00–09:00", "11:00–18:00"])
        #expect(plan.unknownDayCount == 4)
        var malformed = exam
        malformed.endTime = "25:00"
        let uncertain = FreeTimePlan(request: request(5, 5), terms: [term(exams: [malformed])])
        #expect(uncertain.days.isEmpty)
        #expect(uncertain.unknownDayCount == 1)
    }

    @Test func roundsBusySecondsOutwardAndRespectsOvernightOccupancy() {
        var overnight = lesson(0, "16:30", "17:00")
        overnight.start.addTimeInterval(20)
        overnight.end = ScheduleRules.date(day: day(1), time: "08:15")!.addingTimeInterval(1)
        let plan = FreeTimePlan(request: request(0, 1), terms: [term([overnight])])
        #expect(plan.days.flatMap(\.slots).map(\.timeRange) == ["08:00–16:30", "08:16–18:00"])
    }

    @Test func outputsOnlyCurrentlySelectedDatesAndTimesInCampusOrder() throws {
        let exam = Exam(courseTitle: "保密科目", date: day(4), startTime: "09:00", endTime: "10:00",
                        room: "保密考场", seatNumber: "A001", notes: "保密备注")
        let original = FreeTimePlan(request: request(0, 4),
                                    terms: [term([lesson(0, "11:00", "12:00", teaching: true)], exams: [exam])])
        let slots = original.days.flatMap(\.slots)
        let first = try #require(slots.first)
        let last = try #require(slots.last)
        #expect(original.share(for: []) == nil)
        let selected: Set<FreeTimePlan.Slot> = [last, first]
        let firstLine = ScheduleRules.lessonDay(monday, includeYear: true) + "  08:00–11:00"
        let lastLine = ScheduleRules.lessonDay(day(4), includeYear: true) + "  10:00–18:00"
        let share = try #require(original.share(for: selected))
        #expect(share.days.flatMap(\.slots) == [first, last])
        #expect(share.text == "我的空闲时间（北京时间）\n\(firstLine)\n\(lastLine)")
        let changed = FreeTimePlan(request: request(0, 4), terms: [term([lesson(0, "10:00", "12:00")], exams: [exam])])
        #expect(changed.share(for: selected)?.text == "我的空闲时间（北京时间）\n\(lastLine)")
        #expect(changed.share(for: [first]) == nil)
        let wholeDay = try #require(original.days.last)
        let shared = try #require(original.share(for: Set(wholeDay.slots)))
        #expect(shared.text.hasSuffix("08:00–09:00、10:00–18:00"))
    }

    @Test func longSelectionsKeepAllDatesInTextWithoutRenderingAnOversizedPoster() throws {
        let plan = FreeTimePlan(request: request(0, 20), terms: [term(weeks: [1, 2, 3])])
        let slots = plan.days.flatMap(\.slots)
        let fits = try #require(plan.share(for: Set(slots.prefix(FreeTimePlan.Share.posterLimit))))
        #expect(fits.allowsPoster)
        let long = try #require(plan.share(for: Set(slots)))
        #expect(!long.allowsPoster)
        #expect(long.text.split(separator: "\n").count == 22)
        #expect(long.days.last?.id == day(20))
    }

    @Test func optionalLunchAndTravelAreRemovedBeforeMinimumLength() {
        var query = request(0, 0)
        query.filters = .init(minimumMinutes: 30, commuteMinutes: 15, reserveLunch: true)
        let exam = Exam(courseTitle: "考试", date: monday, startTime: "14:15", endTime: "15:30")
        let plan = FreeTimePlan(request: query, terms: [term([lesson(0, "08:40", "10:30")], exams: [exam])])
        #expect(plan.days.flatMap(\.slots).map(\.timeRange) == ["10:45–12:00", "13:30–14:00", "15:45–18:00"])
        query.filters.lunchEnd = query.filters.lunchStart
        #expect(FreeTimePlan(request: query, terms: [term()]).days.isEmpty)
    }

    @Test func commuteCrossingMidnightDoesNotCreateCoverageOnAnUnknownDay() {
        var query = request(0, 0, from: 0)
        query.filters.commuteMinutes = 30
        let exam = Exam(courseTitle: "考试", date: day(-1), startTime: "23:00", endTime: "23:50")
        let noData = FreeTimePlan(request: query, terms: [term(weeks: [], exams: [exam])])
        #expect(noData.days.isEmpty)
        let known = FreeTimePlan(request: query, terms: [term(exams: [exam])])
        #expect(known.days.flatMap(\.slots).map(\.timeRange) == ["00:20–18:00"])
    }

    @Test func rejectsReversedOrInvalidHoursAndDates() {
        for range in [request(1, 0), request(0, 0, from: -1), request(0, 0, from: 900, to: 900),
                      request(0, 0, from: 900, to: 800), request(0, 0, to: 1500)] {
            #expect(FreeTimePlan(request: range, terms: [term()]).days.isEmpty)
        }
    }
}
