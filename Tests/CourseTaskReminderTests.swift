import Foundation
import Testing
@testable import ScheduleCore

struct CourseTaskReminderTests {
    let due = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 10, day: 26, hour: 8, minute: 10))!

    private func plan(_ tasks: [CourseTask], now: Date = .distantPast) -> CourseTaskReminderPlan {
        CourseTaskReminderPlan(tasksByTerm: ["fall": tasks], now: now)
    }

    @Test func legacyTasksDoNotOptIntoNotifications() throws {
        let json = #"{"id":"0CC69E49-9E2F-494C-BAA9-89488B8A9FD4","courseID":"c1","title":"交作业","due":1234,"isCompleted":false}"#
        let legacy = try JSONDecoder().decode(CourseTask.self, from: Data(json.utf8))
        #expect(legacy.reminder == nil)
        #expect(legacy.due != nil)
        #expect(plan([legacy]).upcoming.isEmpty)
    }

    @Test func eachChoiceUsesTheDeadlineAndHonorsTheTriggerBoundary() throws {
        let choices: [(CourseTaskReminder, TimeInterval)] = [
            (.atDeadline, 0), (.tenMinutes, 600), (.thirtyMinutes, 1800),
            (.oneHour, 3600), (.twoHours, 7200), (.oneDay, 86400)
        ]
        #expect(choices.map { $0.0 } == CourseTaskReminder.allCases)
        for (choice, seconds) in choices {
            let task = CourseTask(courseID: "c1", title: " 交报告 ", due: due.addingTimeInterval(0.75), reminder: choice)
            let trigger = due.addingTimeInterval(-seconds)
            let event = try #require(plan([task], now: trigger.addingTimeInterval(-1)).upcoming.first)
            #expect(event.date == trigger)
            #expect(event.title == (choice == .atDeadline ? "待办截止 · 交报告" : "待办提醒 · 交报告"))
            #expect(event.body == "10 月 26 日 08:10 截止")
            #expect(plan([task], now: trigger).upcoming.isEmpty)
            #expect(plan([task], now: due.addingTimeInterval(1)).upcoming.isEmpty)
        }
    }

    @Test func skipsIncompleteDataAndDisabledOrFinishedTasks() {
        let invalid = CourseTask(courseID: "c1", title: "交报告", reminder: .oneDay)
        #expect(!CourseTask.isValid([invalid], courseIDs: ["c1"]))
        let tasks = [
            invalid,
            CourseTask(courseID: "c1", title: "交报告", due: due),
            CourseTask(courseID: "c1", title: "\n ", due: due, reminder: .oneDay),
            CourseTask(courseID: "c1", title: "交报告", due: due, isCompleted: true, reminder: .oneDay),
            CourseTask(courseID: "", title: "交报告", due: due, reminder: .oneDay)
        ]
        #expect(plan(tasks).upcoming.isEmpty)
    }

    @Test func notificationOpensTheCorrectTermsTaskListWhenIDsCollide() throws {
        let task = CourseTask(courseID: "c#1 & 2", title: "交报告", due: due, reminder: .tenMinutes)
        let terms = ["秋季 & 1", "春季 + 2"]
        let events = CourseTaskReminderPlan(tasksByTerm: [terms[0]: [task], terms[1]: [task]], now: .distantPast).upcoming
        #expect(events.count == 2)
        #expect(Set(events.map(\.id)).count == 2)
        #expect(events.map(\.id) == events.map(\.id).sorted())
        let targets = try events.map { event in
            let url = try #require(event.destination)
            return try #require(CourseDeepLink.target(url))
        }
        for term in terms {
            #expect(targets.contains(CourseDeepLink.Target(courseID: task.courseID, termID: term, opensTasks: true)))
        }
    }

    @Test func editsReplaceTheSameRequestAndClearOnlyObsoleteDeliveries() throws {
        let original = CourseTask(courseID: "c1", title: "交报告", due: due, reminder: .oneHour)
        let first = try #require(plan([original]).upcoming.first)
        let pending = [first.id: first]
        #expect(ReminderChanges(pending: pending, desired: plan([original]).upcoming).additions.isEmpty)
        #expect(!plan([original], now: due).shouldClearDelivered(first))
        var moved = original
        moved.due = due.addingTimeInterval(86400)
        var renamed = original
        renamed.title = "交报告修订版"
        var changedLead = original
        changedLead.reminder = .twoHours
        for edited in [moved, renamed, changedLead] {
            let updated = plan([edited])
            let diff = ReminderChanges(pending: pending, desired: updated.upcoming)
            #expect(diff.additions.map(\.id) == [first.id])
            #expect(diff.obsolete.isEmpty)
            #expect(updated.shouldClearDelivered(first))
        }
        var done = original
        done.isCompleted = true
        var disabled = original
        disabled.reminder = nil
        for removed in [plan([]), plan([done]), plan([disabled])] {
            let diff = ReminderChanges(pending: pending, desired: removed.upcoming)
            #expect(diff.obsolete == [first.id])
            #expect(diff.additions.isEmpty)
            #expect(removed.shouldClearDelivered(first))
        }
        var exam = first
        exam.id = "exam.1"
        #expect(!plan([]).shouldClearDelivered(exam))
    }

    @Test func reminderSurvivesArchiveAndCloudNormalization() throws {
        let task = CourseTask(courseID: "c1", title: "交报告", due: due, reminder: .oneHour)
        let term = ArchivedSemester(id: "fall", name: "秋季", startDate: ScheduleRules.calendar.startOfDay(for: due),
            totalWeeks: 20, periods: [.init(index: 1, start: "08:00", end: "08:45")],
            courses: [.init(id: "c1", title: "英语", room: "A", teacher: "陈老师", weekday: 0, startPeriod: 1,
                            endPeriod: 1, color: "blue", weeks: [1])], exceptions: [], courseTasks: [task])
        let encoded = try ScheduleArchive(exportedAt: due, semesters: [term]).encoded()
        let decoded = try ScheduleArchive.decoded(from: CloudSyncPlan.canonicalPayload(encoded))
        #expect(decoded.semesters.first?.courseTasks == [task])
    }
}
