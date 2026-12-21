import Foundation
import Testing
@testable import ScheduleCore

struct AcademicRoomPlanTests {
    private let monday = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
    private let periods = [
        ArchivedPeriod(index: 1, start: "08:00", end: "08:45"),
        ArchivedPeriod(index: 2, start: "08:50", end: "09:35"),
        ArchivedPeriod(index: 3, start: "10:00", end: "10:45"),
        ArchivedPeriod(index: 4, start: "10:50", end: "11:35")
    ]

    private func day(_ week: Int, weekday: Int = 0) -> Date {
        ScheduleRules.calendar.date(byAdding: .day, value: (week - 1) * 7 + weekday, to: monday)!
    }

    private func math(_ room: String = "A302", weeks: Set<Int> = [7, 8, 9]) -> ParsedCourse {
        ParsedCourse(title: "高等数学", teacher: "陈老师", room: room, weekday: 0,
                     startPeriod: 1, endPeriod: 2, weeks: weeks)
    }

    private func source(_ rows: [ParsedCourse: String], student: String = "student-a",
                        term: String = "autumn") -> AcademicVerifiedSource {
        AcademicVerifiedSource(studentTag: student, termTag: term, tasks: rows)
    }

    private func plan(_ after: AcademicVerifiedSource, before: AcademicVerifiedSource? = nil,
                      local: [String: ParsedCourse]? = nil, rooms: [String: [Int: String]] = [:],
                      now: Date? = nil) -> [AcademicRoomChange]? {
        AcademicRoomPlan.changes(before: before ?? source([math(): "math"]), after: after,
                                 local: local ?? ["m": math()], adjustments: rooms,
                                 semesterStart: monday, totalWeeks: 16, periods: periods, now: now ?? monday)
    }

    @Test func aSplitOnlyMovesWeekEightAndSurvivesRegrouping() throws {
        let split = source([math(weeks: [7, 9]): "math", math("B205", weeks: [8]): "math"])
        let expected = AcademicRoomChange(courseID: "m", week: 8, title: "高等数学",
                                          from: "A302", to: "B205", day: day(8))
        #expect(plan(split) == [expected])
        let data = try JSONEncoder().encode(expected)
        #expect(try JSONDecoder().decode(AcademicRoomChange.self, from: data) == expected)
        #expect(plan(split, before: split, rooms: ["m": [8: "B205"]]) == [])
        let merged = source([math(): "math"])
        let reverse = AcademicRoomChange(courseID: "m", week: 8, title: "高等数学",
                                         from: "B205", to: "A302", day: day(8))
        #expect(plan(merged, before: split, rooms: ["m": [8: "B205"]]) == [reverse])
    }

    @Test func noMoveWhenOnlyGroupingOrSpacingChanges() {
        let grouping = source([math(weeks: [7, 8]): "math", math(weeks: [9]): "math"])
        #expect(plan(grouping) == [])
        #expect(plan(source([math("A · 302"): "math"])) == [])
    }

    @Test func embeddedSelectionsReachOnlyTheRequestedWeek() throws {
        func row(_ weeks: String, room: String) -> String {
            #"{"teachingTaskId":"math","kcmc":"高等数学","xm":"陈老师","xqj":1,"jcs":1,"jce":2,"cdmc":"\#(room)","zcd":"\#(weeks)"}"#
        }
        func extract(_ rows: [String]) -> AcademicVerifiedSource? {
            let text = rows.joined(separator: ",")
            let html = #"<script>window.scheduleData={"studentId":"A27","termId":"autumn","courses":[\#(text)]};</script>"#
            let result = AcademicSystemProfile.parsePage(html, totalWeeks: 16)
            return AcademicVerifiedSource.extract(html: html, totalWeeks: 16, numbering: .automatic,
                                                  expected: Set(result.courses), tag: { String($0.reversed()) })
        }
        let original = try #require(extract([row("7-9", room: "A302")]))
        let updated = try #require(extract([row("9", room: "A302"), row("7", room: "A302"), row("8", room: "B205")]))
        #expect(plan(updated, before: original)?.map(\.week) == [8])
    }

