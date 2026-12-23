import Foundation
import Testing
@testable import ScheduleCore

struct MilestoneAnniversaryTests {
    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        MilestoneCounter.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var meeting: Milestone {
        Milestone(title: "相遇", date: day(2025, 12, 23, hour: 23), direction: .countUp,
                  category: .relationship, reminderDaysBefore: 2, repeatsAnnually: true)
    }

    @Test func relationshipKeepsElapsedDaysAcrossTheAnniversary() {
        let item = meeting
        let before = MilestoneCounter.read(item, now: day(2026, 12, 21))
        let on = MilestoneCounter.read(item, now: day(2026, 12, 23, hour: 10))
        let after = MilestoneCounter.read(item, now: day(2026, 12, 24))
        let counts: [Int] = [before.dayCount, on.dayCount, after.dayCount]
        #expect(counts == [363, 365, 366])
        #expect(before.effectiveDate == day(2025, 12, 23))
        #expect(on.state == .past(days: 365))
        #expect(on.anniversary?.date == day(2026, 12, 23))
        #expect(after.anniversary?.date == day(2027, 12, 23))
        #expect(MilestoneFormat.primary(item, reading: on) == "已走过 365 天")
        #expect(MilestoneFormat.counterCaption(item, reading: after) == "一起走过")
        #expect(MilestoneFormat.sentence(item, reading: before) == "相遇，一起走过 363 天，距 1 周年还有 2 天")
        #expect(MilestoneFormat.highlight(item, reading: on) == "今天是 1 周年")
        #expect(MilestoneFormat.sentence(item, reading: after) == "相遇，一起走过 366 天，距 2 周年还有 364 天")
    }

    @Test func reminderUsesTheAnniversaryBeingScheduledEvenAfterNine() {
        let item = meeting
        let before = day(2026, 12, 21, hour: 8)
        #expect(MilestoneCounter.shouldRemind(item, now: before))
        #expect(!MilestoneCounter.shouldRemind(item, now: day(2026, 12, 22)))
        let first = MilestoneReminderPlan.make([item], now: before)
        #expect(first.map(\.date) == [day(2026, 12, 21, hour: 9), day(2026, 12, 23, hour: 9)])
        #expect(first.map(\.body) == ["12 月 23 日是 1 周年。", "今天是 1 周年，一起走过 365 天。"])
        let early = MilestoneReminderPlan.make([item], now: day(2026, 12, 23, hour: 8))
        #expect(early == Array(first.suffix(1)))
        let next = MilestoneReminderPlan.make([item], now: day(2026, 12, 23, hour: 9))
        #expect(next.map(\.date) == [day(2027, 12, 21, hour: 9), day(2027, 12, 23, hour: 9)])
        #expect(next.last?.body == "今天是 2 周年，一起走过 730 天。")
        #expect(next == MilestoneReminderPlan.make([item], now: day(2026, 12, 24)))
    }

    @Test func futureStartIsNeverMovedToAnEarlierYear() {
        var item = meeting
        item.date = day(2028, 2, 29)
        let now = day(2026, 2, 28)
        let reading = MilestoneCounter.read(item, now: now)
        #expect(reading.effectiveDate == item.date)
        #expect(reading.anniversary == nil)
        #expect(MilestoneReminderPlan.make([item], now: now).last?.date == day(2028, 2, 29, hour: 9))
        let start = MilestoneCounter.read(item, now: item.date)
        #expect(start.state == .today)
        #expect(start.anniversary == nil)
        #expect(MilestoneFormat.sentence(item, reading: start) == "相遇从今天开始")
        #expect(MilestoneReminderPlan.make([item], now: item.date).last?.body == "从今天开始累计。")
        let afterStart = MilestoneReminderPlan.make([item], now: day(2028, 2, 29, hour: 10))
        #expect(afterStart.last?.date == day(2029, 2, 28, hour: 9))
        #expect(afterStart.last?.body == "今天是 1 周年，一起走过 365 天。")
    }

    @Test func leapDayCountUpFallsBackAndReturnsToTheOriginalDay() {
        let item = Milestone(title: "入学", date: day(2024, 2, 29), direction: .countUp,
                             category: .enrollment, reminderDaysBefore: 1, repeatsAnnually: true)
        let first = MilestoneCounter.read(item, now: day(2025, 2, 28))
        #expect(first.anniversary?.years == 1)
        #expect(first.anniversary?.daysUntil == 0)
        #expect(MilestoneFormat.sentence(item, reading: first) == "入学，已累计 365 天，今天是 1 周年")
        let eve = day(2028, 2, 28)
        #expect(MilestoneCounter.shouldRemind(item, now: eve))
        let fourth = MilestoneCounter.read(item, now: eve)
        #expect(fourth.state == .past(days: 1460))
        #expect(fourth.anniversary?.daysUntil == 1)
        #expect(MilestoneFormat.highlight(item, reading: fourth) == "距 4 周年还有 1 天")
        let alerts = MilestoneReminderPlan.make([item], now: eve)
        #expect(alerts.last?.date == day(2028, 2, 29, hour: 9))
        #expect(alerts.last?.body == "今天是 4 周年，已累计 1461 天。")
    }

    @Test func crossingLeapYearDoesNotConfuseDay365WithTheAnniversary() {
        var item = meeting
        item.date = day(2023, 3, 1)
        let eve = MilestoneCounter.read(item, now: day(2024, 2, 29))
        #expect(eve.dayCount == 365)
        #expect(MilestoneFormat.highlight(item, reading: eve) == "距 1 周年还有 1 天")
        let first = MilestoneCounter.read(item, now: day(2024, 3, 1))
        #expect(first.dayCount == 366)
        #expect(MilestoneFormat.highlight(item, reading: first) == "今天是 1 周年")
    }

    @Test func repeatIgnoresSingleUseArchiveAndSortsByNextAnniversary() {
        var item = meeting
        item.expiry = .archive
        let now = day(2026, 12, 22)
        let other = Milestone(title: "考试", date: day(2026, 12, 24))
        let reading = MilestoneCounter.read(item, now: now)
        #expect(!reading.isHidden(expiry: item.expiry))
        #expect(MilestoneCounter.sorted([other, item], now: now).first?.id == item.id)
        item.repeatsAnnually = false
        let single = MilestoneCounter.read(item, now: now)
        #expect(single.state == reading.state)
        #expect(single.isHidden(expiry: item.expiry))
        #expect(MilestoneReminderPlan.make([item], now: now).isEmpty)
    }
}
