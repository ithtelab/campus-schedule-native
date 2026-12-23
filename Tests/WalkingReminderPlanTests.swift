import Foundation
import Testing
@testable import ScheduleCore

struct WalkingReminderPlanTests {
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 23) -> Date {
        ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 12, day: day,
                                                        hour: hour, minute: minute))!
    }

    private var first: CourseOccurrence {
        CourseOccurrence(id: "a", courseID: "a", title: "数学", room: "教学楼 A · 301",
                         start: at(8), end: at(9), termID: "student")
    }

    private var second: CourseOccurrence {
        CourseOccurrence(id: "b", courseID: "b", title: "物理", room: "实验楼202",
                         start: at(9, 10), end: at(10), termID: "teacher", isTeaching: true)
    }

    private func plan(_ minutes: Int = 12) -> WalkingReminderPlan {
        WalkingReminderPlan(settings: .init(enabled: true, routes: [
            WalkingRoute(from: "实验楼", to: "教学楼Ａ", minutes: minutes)
        ]))
    }

    private func reminders(_ items: [CourseOccurrence], plan: WalkingReminderPlan = .init(),
                           now: Date? = nil, lead: Int = 5, enabled: Bool = true,
                           history: WalkingDeliveryHistory = .init()) -> [CourseReminder] {
        let date = now ?? at(8, 30)
        let base = NotificationPlan.make(courses: items, now: date, enabled: enabled, lead: lead,
                                         endEnabled: true, endLead: 0, limit: .max)
        let events = plan.applying(to: base, courses: items, now: date)
        let seconds = Double(lead) * 60
        let advances = WalkingDeliveryHistory.advances(from: base, to: events, leadSeconds: seconds)
        return history.remaining(events, advances: advances, leadSeconds: seconds, now: date) { id in
            id.hasSuffix(".start") ? id : nil
        }
    }

    @Test func routeEditingRejectsDuplicateReverseTripsRoomNumbersAndUnknownLocations() throws {
        let settings = plan().settings
        #expect(WalkingSettings().enabled == false)
        let saved = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(WalkingSettings.self, from: saved) == settings)
        let route = try #require(settings.routes.first)
        #expect(route.validationError(in: settings.routes) == nil)
        #expect(WalkingRoute(from: " 教学楼 a ", to: "实验楼").validationError(in: settings.routes) != nil)
        for invalid in ["", "教室待定", "线上", "腾讯会议", "实验楼201", "实验楼 · 201室", "201", "实 验 楼"] {
            #expect(WalkingRoute(from: invalid, to: "实验楼").validationError(in: []) != nil)
        }
        for invalid in [0, -1, 121] {
            #expect(WalkingRoute(from: "A楼", to: "B楼", minutes: invalid).validationError(in: []) != nil)
        }
    }

    @Test func onlyNextStartChangesAndBothRoleHandoffsStillUseTheRightOccurrence() throws {
        var a = first
        a.nextTitle = "旧课"
        a.nextRoom = "旧教室"
        let courses = [second, a]
        let original = reminders(courses)
        let alerts = reminders(courses, plan: plan())
        #expect(alerts.count == original.count)
        #expect(alerts.filter { $0.id.hasSuffix(".end") } == original.filter { $0.id.hasSuffix(".end") })
        #expect(alerts.first(where: { $0.id == a.occurrenceKey.identifier + ".end" })?.body == "下一节：物理 · 实验楼202")
        let start = try #require(alerts.first)
        #expect(start.id == second.occurrenceKey.identifier + ".start")
        #expect(start.date == at(8, 58))
        #expect(start.body == "08:58（下课前 2 分钟） 从教学楼 A · 301出发去实验楼202，步行约 12 分钟。")
        #expect(start.title == "即将授课 · 物理")
        let url = try #require(start.destination)
        #expect(CourseDeepLink.target(url) == .init(courseID: "b", termID: "teacher", occurrenceID: "b"))
    }

    @Test func fiveMinutesToSpareIsTheBoundaryAndAnEarlierLeadIsRespected() throws {
        let items = [first, second]
        #expect(reminders(items, plan: plan(4)) == reminders(items))
        let alerts = reminders(items, plan: plan(5), lead: 15)
        let start = try #require(alerts.first)
        #expect(start.date == at(8, 55))
        #expect(start.body.contains("09:05") && !start.body.contains("下课前"))
        let equal = reminders(items, plan: plan(10))
        #expect(equal.first(where: { $0.id.hasSuffix(".start") })?.date == at(9))
    }

    @Test func impossibleTransfersAndLateOptInDoNotAskForAPastDeparture() throws {
        let items = [first, second]
        let impossible = reminders(items, plan: plan(90))
        let start = try #require(impossible.first(where: { $0.id.hasSuffix(".start") }))
        #expect(start.date == first.end)
        #expect(start.body.contains("09:00 下课后") && start.body.contains("预计晚 80 分钟到"))

        let now = at(9, 1)
        let original = reminders(items, now: now)
        let pending = try #require(original.first)
        #expect(pending.date == at(9, 5))
        #expect(plan().applying(to: original, courses: items, now: now) == original)
        #expect(reminders(items, plan: plan(8), now: now).first?.date == at(9, 2))
    }

    @Test func sentEarlyReminderIsNotRecreatedAfterDisablingShorteningOrClearingNotifications() throws {
        let items = [first, second]
        let base = reminders(items)
        let proposed = reminders(items, plan: plan())
        let candidates = WalkingDeliveryHistory.advances(from: base, to: proposed, leadSeconds: 300)
        let id = second.occurrenceKey.identifier + ".start"
        let entry = try #require(candidates[id])
        #expect(candidates.count == 1 && entry.fireDate == at(8, 58) && entry.lessonStart == second.start)
        var history = WalkingDeliveryHistory()
        history.update(id, scheduled: entry)
        let persisted = try JSONEncoder().encode(history)
        let raw = String(decoding: persisted, as: UTF8.self)
        #expect(!raw.contains(first.room) && !raw.contains(second.room) && !raw.contains(second.title))
        var restored = try JSONDecoder().decode(WalkingDeliveryHistory.self, from: persisted)
        for date in [at(8, 58), at(8, 59), at(9, 1), at(9, 4), at(9, 5)] {
            restored.refresh(now: date, pendingIDs: [], pending: [:], delivered: [:])
            for setting in [WalkingReminderPlan(), plan(4), plan(9), plan(12)] {
                let events = reminders(items, plan: setting, now: date, history: restored)
                #expect(!events.contains { $0.id == id })
                #expect(events.contains { $0.id == second.occurrenceKey.identifier + ".end" })
            }
        }
        restored.refresh(now: second.start, pendingIDs: [], pending: [:], delivered: [:])
        #expect(restored.entries.isEmpty)
    }

    @Test func missingAuthorizationFailedEnqueueOrEarlyCancellationKeepsTheRegularStart() throws {
        let items = [first, second]
        let id = second.occurrenceKey.identifier + ".start"
        let entry = WalkingDeliveryHistory.Entry(fireDate: at(8, 58), lessonStart: second.start)
        var history = WalkingDeliveryHistory()
        let now = at(9, 1)
        // 没获得授权、排程额度不够、提交失败都不会留下成功记录。
        history.refresh(now: now, pendingIDs: [], pending: [:], delivered: [:])
        let original = reminders(items, now: now)
        #expect(reminders(items, plan: plan(), now: now, history: history) == original)
        #expect(original.first?.date == at(9, 5))
        // 在提前触发前关闭路线，系统把它替换为普通提醒。
        history.refresh(now: at(8, 50), pendingIDs: [id], pending: [id: entry], delivered: [:])
        #expect(reminders(items, now: at(8, 50), history: history).contains { $0.id == id })
        history.update(id, scheduled: nil)
        history.refresh(now: now, pendingIDs: [id], pending: [:], delivered: [:])
        #expect(reminders(items, plan: plan(), now: now, history: history) == original)
        // 尚未到点即被系统移出队列的请求也不能误算为送达。
        history.update(id, scheduled: entry)
        history.refresh(now: at(8, 57), pendingIDs: [], pending: [:], delivered: [:])
        #expect(history.entries.isEmpty)
    }

    @Test func deliveredMetadataRecoversAfterRestartAndAllowsARealReschedule() throws {
        let id = second.occurrenceKey.identifier + ".start"
        let entry = WalkingDeliveryHistory.Entry(fireDate: at(8, 58), lessonStart: second.start)
        var history = WalkingDeliveryHistory()
        let now = at(8, 59)
        history.refresh(now: now, pendingIDs: [], pending: [:], delivered: [id: entry])
        #expect(!reminders([second], now: now, history: history).contains { $0.id == id })
        var changed = second
        changed.start = at(9, 30)
        let rescheduled = try #require(reminders([changed], now: now, history: history).first)
        #expect(rescheduled.id == id && rescheduled.date == at(9, 25))
        let newer = WalkingDeliveryHistory.Entry(fireDate: at(9, 15), lessonStart: changed.start)
        history.refresh(now: now, pendingIDs: [id], pending: [id: newer], delivered: [id: entry])
        #expect(history.entries[id] == newer)
    }

    @Test func eitherCourseSwitchOrGlobalSwitchDisablesDirectionsAndKeepsOtherReminders() {
        let items = [first, second]
        var disabled = plan()
        disabled.settings.enabled = false
        #expect(reminders(items, plan: disabled) == reminders(items))
        #expect(reminders(items, plan: plan(), enabled: false) == reminders(items, enabled: false))
        for index in items.indices {
            var muted = items
            muted[index].remindersEnabled = false
            #expect(reminders(muted, plan: plan()) == reminders(muted))
        }
        let pending = Dictionary(uniqueKeysWithValues: reminders(items, plan: plan()).map { ($0.id, $0) })
        let changes = ReminderChanges(pending: pending, desired: reminders(items, plan: disabled))
        #expect(changes.obsolete.isEmpty && changes.additions.count == 1)
        #expect(changes.additions.first?.body == second.room && changes.additions.first?.date == at(9, 5))
    }

    @Test func noGuessingAcrossRoomsUnknownVenuesRemoteLessonsOrAnInterveningClass() {
        for room in ["教学楼 A · 302", "教学楼Ａ303", "实验楼东区202", "其他楼202", "", "地点待定",
                     "实验楼 待确认", "网课", "线上教学", "腾讯会议", "https://example.com"] {
            var b = second
            b.room = room
            #expect(reminders([first, b], plan: plan()) == reminders([first, b]))
        }
        var online = second
        online.title = "大学物理（线上）"
        #expect(reminders([first, online], plan: plan()) == reminders([first, online]))
        for start in [at(8, 50), at(9, 1), at(9, 10)] {
            var other = first
            other.id = "other"
            other.start = start
            other.end = start.addingTimeInterval(300)
            other.remindersEnabled = false
            let items = [first, other, second]
            #expect(reminders(items, plan: plan()) == reminders(items))
        }
        var a = first, b = second
        a.end = at(23, 55)
        b.start = at(0, 5, day: 24)
        b.end = at(1, day: 24)
        #expect(reminders([a, b], plan: plan()) == reminders([a, b]))
    }

    @Test func campusComesFromCurrentRoomOrTermScopedTeachingAssignment() throws {
        let route = WalkingRoute(from: "东校区", to: "西校区", minutes: 20)
        let walking = WalkingReminderPlan(campuses: ["student": ["b": "东校区"], "teacher": ["b": "西校区"]],
                                          settings: .init(enabled: true, routes: [route]))
        var a = first, b = second
        a.room = "东校区 · 教学楼 A · 301"
        b.room = "101"
        let start = try #require(reminders([a, b], plan: walking).first)
        #expect(start.date == at(8, 50))
        #expect(start.body.contains("东校区") && start.body.contains("西校区 101"))
        for room in ["", "地点待定", "腾讯会议", "东校区 · 图书馆"] {
            b.room = room
            #expect(reminders([a, b], plan: walking) == reminders([a, b]))
        }
        b.wasRescheduled = true
        b.originalRoom = "101"
        b.room = "实验楼202"
        #expect(reminders([a, b], plan: walking) == reminders([a, b]))
        b.room = "西校区 · 实验楼202"
        #expect(reminders([a, b], plan: walking).first?.date == at(8, 50))
    }

    @Test func aCampusAndBuildingRouteWorksBothWaysWithoutMatchingTheSameCampus() throws {
        let route = WalkingRoute(from: "东校区", to: "实验楼", minutes: 15)
        let walking = WalkingReminderPlan(settings: .init(enabled: true, routes: [route]))
        var a = first, b = second
        a.room = "东校区"
        #expect(reminders([a, b], plan: walking).first?.date == at(8, 55))
        b.room = "东校区 · 实验楼202"
        #expect(reminders([a, b], plan: walking) == reminders([a, b]))
        a.room = "实验楼301"
        a.isTeaching = true
        b.room = "东校区"
        let start = try #require(reminders([a, b], plan: walking).first)
        #expect(start.body.contains("授课结束前 5 分钟") && start.body.contains("从实验楼301出发去东校区"))
    }
}