    @Test func aFullSeriesMoveNeverTouchesActiveOrPastLessons() throws {
        let incoming = source([math("B205"): "math"])
        let start = try #require(ScheduleRules.date(day: day(8), time: "08:00"))
        #expect(plan(incoming, now: start.addingTimeInterval(-1))?.map(\.week) == [8, 9])
        #expect(plan(incoming, now: start)?.map(\.week) == [9])
        #expect(plan(incoming, now: start.addingTimeInterval(35 * 60))?.map(\.week) == [9])
        #expect(plan(incoming, now: day(10)) == [])
        let again = source([math("C406"): "math"])
        let next = plan(again, before: incoming, rooms: ["m": [9: "B205"]], now: day(9))
        #expect(next == [AcademicRoomChange(courseID: "m", week: 9, title: "高等数学",
                                            from: "B205", to: "C406", day: day(9))])
    }

    @Test func stableOrderUsesWeekdayAndActualPeriodInsteadOfTitlesOrIDs() {
        var afternoon = math(weeks: [8, 9])
        afternoon.startPeriod = 3
        afternoon.endPeriod = 4
        var sunday = math(weeks: [7, 8])
        sunday.weekday = 6
        var movedAfternoon = afternoon
        movedAfternoon.room = "B205"
        var movedSunday = sunday
        movedSunday.room = "C406"
        let initial = source([math(): "math", afternoon: "lab", sunday: "extra"])
        let next = source([movedSunday: "extra", math("A301"): "math", movedAfternoon: "lab"])
        let result = plan(next, before: initial, local: ["a": afternoon, "z": math(), "s": sunday])
        #expect(result?.map(\.courseID) == ["z", "s", "z", "a", "s", "z", "a"])
        #expect(result?.map(\.day) == [day(7), day(7, weekday: 6), day(8), day(8),
                                      day(8, weekday: 6), day(9), day(9)])
    }

    @Test func mismatchOfAnySourceIdentifierRejectsTheWholeBatch() {
        let rows = [math("B205"): "math"]
        #expect(plan(source(rows, student: "student-b")) == nil)
        #expect(plan(source(rows, term: "spring")) == nil)
        #expect(plan(source([math("B205"): "other"])) == nil)
        #expect(plan(source([math("B205"): " "]), before: source([math(): " "])) == nil)
        #expect(plan(source(rows, student: ""), before: source([math(): "math"], student: "")) == nil)
        #expect(plan(source(rows, term: " "), before: source([math(): "math"], term: " ")) == nil)
    }

    @Test func sameNamedCourseCannotStandInForMissingOrAlteredSourceRows() {
        let next = source([math("B205"): "math"])
        var other = math()
        other.weekday = 1
        let both = source([math(): "math", other: "other"])
        let local = ["m": math(), "o": other]
        #expect(plan(next, before: both, local: local) == nil)
        #expect(plan(both, local: local) == nil)
        #expect(plan(source([:])) == nil)
        #expect(plan(source([math("B205", weeks: [7, 9]): "math"])) == nil)
        #expect(plan(source([math("B205", weeks: [7, 8, 10]): "math"])) == nil)
        #expect(plan(source([math("B205", weeks: [7, 9]): "math", math(weeks: [8]): "other"])) == nil)
        var changed = math("B205")
        changed.teacher = "李老师"
        #expect(plan(source([changed: "math"])) == nil)
        changed = math("B205")
        changed.title += " A"
        #expect(plan(source([changed: "math"])) == nil)
        changed = math("B205")
        changed.endPeriod = 3
        #expect(plan(source([changed: "math"])) == nil)
        changed = math("B205")
        changed.weekday = 1
        #expect(plan(source([changed: "math"])) == nil)
    }

    @Test func aStaleOrAmbiguousLocalRecordPreventsEveryMove() {
        let next = source([math("B205"): "math"])
        #expect(plan(next, local: [:]) == nil)
        #expect(plan(next, local: ["a": math(), "b": math()]) == nil)
        #expect(plan(next, local: ["m": math("本机修改")]) == nil)
        #expect(plan(next, local: ["m": math(weeks: [7, 8])]) == nil)
        #expect(plan(next, local: ["m": math(weeks: [7, 8, 9, 10])]) == nil)
        var edited = math()
        edited.teacher = "李老师"
        #expect(plan(next, local: ["m": edited]) == nil)
        #expect(plan(next, rooms: ["m": [8: "本机修改"]]) == nil)
        #expect(plan(next, rooms: ["m": [10: "B205"]]) == nil)
        #expect(plan(next, rooms: ["other": [7: "A302"]]) == nil)
        var personal = math()
        personal.weekday = 2
        personal.teacher = ""
        personal.room = ""
        #expect(plan(next, local: ["m": math(), "p": personal])?.count == 3)
    }

    @Test func ambiguousAndUnknownRoomsAreNeverApplied() {
        for room in ["", " 教室待定 ", "未设置", "地点待确认", "—", "通知待定", "TBD", "A302或B205",
                     "A302、B205", "A302/B205", "A302\nB205", "A302?"] {
            #expect(plan(source([math(room): "math"])) == nil)
        }
        let emptyTeacher = ParsedCourse(title: "数学", room: "A205", weekday: 0, startPeriod: 1, endPeriod: 2, weeks: [8])
        let sourceWithGap = source([emptyTeacher: "math"])
        #expect(plan(sourceWithGap, before: sourceWithGap, local: ["m": emptyTeacher]) == nil)
    }

    @Test func rejectOverlappingRowsEvenWhenTaskIDsDiffer() {
        let repeated = source([math(): "math", math("A405", weeks: [7]): "math"])
        #expect(plan(repeated) == nil)
        var lab = math(weeks: [8])
        lab.title = "实验课"
        lab.startPeriod = 2
        lab.endPeriod = 3
        let colliding = source([math(): "math", lab: "lab"])
        #expect(plan(colliding, before: colliding, local: ["m": math(), "o": lab]) == nil)
    }

    @Test func requireCompleteWeeksAndValidClocksBeforeIndexing() {
        let invalidWeeks: [Set<Int>] = [[], [0], [17], [8, 18]]
        for weeks in invalidWeeks {
            let unverified = source([math(weeks: weeks): "math"])
            #expect(plan(unverified, before: unverified, local: ["m": math(weeks: weeks)]) == nil)
        }
        let before = source([math(): "math"])
        let after = source([math("B205"): "math"])
        func valid(_ times: [ArchivedPeriod], start: Date, weeks: Int = 16) -> Bool {
            AcademicRoomPlan.changes(before: before, after: after, local: ["m": math()], adjustments: [:],
                                     semesterStart: start, totalWeeks: weeks, periods: times, now: monday) != nil
        }
        #expect(!valid([], start: monday))
        #expect(!valid([periods[0]], start: monday))
        #expect(!valid([periods[0], periods[0]], start: monday))
        #expect(!valid([periods[0], ArchivedPeriod(index: 2, start: "08:30", end: "09:30")], start: monday))
        #expect(!valid([periods[0], ArchivedPeriod(index: 2, start: "99:30", end: "11:00")], start: monday))
        #expect(!valid(periods, start: day(1, weekday: 3)))
        #expect(!valid(periods, start: monday, weeks: 0))
        #expect(!valid(periods, start: monday, weeks: 54))
    }
}
