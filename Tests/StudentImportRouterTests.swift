import Foundation
import Testing
@testable import ScheduleCore

struct StudentImportRouterTests {
    private var term: ClassmateSchedule.Term {
        let first = ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
        return .init(startDate: first, totalWeeks: 8, periods: [
            .init(start: "08:00", end: "08:45"), .init(start: "08:50", end: "09:35")
        ])
    }

    private func rows(_ source: String) throws -> ParseOutcome {
        guard case let .courses(result) = try StudentImportRouter.route(source, term: term) else {
            throw StudentImportRouter.Problem("意外跳转到其他导入入口")
        }
        return result
    }

    @Test func pastedAndFileTextUseTheSameGridWithBlanks() throws {
        let line = "高数 陈老师 A302 1-8周 （单）"
        let normal = try rows("周二 第1-2节 \(line)")
        #expect(normal.courses.first?.weeks == [1, 3, 5, 7])
        #expect(normal.courses.first?.weekday == 1)
        for separator in [",", "\t"] {
            let raw = "\u{feff}节次§周一§周二§周三\n1-2§§\(line)§".replacingOccurrences(of: "§", with: separator)
            let parsed = try rows(raw)
            #expect(parsed.courses == normal.courses)
        }
    }

    @Test func stackedHeaderIsStillHorizontal() throws {
        let output = try rows("节次\t星期\t\t\n节次\t周一\t周二\t周三\n1\t\t\t英语 1-8周")
        #expect(output.courses.count == 1)
        #expect(output.courses.first?.weekday == 2)
    }

    @Test func rowsWithNamedColumnsGoToEditableMapping() throws {
        let input = "课程名称,星期,开始节数,结束节数,老师,地点,周数\n\"设计,基础\",星期一,1,2,林老师,A301,1-8周"
        guard case .columns = try StudentImportRouter.route(input, term: term) else {
            Issue.record("带字段的表格应打开列对应页面")
            return
        }
    }

    @Test func htmlAndCalendarHaveIndependentParsers() throws {
        let html = "<table><tr><th>No</th><th>Mon</th><th>Tue</th><th>Wed</th></tr>" +
            "<tr><td>1</td><td></td><td></td><td>English</td></tr></table>"
        let table = try rows(html)
        #expect(table.courses.first?.weekday == 2)
        #expect(table.courses.first?.title == "English")

        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        SUMMARY:实验
        LOCATION:A102
        DTSTART:20260907T080000
        DTEND:20260907T093500
        END:VEVENT
        END:VCALENDAR
        """
        let calendar = try rows(ics)
        #expect(calendar.courses == [ParsedCourse(title: "实验", room: "A102", weekday: 0,
                                                   startPeriod: 1, endPeriod: 2, weeks: [1])])
        #expect(calendar.warnings.contains(where: { $0.contains("非课程") }))
    }

    @Test func recognizesDocumentsBeforeOtherJSONAndNeverRestoresFromPastedBackup() throws {
        let course = ParsedCourse(title: "工程图学", weekday: 1, startPeriod: 1, endPeriod: 2, weeks: [2])
        let schedule = try ClassmateSchedule(term: term, selected: [.init(localID: "t1", course: course)], exceptions: [])
        let encoded = String(decoding: try schedule.encoded(), as: UTF8.self)
        guard case .schedule(let value) = try StudentImportRouter.route("\u{feff} " + encoded, term: term) else {
            Issue.record("不应把同学分享当作教务数据或备份")
            return
        }
        #expect(value == schedule)
        #expect(throws: StudentImportRouter.Problem.self) {
            try StudentImportRouter.route(#"{"schema":1,"semesters":[]}"#, term: term)
        }
        #expect(throws: ClassmateSchedule.Issue.unsupported) {
            try StudentImportRouter.route(encoded.replacingOccurrences(of: #""schema":1"#, with: #""schema":2"#), term: term)
        }
        let json = #"[{"name":"数学","dayOfWeek":1,"beginNumber":1,"length":2,"weeks":[1,3]}]"#
        let thirdParty = try rows(json)
        #expect(thirdParty.courses.first?.title == "数学")
        #expect(thirdParty.courses.first?.weeks == [1, 3])
    }

    @Test func aBracketAtTheStartDoesNotForceJSON() throws {
        let line = "[周一] 第1节 英语 1-8周"
        let output = try rows(line)
        #expect(output == TimetableTextParser.parseLines(line, totalWeeks: term.totalWeeks))
    }

    @Test func rejectsMojibakeBinaryAndEmptyBeforeGuessingCourses() {
        for input in ["\u{feff} \n\t", "周一 第1节 \u{fffd}", "周一 第2节 英语\0", String(repeating: "x", count: 4_194_305)] {
            #expect(throws: StudentImportRouter.Problem.self) {
                try StudentImportRouter.route(input, term: term)
            }
        }
    }
}
