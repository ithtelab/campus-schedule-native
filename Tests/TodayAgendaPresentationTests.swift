import Foundation
import Testing
@testable import ScheduleCore

struct TodayAgendaPresentationTests {
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 23) -> Date {
        ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func lesson(_ id: String, _ start: Date, _ end: Date, teaching: Bool = false) -> CourseOccurrence {
        CourseOccurrence(id: id, courseID: id, title: teaching ? "物理" : "数学",
                         room: teaching ? "A101" : "B202", start: start, end: end,
                         termID: teaching ? "teacher" : "student", isTeaching: teaching)
    }

    private func plan(_ now: Date, _ lessons: [CourseOccurrence], day: Date? = nil,
                      tasks: [AgendaTask] = [], exams: [ExamSession] = []) -> InkDay {
        InkDay(now: now, day: day ?? now, courses: lessons, tasks: tasks, exams: exams, leadMinutes: 10)
    }

    @Test func sameOccurrenceIDInTwoRolesStaysVisibleAcrossPreparationBoundary() {
        let student = lesson("same", at(14), at(15))
        let teacher = lesson("same", at(14), at(16), teaching: true)
        let next = lesson("next", at(16), at(17))
        for now in [at(13, 29), at(13, 30), at(14), at(14, 59)] {
            let day = plan(now, [teacher, next, student])
            let view = TodayAgendaPresentation(day: day, now: now, role: .student)
            #expect(view.focusCourses == [student, teacher])
            #expect(view.groupTitle == (now < at(14) ? "14:00 · 两项同时开始" : "14:00 · 两项同时进行"))
            #expect(view.ongoing.isEmpty && view.remaining == [.course(next)])
            let other = TodayAgendaPresentation(day: day, now: now, role: .teacher)
            #expect(other.focusCourses == [teacher, student])
            let picked = TodayAgendaPresentation(day: day, now: now, role: .teacher, preferred: student.occurrenceKey)
            #expect(picked.focusCourses == [student, teacher])
            #expect(picked.remaining == view.remaining)
        }
        let atEnd = plan(student.end, [teacher, next, student])
        let view = TodayAgendaPresentation(day: atEnd, now: student.end, role: .student, preferred: student.occurrenceKey)
        #expect(view.groupTitle == nil && view.focusCourses == [teacher])
        #expect(view.remaining == [.course(next)] && atEnd.finished == [student])
    }

    @Test func staggeredOverlapsKeepActualTimesAndNeverAbsorbAnAdjacentLessonOrTask() {
        let first = lesson("first", at(9), at(10))
        let second = lesson("second", at(9, 30), at(10, 30), teaching: true)
        let third = lesson("third", at(10), at(11))
        let next = lesson("next", at(11), at(12))
        let task = AgendaTask(id: "note", courseID: "first", courseTitle: "数学", title: "交作业", due: at(10, 45))
        for now in [at(8, 55), at(9, 35)] {
            let day = plan(now, [third, second, first, next], tasks: [task])
            let view = TodayAgendaPresentation(day: day, now: now, role: .teacher, preferred: second.occurrenceKey)
            #expect(view.groupTitle == "3 门课时间重叠")
            #expect(view.focusCourses == [first, second, third])
            #expect(view.remaining == [.task(task), .course(next)])
        }
    }

    @Test func examCanLeadWhileAnActiveCourseStaysOutOfUpcoming() throws {
        let now = at(9, 35)
        let active = lesson("active", at(9), at(10))
        let next = lesson("later", at(10), at(11))
        let exam = try #require(ExamSession(exam: Exam(courseTitle: "考试", date: now, startTime: "10:15",
                                                      endTime: "12:00"), termID: "student"))
        let day = plan(now, [active, next], exams: [exam])
        let view = TodayAgendaPresentation(day: day, now: now, role: .student)
        #expect(day.focus == .exam(exam) && view.focusCourses.isEmpty)
        #expect(view.ongoing == [.course(active)] && view.remaining == [.course(next)])
    }

    @Test func previewOfAnotherDateNeverShowsActiveStatus() {
        let first = lesson("first", at(9), at(10))
        let second = lesson("second", at(9), at(11), teaching: true)
        for now in [at(9, day: 22), at(9, day: 24)] {
            let day = plan(now, [second, first], day: first.start)
            let view = TodayAgendaPresentation(day: day, now: now, role: .teacher)
            #expect(view.ongoing.isEmpty && view.focusCourses.isEmpty && view.groupTitle == nil)
            #expect(view.remaining == [.course(first), .course(second)])
        }
    }

    @Test func tomorrowKeepsBothRolesAtTheFirstStartOnly() throws {
        let first = lesson("same", at(8), at(9))
        let second = lesson("same", at(8), at(10), teaching: true)
        let later = lesson("later", at(8, 30), at(9, 30))
        let day = plan(at(20, day: 22), [later, second, first])
        let next = try #require(day.upcoming)
        let rows = TodayAgendaPresentation.upcoming(next, in: [later, first, second], role: .teacher)
        #expect(rows == [second, first])
    }

    @Test func selectedWednesdayPinsTheWeekAndIdentityButWeeklyUsesTheWholeTerm() throws {
        let term = TermSummary(id: "autumn", name: "秋季", startDate: at(0, day: 14), totalWeeks: 4)
        let target = try #require(CourseDayTarget(day: at(23, 59), term: term, role: .teacher))
        #expect(target.weekday == 2 && target.week == 2 && target.day == at(0))
        #expect(target.term.courseDay(week: target.week, weekday: target.weekday) == target.day)
        #expect(target.matches(term: term, role: .teacher))
        #expect(!target.matches(term: term, role: .student))
        var moved = term
        moved.startDate = at(0, day: 21)
        #expect(!target.matches(term: moved, role: .teacher))
        func weeks(_ option: CourseRepetition) -> Set<Int> {
            option.weeks(total: term.totalWeeks, singleWeek: target.week, customWeeks: [1, 2, 5])
        }
        #expect(weeks(.once) == [2])
        #expect(weeks(.everyWeek) == [1, 2, 3, 4])
        #expect(weeks(.odd) == [1, 3] && weeks(.even) == [2, 4])
        #expect(weeks(.custom) == [1, 2])
    }

    @Test func fallbackSemesterNeverBecomesAnImplicitHolidayDestination() throws {
        let old = TermSummary(id: "old", name: "上学期", startDate: at(0, day: 14), totalWeeks: 1)
        let future = TermSummary(id: "next", name: "下学期", startDate: at(0, day: 28), totalWeeks: 1)
        for terms in [[old], [future], [old, future]] {
            let fallback = try #require(TermSelection.preferred(in: terms, on: at(9)))
            #expect(CourseDayTarget(day: at(9), term: fallback, role: .student) == nil)
        }
        let last = try #require(CourseDayTarget(day: old.endDate, term: old, role: .student))
        #expect(last.weekday == 6 && last.week == 1)
        #expect(CourseDayTarget(day: old.endDate.addingTimeInterval(1), term: old, role: .student) == nil)
    }
}
