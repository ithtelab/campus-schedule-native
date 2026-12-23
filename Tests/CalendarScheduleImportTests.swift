import Foundation
import Testing
@testable import ScheduleCore

struct CalendarScheduleImportTests {
    private let calendar = ScheduleRules.calendar
    private let periods: [CalendarScheduleImport.Period] = [
        ("08:00", "08:45"), ("08:50", "09:35"), ("10:00", "10:45")
    ]
    private var monday: Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
    }

    private func body(_ title: String, day: String = "20260907", extra: String = "") -> String {
        "SUMMARY:\(title)\nDTSTART:\(day)T080000\nDTEND:\(day)T093500\n\(extra)"
    }

    private func file(_ events: [String], header: String = "") -> String {
        let items = events.map { "BEGIN:VEVENT\n\($0)\nEND:VEVENT" }.joined(separator: "\n")
        return "BEGIN:VCALENDAR\nVERSION:2.0\n\(header)\n\(items)\nEND:VCALENDAR"
    }

    private func parse(_ text: String, weeks: Int = 8) -> ParseOutcome {
        CalendarScheduleImport.parse(text, semesterStart: monday, totalWeeks: weeks,
                                     periods: periods, calendar: calendar)
    }

    @Test func exportedCalendarRoundTripsEscapesFoldingAndLocationsButSkipsExams() {
        let title = "人文,设计;A\\B\n" + String(repeating: "专题", count: 15)
        let room = "东楼;2,实验室\\1"
        func event(_ id: String, _ name: String, _ day: Int) -> CalendarExport.Event {
            let start = monday.addingTimeInterval(Double(day * 24 + 8) * 3600)
            return .init(id: id, title: name, location: room, start: start, end: start.addingTimeInterval(95 * 60))
        }
        let events = [event("course:t:c1", title, 0), event("course:t:c2", title, 14),
                      event("exam:t:e1", "物理", 1), event("test", "考试 · 设计基础", 7)]
        let text = String(decoding: CalendarExport.data(events: events, includeLocations: true), as: UTF8.self)
        #expect(text.contains("\r\n "))
        let result = parse(text)
        #expect(result.courses == [ParsedCourse(title: title, room: room, weekday: 0, startPeriod: 1,
                                                endPeriod: 2, weeks: [1, 3])])
        #expect(result.warnings.contains { $0.contains("2 项") && $0.contains("考试") })
        let hidden = CalendarExport.data(events: [events[0]], includeLocations: false)
        let withoutRoom = parse(String(decoding: hidden, as: UTF8.self))
        #expect(withoutRoom.courses.first?.room == "")
        #expect(withoutRoom.warnings.isEmpty)
    }

    @Test func caseInsensitiveFileAndQuotedParametersDoNotImportAlarmOrDescription() {
        let source = """
        begin:vcalendar
        begin:vevent
        summary;LANGUAGE=zh-CN;ALTREP="https://invalid.example/a;b":实验设计
        \t基础
        dtstart;tzid="Asia/Shanghai":20260913T085000
        dtend;tzid="Asia/Shanghai":20260913T093500
        LOCATION:工科楼:201
        DESCRIPTION:无关的个人记录
        BEGIN:VALARM
        SUMMARY:闹钟
        TRIGGER:-PT15M
        END:VALARM
        end:vevent
        end:vcalendar
        """
        let text = "\u{FEFF} \n" + source
        #expect(CalendarScheduleImport.recognizes(text))
        #expect(!CalendarScheduleImport.recognizes("笔记\nBEGIN:VCALENDAR"))
        #expect(!CalendarScheduleImport.recognizes("BEGIN:VCALENDAR2"))
        let result = parse(text)
        #expect(result.courses == [ParsedCourse(title: "实验设计基础", room: "工科楼:201", weekday: 6,
                                                startPeriod: 2, endPeriod: 2, weeks: [1])])
        #expect(result.warnings.isEmpty)
    }

    @Test func countPrecedesExclusionsAndTermClipping() {
        let repeatDates = """
        RRULE:FREQ=WEEKLY;COUNT=8;BYDAY=WE,MO
        EXDATE;TZID=Asia/Shanghai:20260909T080000,20260914T080000
        EXDATE:20260921T000000Z
        """
        let result = parse(file([body("数学", day: "20260831", extra: repeatDates)]))
        #expect(result.courses.map(\.weekday) == [0, 2])
        #expect(result.courses.first?.weeks == [1])
        #expect(result.courses.last?.weeks == [2, 3])
        #expect(result.warnings.contains { $0.contains("超出本学期") })
    }

    @Test func weekStartAndIntervalKeepTheFirstPartialWeek() {
        let rule = "RRULE:FREQ=WEEKLY;INTERVAL=2;WKST=SU;BYDAY=MO,SU;COUNT=4"
        let result = parse(file([body("工程制图", extra: rule)]))
        #expect(result.courses.map(\.weekday) == [0, 6])
        #expect(result.courses.first?.weeks == [1, 3])
        #expect(result.courses.last?.weeks == [2, 4])
        #expect(result.warnings.isEmpty)
    }

    @Test func untilIsInclusiveAndUnboundedRulesStayInsideTheTerm() {
        let result = parse(file([
            body("统计", extra: "RRULE:FREQ=WEEKLY;UNTIL=20260921T000000Z"),
            body("电路", extra: "RRULE:FREQ=WEEKLY;UNTIL=20260921T075959"),
            body("英语", extra: "RRULE:FREQ=WEEKLY;UNTIL=20260921\nEXDATE;VALUE=DATE:20260914"),
            body("体育", day: "20260914", extra: "RRULE:FREQ=WEEKLY")
        ]), weeks: 4)
        #expect(result.courses.map(\.weeks) == [Set([1, 2, 3]), [1, 2], [1, 3], [2, 3, 4]])
        #expect(result.warnings.contains { $0.contains("超出本学期") })
    }

    @Test func sourceTimeZoneDeterminesRecurrencesAndSchoolZoneDeterminesPeriods() {
        // 纽约周日晚的课程在上海是周一。冬令时开始后，上海上课时间晚一小时。
        let text = file(["""
        SUMMARY:国际交流
        DTSTART;TZID=America/New_York:20260906T200000
        DTEND;TZID=America/New_York:20260906T204500
        RRULE:FREQ=WEEKLY;BYDAY=SU;COUNT=10
        """], header: "X-WR-TIMEZONE:Asia/Shanghai")
        let result = CalendarScheduleImport.parse(text, semesterStart: monday, totalWeeks: 10,
                                                   periods: [("08:00", "08:45"), ("09:00", "09:45")])
        #expect(result.courses.map(\.weekday) == [0, 0])
        #expect(result.courses.map(\.startPeriod) == [1, 2])
        #expect(result.courses.first?.weeks == Set(1...8))
        #expect(result.courses.last?.weeks == [9, 10])
        #expect(result.warnings.isEmpty)
        let unmatched = parse(text, weeks: 10)
        #expect(unmatched.courses.isEmpty)
        #expect(unmatched.warnings.first?.contains("09:00") == true)
    }

    @Test func floatingTimesUseTheCalendarZoneWhenPresentAndHonorCustomSchoolCalendar() {
        let source = file(["SUMMARY:讲座\nDTSTART:20260907T000000\nDTEND:20260907T013500"],
                          header: "X-WR-TIMEZONE:UTC")
        #expect(parse(source).courses.first?.weeks == [1])
        // 09:45 与作息的 09:35 不对齐，不能擅自把活动缩短十分钟。
        let unmatched = parse(source.replacingOccurrences(of: "T013500", with: "T014500"))
        #expect(unmatched.courses.isEmpty)
        #expect(!unmatched.warnings.isEmpty)
        var utc = calendar
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = utc.date(from: DateComponents(year: 2026, month: 9, day: 7))!
        let custom = CalendarScheduleImport.parse(source, semesterStart: day, totalWeeks: 8,
                                                  periods: [("00:00", "01:35")], calendar: utc)
        #expect(custom.courses.first?.weekday == 0)
        #expect(custom.courses.first?.endPeriod == 1)
    }

    @Test func repeatedSingleEventsMergeByRoomAndStillReachConflictReview() {
        let first = body("数学", extra: "LOCATION:A101")
        let source = file([first, first, body("数学", day: "20260914", extra: "LOCATION:B202"),
                           body("数学", day: "20260921", extra: "LOCATION:A101"), body("化学")])
        let result = parse(source)
        #expect(result.courses.map(\.room) == ["A101", "B202", ""])
        #expect(result.courses.first?.weeks == [1, 3])
        let plan = ImportPlanner.plan(result, existing: [], totalWeeks: 8, periodCount: periods.count)
        #expect(plan.courses.count == 3)
        #expect(plan.conflicts.count == 1)
        #expect(plan.conflicts.first?.fromSameImport == true)
    }

    @Test func mismatchReportsExactClockAndNeverRoundsSecondsOrCrossesMidnight() {
        let result = parse(file([
            "SUMMARY:物理\nDTSTART:20260907T080001\nDTEND:20260907T093500",
            "SUMMARY:经济\nDTSTART:20260907T100000\nDTEND:20260908T084500",
            "SUMMARY:化学\nDTSTART:20260907T080000\nDTEND:20260907T093400",
            body("英语")
        ]))
        #expect(result.courses.map(\.title) == ["英语"])
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.contains("3 项") == true)
        #expect(result.warnings.first?.contains("08:00:01") == true)
        #expect(result.warnings.first?.contains("学期与作息") == true)
    }

    @Test func invalidAndNonCourseEventsNeverBecomeWholeTermCourses() {
        let result = parse(file([
            body("班级会议"), body("线代", extra: "STATUS:CANCELLED"), body("物理", extra: "STATUS:TENTATIVE"),
            body("大学英语", extra: "CATEGORIES:EXAM"), "DTSTART;VALUE=DATE:20260907\nSUMMARY:全天活动",
            body("已排除", extra: "RRULE:FREQ=WEEKLY;COUNT=1\nEXDATE:20260907T080000"),
            body("学期前", day: "20260906"), body("学期后", day: "20261102"), body(""),
            "SUMMARY:缺少结束时间\nDTSTART:20260907T080000", body("错误日期", day: "20260931"),
            body("逆序").replacingOccurrences(of: "T093500", with: "T070000"),
            body("未知时区").replacingOccurrences(of: "DTSTART:", with: "DTSTART;TZID=No/Such_Zone:")
        ]))
        #expect(result.courses.isEmpty)
        for detail in ["考试", "排除日期", "课程名称", "起止时间", "时区"] {
            #expect(result.warnings.contains { $0.contains(detail) })
        }
    }

    @Test func unsupportedRecurrenceAndChangedSeriesCannotLeakTheMasterOrFirstDate() {
        let invalid = ["FREQ=MONTHLY", "FREQ=WEEKLY;BYMONTH=9", "FREQ=WEEKLY;BYDAY=TU",
                       "FREQ=WEEKLY;COUNT=0", "FREQ=WEEKLY;INTERVAL=\(Int.max)",
                       "FREQ=WEEKLY;COUNT=2;UNTIL=20260921", "FREQ=WEEKLY;BYDAY=MO,MO",
                       "FREQ=WEEKLY;COUNT=1;COUNT=2", "FREQ=WEEKLY;BYDAY=1MO"]
        var events = invalid.map { body("规则有误", extra: "RRULE:\($0)") }
        events.append(body("改课", extra: "UID:series\nRRULE:FREQ=WEEKLY;COUNT=2"))
        events.append("UID:series\nRECURRENCE-ID:20260914T080000\nSTATUS:CANCELLED")
        events.append(body("额外课次", extra: "RDATE:20260908T080000"))
        events.append(body("正常课程", extra: "UID:other"))
        let result = parse(file(events))
        #expect(result.courses.map(\.title) == ["正常课程"])
        #expect(result.warnings.contains { $0.contains("重复") })
    }

    @Test func corruptOrOversizedFilesFailWithoutAPartialPreview() {
        let valid = file([body("数学")])
        let inputs = [
            valid.replacingOccurrences(of: "END:VCALENDAR", with: ""),
            valid.replacingOccurrences(of: "END:VEVENT", with: "END:VTODO"),
            valid + "\n" + valid, file([body("数学")], header: "METHOD:CANCEL"),
            file([]), file([body("数学", extra: "RRULE :FREQ=MONTHLY")]),
            file([body("数学"), "RECURRENCE-ID:20260914T080000\nSTATUS:CANCELLED"]),
            file([body("数学"), body("物理", extra: "DESCRIPTION:" + String(repeating: "x", count: 16_385))]),
            valid + String(repeating: "x", count: CalendarScheduleImport.maximumBytes),
            file((0...256).map { body("课程\($0)") })
        ]
        for input in inputs {
            let result = parse(input)
            #expect(result.courses.isEmpty)
            #expect(!result.warnings.isEmpty)
        }
    }

    @Test func invalidBasisCannotShiftAllClassesOrMapToAmbiguousPeriods() {
        let text = file([body("物理")])
        let tuesday = monday.addingTimeInterval(86_400)
        #expect(CalendarScheduleImport.parse(text, semesterStart: tuesday, totalWeeks: 8, periods: periods).courses.isEmpty)
        let overlap = [("08:00", "08:45"), ("08:30", "09:35")]
        #expect(CalendarScheduleImport.parse(text, semesterStart: monday, totalWeeks: 8, periods: overlap).courses.isEmpty)
        #expect(parse(text, weeks: Int.max).courses.isEmpty)
    }
}
