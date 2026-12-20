import Foundation
import Testing
@testable import ScheduleCore

@Suite struct CampusScheduleContextTests {
    let day = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 10, day: 26))!
    func time(_ value: String) -> Date { ScheduleRules.date(day: day, time: value)! }
    func course(_ id: String, _ start: String, _ end: String, _ room: String = "A302") -> CourseOccurrence {
        .init(id: id, courseID: id, title: id, room: room, start: time(start), end: time(end))
    }
    @Test func leadWindowHasExactBoundary() {
        let items = [course("a", "10:00", "11:35")]
        #expect(CampusScheduleContext.make(items: items, now: time("09:49"), leadMinutes: 10).phase == .freeReading)
        #expect(CampusScheduleContext.make(items: items, now: time("09:50"), leadMinutes: 10).phase == .preparing)
        #expect(CampusScheduleContext.make(items: items, now: time("10:00"), leadMinutes: 10).phase == .inClass)
    }
    @Test func classAlwaysUsesSeatedReadingResponse() {
        let context = CampusScheduleContext.make(items: [course("a", "10:00", "11:35")], now: time("10:30"), leadMinutes: 30)
        #expect(context.stableState == .seatedReading)
        #expect(context.response == .turnPage)
    }
    @Test func movingRequiresKnownDifferentRoomAndLeadWindow() {
        let items = [course("a", "08:00", "09:35"), course("b", "10:00", "11:35", "B205")]
        #expect(CampusScheduleContext.make(items: items, now: time("09:41"), leadMinutes: 10).phase == .betweenClasses)
        #expect(CampusScheduleContext.make(items: items, now: time("09:50"), leadMinutes: 10).phase == .moving)
        let sameRoom = [items[0], course("b", "10:00", "11:35", "A302")]
        #expect(CampusScheduleContext.make(items: sameRoom, now: time("09:50"), leadMinutes: 10).phase == .preparing)
    }
    @Test func unknownRoomDoesNotInventMovement() {
        for room in ["地点待定", " 地点待确认 ", " ", "未设置"] {
            let context = CampusScheduleContext.make(items: [course("a", "08:00", "09:35"), course("b", "10:00", "11:35", room)], now: time("09:55"), leadMinutes: 10)
            #expect(context.phase == .preparing)
        }
    }
    @Test func overlappingCoursesUseMostRecentEndForHandoff() {
        let long = course("a", "08:00", "09:55", "A302")
        let short = course("b", "08:30", "09:20", "B205")
        let same = course("c", "10:00", "11:35", "A302")
        let context = CampusScheduleContext.make(items: [short, same, long], now: time("09:55"), leadMinutes: 10)
        #expect(context.phase == .preparing)
        let finished = CampusScheduleContext.make(items: [short, long], now: time("09:55"), leadMinutes: 10)
        #expect(finished.occurrenceID == long.id)
    }
    @Test func simultaneousCoursesFollowWidgetOrder() {
        let first = course("a", "08:00", "09:35")
        let second = course("b", "08:00", "09:35", "B205")
        for moment in ["07:50", "08:00", "09:35"] {
            let context = CampusScheduleContext.make(items: [second, first], now: time(moment), leadMinutes: 10)
            #expect(context.occurrenceID == first.id)
        }
    }
    @Test func currentLessonWinsOverNextLeadWindow() {
        let context = CampusScheduleContext.make(items: [course("a", "10:00", "10:45"), course("b", "10:50", "11:35", "B205")], now: time("10:40"), leadMinutes: 15)
        #expect(context.phase == .inClass)
        #expect(context.occurrenceID == "a")
    }
    @Test func endOfDayAndNoClassesHaveDifferentStates() {
        let finished = CampusScheduleContext.make(items: [course("a", "10:00", "11:35")], now: time("11:35"), leadMinutes: 10)
        #expect(finished.phase == .finished)
        #expect(finished.stableState == .seatedEmpty)
        #expect(CampusScheduleContext.make(items: [], now: time("10:30"), leadMinutes: 10).phase == .freeReading)
    }
}
