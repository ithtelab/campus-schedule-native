import Foundation
import CoreGraphics
import Testing
@testable import ScheduleCore

@Suite struct CourseLivePlanTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func course() -> CourseOccurrence { .init(id: "a", courseID: "a", title: "课", room: "A302", start: start, end: start.addingTimeInterval(5700)) }
    @Test func bothRolesUseCurrentRoleOnlyToBreakStartTimeTies() {
        var student = course()
        student.termID = "study"
        var teacher = student
        teacher.termID = "teach"
        teacher.isTeaching = true
        var later = teacher
        later.start = student.end.addingTimeInterval(60)
        later.end = later.start.addingTimeInterval(3600)
        let first = CourseLivePlan.combining(current: [student], other: [later, teacher], now: start)
        #expect(first == [student, later])
        #expect(CourseLivePlan.combining(current: [teacher, later], other: [student], now: start) == [teacher, later])
        #expect(CourseLivePlan.combining(current: [], other: [later, teacher], now: start) == [teacher, later])
        #expect(CourseLivePlan.combining(current: [teacher], other: [student, later], now: student.end) == [later])
        #expect(CourseLivePlan.schedule(items: first, now: start, lead: 10).map(\.course) == [student, later])
    }
    @Test func invalidOrFinishedOccurrenceDoesNotBlockLongerLessonInOtherRole() {
        var current = course()
        let other = current
        current.end = start
        #expect(CourseLivePlan.combining(current: [current], other: [other], now: start.addingTimeInterval(-60)) == [other])
        current.end = start.addingTimeInterval(90)
        #expect(CourseLivePlan.combining(current: [current], other: [other], now: current.end) == [other])
    }

    @Test func activityKeysAndDismissalsStayWithTheRescheduledTerm() {
        var first = course()
        first.termID = "春.1"
        var second = first
        second.termID = "秋:2"
        second.start = first.end.addingTimeInterval(60)
        second.end = second.start.addingTimeInterval(3600)
        second.wasRescheduled = true
        let plan = CourseLivePlan.schedule(items: [second, first], now: start, lead: 10)
        let keys = plan.map { $0.course.occurrenceKey.resolvingTerm(first.termID) }
        #expect(keys == [first.occurrenceKey, second.occurrenceKey])
        #expect(Set(keys).count == 2)
        let stored: Set<String> = [first.occurrenceKey.dismissalID]
        let excluded = CourseLivePlan.scopedDismissals(stored, in: [second, first], fallbackTermID: first.termID)
        #expect(excluded == stored)
        #expect(!excluded.contains(second.occurrenceKey.dismissalID))
        #expect(course().occurrenceKey.resolvingTerm(second.termID) == second.occurrenceKey)
    }
    @Test func legacyDismissalsMigrateOnlyWhenTermIsUnambiguous() {
        var first = course()
        first.termID = "A"
        var second = first
        second.termID = "B"
        let stored: Set<String> = [first.id]
        let unique = CourseLivePlan.scopedDismissals(stored, in: [first], fallbackTermID: second.termID)
        #expect(unique == [first.occurrenceKey.dismissalID])
        #expect(CourseLivePlan.scopedDismissals(stored, in: [first, second], fallbackTermID: first.termID).isEmpty)
        #expect(CourseLivePlan.scopedDismissals(stored, in: [course()], fallbackTermID: nil) == stored)
    }
    @Test func doesNotStartSixHoursEarly() {
        #expect(!CourseLivePlan.canStartManually(course(), now: start.addingTimeInterval(-21600), lead: 10))
    }
    @Test func exactLeadAndEndBoundaries() {
        #expect(!CourseLivePlan.canStartManually(course(), now: start.addingTimeInterval(-601), lead: 10))
        #expect(CourseLivePlan.canStartManually(course(), now: start.addingTimeInterval(-600), lead: 10))
        #expect(CourseLivePlan.canStartManually(course(), now: start, lead: 10))
        #expect(!CourseLivePlan.canStartManually(course(), now: course().end, lead: 10))
    }
    @Test func compactClockHasBoundedWidth() {
        #expect(CourseLivePlan.compactTime(end: course().end).count == 5)
    }
    @Test func teachingRoleSurvivesEveryPhaseWithoutExposingTheOriginalInstructor() {
        var item = course()
        item.isTeaching = true
        item.teacher = "原学期教师"
        item.nextRoom = "C203"
        item.nextTitle = "数学"
        item.wasRescheduled = true
        item.originalRoom = "B205"
        #expect(CourseLivePlan.instructor(item).isEmpty)
        let before = CourseLivePresentation(course: item, now: start.addingTimeInterval(-60))
        let during = CourseLivePresentation(course: item, now: start)
        let after = CourseLivePresentation(course: item, now: item.end)
        let stale = CourseLivePresentation(course: item, now: start, isStale: true)
        #expect(before.timeLabel == "授课")
        #expect(before.headline == "改到 A302")
        #expect(before.compactValue == .room("A302"))
        #expect(during.timeLabel == "授课结束")
        #expect(during.note == "下节去 C203")
        #expect(during.compactValue == .endsAt(ScheduleRules.time(item.end)))
        #expect(after.timeLabel == "授课已结束" && after.compactValue == .ended)
        #expect(stale.timeLabel == "授课待更新" && stale.compactValue == .needsUpdate)
        for display in [before, during, after, stale] {
            #expect(display.isTeaching)
            #expect(display.teacher == nil)
            #expect(display.accessibilitySummary.contains("授课"))
            #expect(!display.accessibilitySummary.contains(item.teacher))
        }
    }
    @Test func earlierActivitySnapshotsKeepStudentLabelsAndInstructor() throws {
        var original = course()
        original.teacher = "任老师"
        let data = try JSONEncoder().encode(original)
        #expect(!String(decoding: data, as: UTF8.self).contains("isTeaching"))
        let restored = try JSONDecoder().decode(CourseOccurrence.self, from: data)
        #expect(restored.isTeaching == nil)
        let before = CourseLivePresentation(course: restored, now: start.addingTimeInterval(-60))
        let during = CourseLivePresentation(course: restored, now: start)
        let after = CourseLivePresentation(course: restored, now: restored.end)
        #expect(!before.isTeaching && before.timeLabel == "上课")
        #expect(before.teacher == original.teacher)
        #expect(during.timeLabel == "下课" && during.accessibilitySummary.contains(original.teacher))
        #expect(after.timeLabel == "已下课" && after.teacher == nil)
        #expect(!after.accessibilitySummary.contains("授课"))
    }
    @Test func scheduleRefreshesAtLeadClassStartAndEnd() {
        let item = course()
        let lead = item.start.addingTimeInterval(-600)
        let before = lead.addingTimeInterval(-60)
        let plan = CourseLivePlan.schedule(items: [item], now: before, lead: 10)
        #expect(CourseLivePlan.nextBoundary(plan: plan, activityEnds: [], now: before) == lead)
        #expect(CourseLivePlan.nextBoundary(plan: plan, activityEnds: [], now: lead) == item.start)
        #expect(CourseLivePlan.nextBoundary(plan: plan, activityEnds: [], now: item.start) == item.end)
        #expect(CourseLivePlan.nextBoundary(plan: plan, activityEnds: [item.end], now: item.end) == nil)
        #expect(CourseLivePlan.nextBoundary(plan: [], activityEnds: [item.end], now: item.start) == item.end)
    }
    @Test func islandUsesFullRoomCodeThenFixedEndAndStopsAtBoundary() {
        let item = course()
        let before = CourseLivePresentation(course: item, now: start.addingTimeInterval(-30))
        #expect(before.phase == .upcoming)
        #expect(before.compactValue == .room("A302"))
        let active = CourseLivePresentation(course: item, now: start)
        #expect(active.phase == .inClass)
        #expect(active.compactValue == .endsAt(ScheduleRules.time(item.end)))
        let ended = CourseLivePresentation(course: item, now: item.end)
        #expect(ended.phase == .ended)
        #expect(ended.compactValue == .ended)
        #expect(ended.note == nil)
        #expect(CourseLivePresentation(course: item, now: item.end, isStale: true).phase == .ended)
        #expect(CourseLivePresentation(course: item, now: item.start, isStale: true).phase == .needsUpdate)
    }
    @Test func longCodeIsNeverTruncatedIntoDifferentRoom() {
        var item = course()
        item.room = "第二教学楼北区 1205"
        let before = CourseLivePresentation(course: item, now: start.addingTimeInterval(-300))
        #expect(before.compactValue == .endsAt(ScheduleRules.time(item.end)))
        #expect(before.detail == item.room)
        item.room = "B · 205"
        #expect(CourseLivePresentation(course: item, now: start.addingTimeInterval(-5)).compactValue == .room("B205"))
        item.room = "B 楼 · 508"
        #expect(CourseLivePresentation(course: item, now: start.addingTimeInterval(-5)).compactValue == .room("B508"))
        item.room = "实验楼 · 508"
        #expect(CourseLivePresentation(course: item, now: start.addingTimeInterval(-5)).compactValue == .endsAt(ScheduleRules.time(item.end)))
        item.room = "   "
        #expect(CourseLivePresentation(course: item, now: start).detail == "地点待确认")
    }
    @Test func changedRoomAndMovingToNextClassAreDistinct() {
        var item = course()
        item.nextTitle = "物理实验"
        item.nextRoom = "C203"
        let before = start.addingTimeInterval(-120)
        let ordinary = CourseLivePresentation(course: item, now: before)
        #expect(ordinary.headline == item.title)
        #expect(ordinary.note == nil)
        #expect(CourseLivePresentation(course: item, now: start).note == "下节去 C203")
        item.originalRoom = "B205"
        #expect(CourseLivePlan.changedFrom(item) == nil)
        item.wasRescheduled = true
        let changed = CourseLivePresentation(course: item, now: before)
        #expect(changed.headline == "改到 A302")
        #expect(changed.detail == item.title)
        #expect(changed.note == "原 B205")
        let ongoing = CourseLivePresentation(course: item, now: start)
        #expect(ongoing.detail == "已改到 A302")
        #expect(ongoing.note == "下节去 C203")
        item.originalRoom = " a · 302 "
        #expect(CourseLivePlan.changedFrom(item) == nil)
        #expect(CourseLivePresentation(course: item, now: before).note == "本次已调整")
        item.originalRoom = "地点待确认"
        #expect(CourseLivePlan.changedFrom(item) == nil)
        item.originalRoom = "A305"
        item.room = "地点待定"
        #expect(CourseLivePlan.changedFrom(item) == nil)
        #expect(CourseLivePresentation(course: item, now: start).note == "下节 物理实验")
    }
    @Test func ignoresInvalidIntervalsForManualAndScheduledActivities() {
        var item = course()
        item.end = item.start
        let before = start.addingTimeInterval(-1)
        #expect(!CourseLivePlan.canStartManually(item, now: before, lead: 10))
        #expect(CourseLivePlan.schedule(items: [item], now: before, lead: 10).isEmpty)
        #expect(CourseLivePresentation(course: item, now: before).phase == .needsUpdate)
    }
    @Test func nextRoomHandoffWaitsForCurrentLessonToEnd() {
        let current = course()
        let next = CourseOccurrence(id: "b", courseID: "b", title: "实验", room: "B205",
                                    start: current.end.addingTimeInterval(120), end: current.end.addingTimeInterval(2820))
        let plan = CourseLivePlan.schedule(items: [next, current], now: current.start, lead: 10)
        #expect(plan.map { $0.course.id } == ["a", "b"])
        #expect(plan.last?.start == current.end)
    }
    @Test func plansThirdClassAndTomorrowWithoutStartingAnOverlap() {
        let calendar = ScheduleRules.calendar
        let today = calendar.startOfDay(for: start)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let hours = [8, 10, 10, 14]
        var items = hours.enumerated().map { index, hour in
            let time = today.addingTimeInterval(Double(hour) * 3600)
            return CourseOccurrence(id: "c\(index)", courseID: "c\(index)", title: "课", room: "A302",
                                    start: time, end: time.addingTimeInterval(3600))
        }
        let nextDay = tomorrow.addingTimeInterval(8 * 3600)
        items.append(.init(id: "tomorrow", courseID: "tomorrow", title: "课", room: "B201",
                           start: nextDay, end: nextDay.addingTimeInterval(3600)))
        let plan = CourseLivePlan.schedule(items: Array(items.reversed()), now: today, lead: 10)
        #expect(plan.map { $0.course.id } == ["c0", "c1", "c3", "tomorrow"])
    }
    @Test func spriteRowsDoNotIncludeNextRowsHands() {
        let rect = CampusSpriteLayout.rect(index: 11, girl: true, width: 887, height: 1774)!
        #expect(rect.maxY <= 1288)
        #expect(CampusSpriteLayout.rect(index: 15, girl: true, width: 887, height: 1774)!.minY >= 1295)
        #expect(CampusSpriteLayout.rect(index: 16, girl: true, width: 887, height: 1774) == nil)
        // The leaning hat and walking toes extend past an equal-width column.
        #expect(CampusSpriteLayout.rect(index: 4, girl: true, width: 887, height: 1774)!.maxX >= 250)
        #expect(CampusSpriteLayout.rect(index: 12, girl: false, width: 887, height: 1774)!.maxX >= 234)
        for girl in [false, true] {
            for index in 0..<16 {
                let scaled = CampusSpriteLayout.rect(index: index, girl: girl, width: 1774, height: 3548)!
                #expect(CGRect(x: 0, y: 0, width: 1774, height: 3548).contains(scaled))
            }
        }
    }
}
