import Foundation
import Testing
@testable import ScheduleCore

struct InkDayTests {
    private let cal = ScheduleRules.calendar
    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }
    private func course(_ day: Int, _ h: Int, _ id: String = "english", termID: String? = nil) -> CourseOccurrence {
        .init(id: id, courseID: id, title: "大学英语", room: "B205", start: date(day,h), end: date(day,h+1), termID: termID)
    }
    private func assignment(_ day: Int, _ h: Int, _ id: String = "a") -> AgendaTask {
        .init(id: id, courseID: "lab", courseTitle: "物理实验", title: "实验报告", due: date(day,h), termID: "autumn")
    }
    @Test func lessonAppearsOnceAndFinishesOnTime() {
        let english = course(26,10)
        let old = course(26,8,"math")
        let later = course(26,16,"design")
        let day = InkDay(now: date(26,9,41), day: date(26), courses: [later, old, english],
                         tasks: [assignment(26,18)], exams: [], leadMinutes: 10)
        #expect(day.focus == .course(english))
        #expect(day.remaining == [.course(later),.task(assignment(26,18))])
        #expect(day.finished == [old])
        #expect(day.week.first == date(26))
        #expect(day.week.last == date(32))
        let end = InkDay(now: english.end, day: english.start, courses: [english,course(28,8)],
                         tasks: [], exams: [], leadMinutes: 10)
        #expect(end.focus == nil && end.finished == [english] && end.upcoming == course(28,8))
    }
    @Test func futureAndPastDoNotClaimLiveStatus() {
        for now in [date(24), date(28)] {
            let day = InkDay(now: now, day: date(26), courses: [course(26,10),course(27,10)],
                             tasks: [assignment(27,18)], exams: [], leadMinutes: 10)
            #expect(day.focus == nil && day.finished.isEmpty && !day.isToday)
            #expect(day.remaining == [.course(course(26,10))])
            #expect(day.upcoming == nil && day.otherTasks.isEmpty)
        }
    }
    @Test func freeDayShowsAssignmentThenTomorrow() {
        let day = InkDay(now: date(27,14), day: date(27), courses: [course(28,8)],
                         tasks: [assignment(27,20)], exams: [], leadMinutes: 10)
        #expect(day.focus == .task(assignment(27,20)))
        #expect(day.upcoming?.start == date(28,8))
        #expect(day.remaining.isEmpty)
    }
    @Test func examPreemptsClassWithoutHidingTask() throws {
        let session = try #require(ExamSession(exam: .init(courseTitle: "考试", date: date(26), startTime: "10:30", endTime: "11:30"), termID: "a"))
        let day = InkDay(now: date(26,10), day: date(26), courses: [course(26,10)],
                         tasks: [assignment(26,10)], exams: [session], leadMinutes: 10)
        #expect(day.focus == .exam(session))
        #expect(day.remaining.count == 2 && day.laterExam == nil)
    }
    @Test func tasksWithSameIdentityInDifferentTermsAreDistinct() {
        let first = assignment(26,12)
        var second = first
        second.termID = "spring"
        let day = InkDay(now: date(26,11), day: date(26), courses: [course(26,17)],
                         tasks: [second,first], exams: [], leadMinutes: 10)
        #expect(day.focus == .task(first))
        #expect(day.remaining == [.task(second),.course(course(26,17))])
    }
    @Test func overdueWorkDoesNotCrowdOutTheNextSevenDays() {
        let now = date(26, 12)
        var previous = assignment(23, 9)
        previous.termID = "summer"
        let dueNow = assignment(26, 12)
        let next = assignment(27, 8, "next")
        let last = assignment(33, 12, "last")
        let tasks = [assignment(33, 13, "outside"), last, assignment(26, 11, "earlierToday"),
                     previous, assignment(24, 9, "old1"), assignment(25, 9, "old2"), dueNow, next]
        let day = InkDay(now: now, day: now, courses: [], tasks: tasks, exams: [], leadMinutes: 10)
        #expect(day.overdueCount == 4 && day.taskCount == 1)
        #expect(day.focus == .task(dueNow) && day.remaining.isEmpty)
        #expect(day.otherTasks == [next, last])
        let later = InkDay(now: date(26, 12, 1), day: now, courses: [], tasks: tasks, exams: [], leadMinutes: 10)
        #expect(later.overdueCount == 5 && later.taskCount == 0)
        #expect(later.focus == nil && later.remaining.isEmpty)
        let past = InkDay(now: now, day: date(23), courses: [], tasks: tasks, exams: [], leadMinutes: 10)
        #expect(past.remaining == [.task(previous)])
        #expect(past.overdueCount == 0 && past.otherTasks.isEmpty)
    }
    @Test func lastDayKeepsFinishedLessonsAndShowsNextTermsFirstClass() {
        let first = TermSummary(id: "a", name: "旧学期", startDate: date(19), totalWeeks: 1)
        let second = TermSummary(id: "b", name: "新学期", startDate: date(26), totalWeeks: 1)
        let ended = course(25, 9, termID: first.id)
        let next = course(26, 8, termID: second.id)
        let now = date(25, 23, 59)
        let items = TermSelection.agendaOccurrences(in: [second, first], from: now) { id in
            id == first.id ? [course(24, 8, "old", termID: first.id), ended] : [next]
        }
        #expect(items == [ended, next])
        let day = InkDay(now: now, day: now, courses: items, tasks: [], exams: [], leadMinutes: 10)
        #expect(day.finished == [ended] && day.upcoming == next)
        let midnight = date(26)
        let newDay = InkDay(now: midnight, day: midnight, courses: items, tasks: [], exams: [], leadMinutes: 10)
        #expect(newDay.focus == .course(next) && newDay.finished.isEmpty && newDay.upcoming == nil)
    }
    @Test func overlappingTermsSelectTheOwnerEvenOnItsFreeDays() {
        let long = TermSummary(id: "a", name: "长学期", startDate: date(19), totalWeeks: 3)
        let short = TermSummary(id: "b", name: "短学期", startDate: date(26), totalWeeks: 1)
        let first = course(27, 10, termID: short.id)
        let resumed = course(33, 8, "resumed", termID: long.id)
        let items = TermSelection.agendaOccurrences(in: [long, short], from: date(25, 16)) { id in
            id == long.id ? [course(26, 8, termID: long.id), resumed] : [first]
        }
        #expect(items == [first, resumed])
        let day = InkDay(now: date(26, 7), day: date(26), courses: items, tasks: [], exams: [], leadMinutes: 10)
        #expect(day.courses.isEmpty && day.upcoming == first)
    }
    @Test func tiesAndUnknownLocations() {
        #expect(ScheduleRules.next(in: [course(26,10,"z"),course(26,10,"a")], now: date(26,10))?.id == "a")
        #expect(ScheduleRules.needsMove(from: " · ", to: "B205") == nil)
        #expect(ScheduleRules.needsMove(from: "A308", to: "待确认") == nil)
        let x = TermSummary(id: "x", name: "相同", startDate: date(26), totalWeeks: 15)
        var y = x
        y.id = "y"
        #expect(TermSelection.current(in: [x, y], on: date(26))?.id == TermSelection.current(in: [y, x], on: date(26))?.id)
    }
}
