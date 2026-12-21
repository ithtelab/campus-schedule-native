import Foundation
import Testing
@testable import ScheduleCore

struct TeachingImportTests {
    private func rows(_ text: String, weeks: Int = 16, periods: Int = 10) throws -> [TeachingImportRow] {
        try TeachingImport.parse(text, totalWeeks: weeks, periodCount: periods)
    }

    private func parseError(_ source: String, weeks: Int = 16, periods: Int = 10) -> TeachingImport.Issue? {
        do {
            _ = try rows(source, weeks: weeks, periods: periods)
            Issue.record("An invalid teaching row was accepted")
        } catch let issue as TeachingImport.Issue {
            return issue
        } catch {
            Issue.record("Expected a teaching template error")
        }
        return nil
    }

    private func errorLine(_ source: String, weeks: Int = 16, periods: Int = 10) -> Int? {
        parseError(source, weeks: weeks, periods: periods)?.line
    }

    @Test func templatesContainOnlyColumnsAndRoundTripCSVAndTSV() throws {
        for tab in [false, true] {
            let data = TeachingImport.template(tabSeparated: tab)
            let decoded = try TeachingImport.decoded(data)
            let delimiter = tab ? "\t" : ","
            let header = "课程名称,教学班,星期,开始节,结束节,周次,地点,校区,教学任务编号"
            #expect(data.starts(with: [0xEF, 0xBB, 0xBF]))
            let columns = decoded.replacingOccurrences(of: "\u{FEFF}", with: "")
            #expect(columns == header.replacingOccurrences(of: ",", with: delimiter) + "\r\n")
            #expect(throws: TeachingImport.Issue.self) { try rows(decoded) }
            let input = decoded + ["设计", "视觉 1 / 视觉 2", "周日", "3", "4", "1-16", "B205", "东区", "T01"]
                .joined(separator: delimiter)
            let result = try #require(rows(input).first)
            #expect(result.course == ParsedCourse(title: "设计", room: "B205", weekday: 6,
                                                  startPeriod: 3, endPeriod: 4, weeks: Set(1...16)))
            #expect(result.teaching == TeachingAssignment(groups: ["视觉 1", "视觉 2"], campus: "东区", taskCode: "T01"))
        }
    }

    @Test func optionalColumnsMayBeMissingAndSameNameCoursesRemainSeparate() throws {
        let result = try rows("""
        Design,2401/2402,2,3,4,1-16,B205,East,T01
        Design,2403,星期二,3,4,单周,B203
        """)
        try #require(result.count == 2)
        #expect(result[0].course.weekday == 1)
        #expect(result[0].teaching.groups == ["2401", "2402"])
        #expect(result[1].teaching == TeachingAssignment(groups: ["2403"]))
        #expect(result[1].course.weeks == Set(stride(from: 1, through: 15, by: 2)))
        #expect(result.allSatisfy { $0.course.teacher.isEmpty })
    }

    @Test func reorderedHeadersAndPastedFullWidthCells() throws {
        let source = "课程名\t班级\t教室\t星期\t上课周次\t结束节次\t起始节次\n"
            + "大学英语\t英语一、英语二、英语一\tA301\t星期天\t第１～１６周（双）\t第 ４ 节\t３"
        let item = try #require(rows(source).first)
        #expect(item.course.weeks == [2, 4, 6, 8, 10, 12, 14, 16])
        #expect(item.course.weekday == 6)
        #expect(item.course.startPeriod == 3 && item.course.endPeriod == 4)
        #expect(item.teaching.groups == ["英语一", "英语二"])
    }

    @Test func quotedCSVKeepsCommasEscapesAndMultilineGroupCells() throws {
        let csv = "\"Intro, \"\"Ink\"\"\",\"一班\r\n二班\",周一,1,2,\"1,3,5-7\",\"A, 1\",,\r\n"
        let item = try #require(rows(csv).first)
        #expect(item.course.title == "Intro, \"Ink\"")
        #expect(item.course.room == "A, 1")
        #expect(item.course.weeks == [1, 3, 5, 6, 7])
        #expect(item.teaching.groups == ["一班", "二班"])
        #expect(errorLine(csv + "B,C,8,1,2,1,A") == 3)
    }

    @Test func eachRangeUsesItsOwnParity() throws {
        let item = try #require(rows("基础,一班,7,8,8,1-8单周、9-16周(双),A401").first)
        #expect(item.course.weeks == [1, 3, 5, 7, 10, 12, 14, 16])
        #expect(try rows("基础,一班,7,8,8,整学期,A401", weeks: 1).first?.course.weeks == Set([1]))
        #expect(try rows("基础,一班,7,8,8,每周,A401", weeks: 53).first?.course.weeks.count == 53)
    }

    @Test func noSilentPartialRowsOrDefaultWeeks() {
        for period in ["", "1 3", "0-9", "9-3", "18", "1-17", "1-400000000000000000000",
                       "1、", "2、错", "1—3—5", "1-1双周", "1-8单双", "1-8(单)备注"] {
            #expect(errorLine("基础课,一班,二,1,2,1-16,A\n\n进阶课,二班,五,1,2,\(period),B") == 3)
        }
        #expect(errorLine("设计,一班,1,1,1,双周,B", weeks: 1) == 1)
    }

    @Test func outOfRangePeriodNeedsExplicitHoursAndBadWeekdaysAreRejected() throws {
        let item = "晚课,一班,1,11,12,1-6,B205"
        #expect(errorLine(item) == 1)
        #expect(try rows(item, periods: 12).first?.course.endPeriod == 12)
        for times in ["1,2,1", "周日,0,4", "周四,1.5,2", "0,1,2", "8,1,2", "周二周三,1,2", "1,2,X"] {
            #expect(errorLine("设计,一班,\(times),1-3,B205") == 1)
        }
    }

    @Test func combinedRecoveryScansAllRowsAndReparsesRelativeWeeks() throws {
        let source = """
        课程名称,教学班,星期,开始节,结束节,周次,地点
        上午,甲,周一,1,2,每周,A205
        晚课,乙,周二,11,11,双周,B202
        实习,丙,周三,9,10,3-22周(单),D312
        合班,甲/乙,周四,11,12,1-16,C304
        """
        let issue = try #require(parseError(source))
        #expect(issue.line == 3)
        let minimum = try #require(issue.recovery)
        #expect(minimum == TeachingImport.Recovery(totalWeeks: 22, periodCount: 12))
        let reparsed = try rows(source, weeks: minimum.totalWeeks, periods: minimum.periodCount)
        try #require(reparsed.count == 4)
        #expect(reparsed[0].course.weeks == Set(1...22))
        #expect(reparsed[1].course.weeks == Set(stride(from: 2, through: 22, by: 2)))
        #expect(reparsed[2].course.weeks == Set(stride(from: 3, through: 21, by: 2)))
        #expect(reparsed[3].course.weeks == Set(1...16))
        #expect(reparsed[3].teaching.groups == ["甲", "乙"])
    }

    @Test func recoveryPreservesLongerCalendarDimensions() throws {
        let periods = try #require(parseError("设计,一班,1,11,12,1-8,A", weeks: 24)?.recovery)
        #expect(periods == TeachingImport.Recovery(totalWeeks: 24, periodCount: 12))
        let weeks = try #require(parseError("设计,一班,1,1,2,第53周,A", periods: 14)?.recovery)
        #expect(weeks == TeachingImport.Recovery(totalWeeks: 53, periodCount: 14))
        let full = try #require(parseError("设计,一班,1,19,20,1-53,A")?.recovery)
        #expect(full == TeachingImport.Recovery(totalWeeks: 53, periodCount: 20))
        #expect(try rows("设计,一班,1,19,20,1-53,A", weeks: 53, periods: 20).count == 1)
        let even = try #require(parseError("设计,一班,1,1,2,双周,A", weeks: 1)?.recovery)
        #expect(even.totalWeeks == 2)
    }

    @Test func invalidRowPreventsRecoveryEvenAfterRecoverableOverflow() throws {
        let source = "晚课,甲,周二,11,12,1-21,A\n"
        for invalid in ["设计,乙,1,1,21,1-4,B", "设计,乙,1,1,2,1-54,B", "设计,乙,2,13,12,1-25,B",
                        "设计,乙,1,1,2,19-19双周,B", "设计,乙,1,1,2,18、错,B", "设计,,2,1,2,1-4,A"] {
            let issue = try #require(parseError(source + invalid))
            #expect(issue.line == 2)
            #expect(issue.recovery == nil)
        }
        #expect(parseError(source, weeks: 0)?.recovery == nil)
        #expect(parseError(source, periods: 21)?.recovery == nil)
    }

    @Test func requiredColumnsAndQuotesAreStrict() {
        let invalid = [
            "课程,教学班,星期,开始节,结束节,周次,周次",
            "课程,教学班,星期,开始节,结束节,周次,授课教师",
            "课程,教学班,星期,开始节,周次,地点",
            ",A,1,3,4,2,B",
            "设计,/,1,3,4,2,B",
            "设计,A,1,3,4,2, ",
            "设计,A,1,3,4,2",
            "设计,A,1,3,4,2,B,北,T1,多余列",
            "设计,\"A,1,3,4,2,B",
            "\"设计\"多余,A,1,3,4,2,B"
        ]
        for entry in invalid { #expect(errorLine(entry) == 1) }
    }

    @Test func fileSizeEncodingAndRowLimits() throws {
        let contents = "课程甲,合班,3,1,1,1,教室甲"
        let utf16 = Data([0xFF, 0xFE]) + Data(contents.utf16.flatMap { unit in
            [UInt8(truncatingIfNeeded: unit), UInt8(truncatingIfNeeded: unit >> 8)]
        })
        #expect(try TeachingImport.decoded(utf16) == contents)
        #expect(throws: TeachingImport.Issue.self) { try TeachingImport.decoded(Data()) }
        #expect(throws: TeachingImport.Issue.self) { try TeachingImport.decoded(Data([0, 1, 2])) }
        #expect(throws: TeachingImport.Issue.self) {
            try TeachingImport.decoded(Data(repeating: 0x41, count: TeachingImport.maximumBytes + 1))
        }
        let full = String(repeating: contents + "\n", count: TeachingImport.maximumRows)
        #expect(try rows(full).count == TeachingImport.maximumRows)
        #expect(throws: TeachingImport.Issue.self) { try rows(full + contents) }
    }
}
