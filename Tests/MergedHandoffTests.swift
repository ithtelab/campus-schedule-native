import Foundation
import Testing
@testable import ScheduleCore

struct MergedHandoffTests {
    private func at(_ hour: Int, _ minute: Int = 0, days: Int = 0) -> Date {
        let calendar = ScheduleRules.calendar
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: hour, minute: minute))!
        return calendar.date(byAdding: .day, value: days, to: base)!
    }

    private func lesson(_ id: String, _ room: String, _ start: Date, _ end: Date,
                        teaching: Bool = false) -> CourseOccurrence {
        CourseOccurrence(id: id, courseID: id, title: (teaching ? "授课" : "上课") + id, room: room,
                         start: start, end: end, termID: teaching ? "b" : "a", isTeaching: teaching)
    }

    private func alerts(_ items: [CourseOccurrence], now: Date, endLead: Int = 0) -> [CourseReminder] {
        NotificationPlan.make(courses: items, now: now, enabled: false, lead: 10, endEnabled: true, endLead: endLead)
    }

    @Test func mergedActivityAndAlertsUseActualNextLessonWithoutChangingStudentSchedule() throws {
        let now = at(8, 15)
        var a = lesson("A", "A101", at(8), at(9))
        let b = lesson("B", "B202", at(10), at(11), teaching: true)
        let c = lesson("C", "C303", at(14), at(15))
        a.nextTitle = c.title
        a.nextRoom = c.room
        let merged = CourseLivePlan.combining(current: [c, a], other: [b], now: now)
        let first = try #require(merged.first)
        #expect(first.occurrenceKey == a.occurrenceKey)
        #expect(first.nextTitle == b.title && first.nextRoom == b.room)
        #expect(CourseLivePresentation(course: first, now: now).note == "下节去 B202")
        #expect(merged.first(where: { $0.isTeaching == true })?.nextRoom == c.room)
        #expect(merged.last?.nextTitle == nil && merged.last?.nextRoom == nil)
        let agenda = SmartAgenda.select(courses: merged, exams: [], tasks: [], milestones: [], now: now,
                                         leadMinutes: 10, options: .defaults(forLockScreen: false))
        #expect(agenda.primary?.detail == "A101 · 下节去 B202")

        // 系统通知合并两个身份时不经过实时活动的筛选。
        let reminders = alerts([c, b, a], now: now)
        #expect(reminders.map(\.body) == ["下一节：授课B · B202", "下一节：上课C · C303", "本次课程已结束"])
        let url = try #require(reminders.first?.destination)
        #expect(CourseDeepLink.target(url) == .init(courseID: a.courseID, termID: a.termID, occurrenceID: a.id))
        #expect(CourseLivePresentation(course: a, now: now).note == "下节去 C303")
        #expect(alerts([a, c], now: now).first?.body == "下一节：上课C · C303")
    }

    @Test func mutingNextLessonRedactsThePreviousAlertWithoutSkippingAheadOrChangingLiveActivities() throws {
        let now = at(8, 15)
        for teaching in [false, true] {
            var a = lesson("A", "A101", at(8), at(9), teaching: teaching)
            var b = lesson("B", "B202", at(9), at(10), teaching: !teaching)
            let c = lesson("C", "C303", at(11), at(12), teaching: teaching)
            a.nextTitle = c.title
            a.nextRoom = c.room
            let original = try #require(alerts([a, b, c], now: now).first)
            #expect(original.body.contains(b.title) && original.body.contains(b.room))
            b.remindersEnabled = false
            let reminders = alerts([c, b, a], now: now)
            #expect(reminders.map(\.id) == [a.occurrenceKey.identifier + ".end", c.occurrenceKey.identifier + ".end"])
            let redacted = try #require(reminders.first)
            #expect(redacted.body == "本次课程已结束")
            #expect(redacted.destination == original.destination)
            let changes = ReminderChanges(pending: [original.id: original], desired: [redacted])
            #expect(changes.additions == [redacted])
            let live = CourseLivePlan.combining(current: [a, c], other: [b], now: now)
            #expect(live.first?.nextTitle == b.title && live.first?.nextRoom == b.room)
        }
    }

    @Test func mutedSameRoleLessonCannotLeakThroughCachedHandoff() {
        var a = lesson("A", "A101", at(8), at(9))
        var b = lesson("B", "B202", at(9), at(10))
        a.nextTitle = b.title
        a.nextRoom = b.room
        b.remindersEnabled = false
        let reminders = alerts([a, b], now: at(8), endLead: 5)
        #expect(reminders.map(\.body) == ["本次课程即将结束"])
    }

    @Test func staleHandoffCannotPointToAnOverlappingLessonOrTomorrow() throws {
        var a = lesson("A", "A101", at(8), at(9))
        a.nextTitle = "旧课"
        a.nextRoom = "旧教室"
        let overlap = lesson("B", "B202", at(8, 30), at(9, 30), teaching: true)
        let tomorrow = lesson("C", "C303", at(8, days: 1), at(9, days: 1))
        let merged = CourseLivePlan.combining(current: [a, tomorrow], other: [overlap], now: at(8))
        let first = try #require(merged.first)
        #expect(first.nextTitle == nil && first.nextRoom == nil)
        #expect(alerts([a, tomorrow, overlap], now: at(8)).first?.body == "本次课程已结束")
    }

    @Test func longerSimultaneousLessonTakesOverFromTheSameListAtTheBoundary() {
        for teaching in [false, true] {
            let short = lesson("z", "A101", at(8), at(9), teaching: teaching)
            let long = lesson("a", "B202", at(8), at(10), teaching: !teaching)
            let items = CourseLivePlan.combining(current: [short], other: [long], now: at(7, 55))
            let first = CourseLivePlan.schedule(items: items, now: at(8, 59), lead: 10)
            #expect(first.map(\.course) == [short])
            #expect(CourseLivePlan.nextBoundary(plan: first, activityEnds: [], now: at(8, 59)) == short.end)
            let next = CourseLivePlan.schedule(items: items, now: short.end, lead: 10)
            #expect(next.map(\.course) == [long])
            #expect(CourseLivePlan.schedule(items: items, now: long.end, lead: 10).isEmpty)
            #expect(alerts([short, long], now: at(8)).count == 2)
        }
    }

    @Test func focusUsesTheSameCourseOrderOnBothSidesOfThePreparationWindow() {
        let a = lesson("z", "A101", at(14), at(15))
        let b = lesson("a", "B202", at(14), at(15), teaching: true)
        for time in [at(13, 29), at(13, 30), at(14)] {
            let day = InkDay(now: time, day: time, courses: [a, b], tasks: [], exams: [], leadMinutes: 10)
            #expect(day.focus == .course(b))
            #expect(day.remaining == [.course(a)])
        }
    }

    @Test func firstEndBoundaryFreesASlotForTheFifthLesson() {
        let lessons = (0..<5).map { lesson("课\($0)", "A101", at(8 + 2 * $0), at(9 + 2 * $0)) }
        let first = CourseLivePlan.schedule(items: lessons, now: at(8), lead: 10)
        #expect(first.map(\.course) == Array(lessons.prefix(4)))
        #expect(CourseLivePlan.nextBoundary(plan: first, activityEnds: [], now: at(8)) == at(9))
        let refilled = CourseLivePlan.schedule(items: lessons, now: at(9), lead: 10)
        #expect(refilled.map(\.course) == Array(lessons.suffix(4)))
    }

    @Test func shortLessonsAnnounceTheActualEndInBothRoles() throws {
        for teaching in [false, true] {
            let item = lesson("A", "A101", at(10), at(10, 3), teaching: teaching)
            for lead in [3, 5] {
                let reminder = try #require(alerts([item], now: at(9), endLead: lead).first)
                #expect(reminder.date == item.end)
                #expect(reminder.title == (teaching ? "授课结束 · 授课A" : "下课了 · 上课A"))
                #expect(reminder.body == "本次课程已结束")
            }
            #expect(alerts([item], now: at(9), endLead: 1).first?.date == at(10, 2))
        }
    }

    @Test func dayAndWidgetMoveTheSameTaskToOverdueAtItsDeadline() {
        let task = AgendaTask(id: "h", courseID: "A", courseTitle: "英语", title: "交作业", due: at(11))
        for time in [at(10, 59), at(11), at(11, 1)] {
            let day = InkDay(now: time, day: time, courses: [], tasks: [task], exams: [], leadMinutes: 10)
            let widget = SmartAgenda.select(courses: [], exams: [], tasks: [task], milestones: [], now: time,
                                             leadMinutes: 10, options: .defaults(forLockScreen: false))
            #expect(day.overdueCount == widget.overdueCount)
            #expect(day.overdueCount == (time < task.due ? 0 : 1))
            #expect(day.focus == (time < task.due ? .task(task) : nil))
            #expect((widget.primary == nil) == (time >= task.due))
        }
    }

    @Test func distantClassRemainsAFallbackBehindTodaysExamAndAssignment() throws {
        let exam = try #require(ExamSession(exam: Exam(courseTitle: "补考", date: at(10), startTime: "10:00",
                                                      endTime: "12:00"), termID: "a"))
        let task = AgendaTask(id: "h", courseID: "A", courseTitle: "英语", title: "交作业", due: at(11))
        for days in [1, 30] {
            let later = lesson("A", "A101", at(8, days: days), at(9, days: days))
            let card = SmartAgenda.select(courses: [later], exams: [exam], tasks: [task], milestones: [],
                                           now: at(8), leadMinutes: 10, options: .defaults(forLockScreen: false))
            #expect(card.primary?.kind == .exam && card.secondary?.kind == .task)
            let after = SmartAgenda.select(courses: [later], exams: [exam], tasks: [task], milestones: [],
                                            now: at(12), leadMinutes: 10, options: .defaults(forLockScreen: false))
            #expect(after.primary?.title == later.title)
        }
    }

    @Test func anniversaryUsesTheUpcomingDateForPriorityAndTheOriginalDateForElapsedDays() {
        let event = Milestone(title: "相遇", date: at(8, days: -365), direction: .countUp,
                              category: .relationship, pinned: true, repeatsAnnually: true)
        func card(_ days: Int) -> SmartAgendaSelection {
            SmartAgenda.select(courses: [], exams: [], tasks: [], milestones: [event], now: at(8, days: days),
                               leadMinutes: 10, options: .defaults(forLockScreen: false))
        }
        #expect(card(-4).primary == nil)
        #expect(card(-2).primary?.detail == "距 1 周年还有 2 天")
        let today = card(0).primary
        #expect(today?.urgency == .happening)
        #expect(today?.detail == "今天是 1 周年")
        #expect(today?.statusWithQuantity == "一起走过 365 天")
        let after = card(1)
        #expect(after.primary == nil && after.secondary?.statusWithQuantity == "一起走过 366 天")
    }
}
