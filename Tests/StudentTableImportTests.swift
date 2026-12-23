import Foundation
import Testing
@testable import ScheduleCore

struct StudentTableImportTests {
    private let header = "课程名称,星期,开始节数,结束节数,老师,地点,周数"

    private func parse(_ text: String, weeks: Int = 20) throws -> [ParsedCourse] {
        let result = try #require(try StudentTableImport.parse(text, totalWeeks: weeks))
        return result.courses
    }

    private func error(_ text: String) -> StudentTableImport.Issue? {
        do {
            _ = try StudentTableImport.parse(text, totalWeeks: 20)
            Issue.record("应阻止不完整的课表进入预览")
        } catch let issue as StudentTableImport.Issue {
            return issue
        } catch {
            Issue.record("应返回表格错误和原始行号")
        }
        return nil
    }

    @Test func wakeUpCSVPreservesNamesRoomsAndSeparateParity() throws {
        let source = "\u{FEFF}" + header + "\r\n" + """
        高等数学,1,1,2,陈老师,A302,1-16
        Money and Banking,周五,3,4,林老师,东区 C301,1-8周 （单）
        室内设计,5,3,4,周一鸣,艺术楼 401,1-8双
        大学物理,星期三,5,6,王老师,实验室 B,1、3、5、9-12
        """
        let rows = try parse(source)
        try #require(rows.count == 4)
        #expect(rows[0] == ParsedCourse(title: "高等数学", teacher: "陈老师", room: "A302",
                                        weekday: 0, startPeriod: 1, endPeriod: 2, weeks: Set(1...16)))
        #expect(rows[1] == ParsedCourse(title: "Money and Banking", teacher: "林老师", room: "东区 C301",
                                        weekday: 4, startPeriod: 3, endPeriod: 4, weeks: [1, 3, 5, 7]))
        #expect(rows[2].title == "室内设计" && rows[2].teacher == "周一鸣" && rows[2].weekday == 4)
        #expect(rows[2].weeks == [2, 4, 6, 8])
        #expect(rows[3].weeks == [1, 3, 5, 9, 10, 11, 12])
    }

    @Test func headerlessRowsAndCombinedPeriodColumnKeepFirstLesson() throws {
        // R08 / R14 / R20
        let first = try parse("周一,第1-2节,高数,张老师,A101,1-8周")
        #expect(first == [ParsedCourse(title: "高数", teacher: "张老师", room: "A101",
                                      weekday: 0, startPeriod: 1, endPeriod: 2, weeks: Set(1...8))])
        #expect(try parse("\"周一\",\"第1-2节\",\"高数\",\"张老师\",\"A101\",\"1-8周\"\r\n") == first)
        let tsv = "星期\t节次\t课程名称\t教师\t教室\t周次\n周一\t第1节\t高等数学\t张老师\tA302\t1-8"
        #expect(try parse(tsv) == [ParsedCourse(title: "高等数学", teacher: "张老师", room: "A302",
                                               weekday: 0, startPeriod: 1, endPeriod: 1, weeks: Set(1...8))])
        let rows = try parse("高等数学,周一,1,2,张老师,A301,1-16\n物理,3,5,6,,,每周")
        try #require(rows.count == 2)
        #expect(rows[0].title == "高等数学" && rows[0].room == "A301")
        #expect(rows[1].weekday == 2 && rows[1].teacher.isEmpty && rows[1].room.isEmpty)
        #expect(rows[1].weeks == Set(1...20))
        let named = try parse("Mon Seminar,周五,1,2,周一鸣,302,1-8")
        #expect(named.first?.title == "Mon Seminar" && named.first?.teacher == "周一鸣")
        #expect(named.first?.room == "302" && named.first?.weekday == 4)
    }

    @Test func workbookTitleAndReorderedExcelColumnsKeepOriginalLineNumbers() throws {
        let text = "秋季学生课表\t\t\t\t\t\t\r\n\r\n"
            + "\t上课周次\t任课教师\t课名\t星期几\t结束节次\t起始节次\r\n"
            + "\t第１～８周（单）、９－１６周（双）\t\t设计基础\t星期天\t第 ４ 节\t３"
        let table = try #require(try StudentTableImport.inspect(text))
        #expect(table.heading?.line == 1)
        #expect(table.rows.map(\.line) == [3, 4])
        #expect(table.unusedColumns(table.suggestedMapping) == [0])
        let rows = try table.parse(mapping: table.suggestedMapping, totalWeeks: 16)
        #expect(rows.courses == [ParsedCourse(title: "设计基础", weekday: 6, startPeriod: 3, endPeriod: 4,
                                               weeks: [1, 3, 5, 7, 10, 12, 14, 16])])
        #expect(error(text + "\n\t\t\t物理\t星期三\t3\t2")?.line == 5)
    }

    @Test func completelyCustomHeadersCanBeRemappedWithoutDroppingColumns() throws {
        let source = "甲,乙,丙,丁,戊,己,庚\n第 2 节,3,高数,1-8,陈老师,第 1 节,302"
        let table = try #require(try StudentTableImport.inspect(source))
        var map = table.suggestedMapping
        #expect(map.hasHeader)
        #expect(throws: StudentTableImport.Issue.self) { try table.parse(mapping: map, totalWeeks: 16) }
        map.columns = [.title: 2, .weekday: 1, .start: 5, .end: 0, .weeks: 3, .teacher: 4, .room: 6]
        let result = try table.parse(mapping: map, totalWeeks: 16)
        #expect(result.courses == [ParsedCourse(title: "高数", teacher: "陈老师", room: "302",
                                                weekday: 2, startPeriod: 1, endPeriod: 2, weeks: Set(1...8))])
        map.columns[.teacher] = 6
        #expect(throws: StudentTableImport.Issue.self) { try table.parse(mapping: map, totalWeeks: 16) }
        map.columns[.teacher] = 99
        #expect(throws: StudentTableImport.Issue.self) { try table.parse(mapping: map, totalWeeks: 16) }
    }

    @Test func duplicateAliasesNeedSelectionAndOptionalFieldsCanBeOmitted() throws {
        let source = "Name,课程名,DAY OF WEEK,Start_Period,endPeriod,weeks,Room\n不导入,几何,Fri,2,3,单周,305"
        let table = try #require(try StudentTableImport.inspect(source))
        var mapping = table.suggestedMapping
        #expect(mapping.columns[.title] == nil)
        mapping.columns[.title] = 1
        mapping.columns[.room] = nil
        let outcome = try table.parse(mapping: mapping, totalWeeks: 5)
        #expect(outcome.courses == [ParsedCourse(title: "几何", weekday: 4, startPeriod: 2, endPeriod: 3, weeks: [1, 3, 5])])
        #expect(table.unusedColumns(mapping) == [0, 6])
    }

    @Test func manualCombinedPeriodsRequireOneContiguousColumn() throws {
        let text = "课程名称,上课星期,时段,上课周\n现代文学,星期一,第1、2、3节,1-16"
        let table = try #require(try StudentTableImport.inspect(text))
        var mapping = table.suggestedMapping
        #expect(throws: StudentTableImport.Issue.self) { try table.parse(mapping: mapping, totalWeeks: 16) }
        mapping.combinedPeriods = true
        mapping.columns[.periods] = 2
        let parsed = try table.parse(mapping: mapping, totalWeeks: 16)
        #expect(parsed.courses.first?.startPeriod == 1 && parsed.courses.first?.endPeriod == 3)
        #expect(table.suggestion(hasHeader: true) == table.suggestedMapping)
        #expect(!table.suggestion(hasHeader: false).hasHeader)
    }

    @Test func numericMondayCanBeChangedWithoutChangingNamedDays() throws {
        let source = "课程,星期,开始节,结束节,周次\n设计,0,1,2,1\n高数,6,3,4,2\n英语,周一,11,12,每周"
        #expect(error(source)?.line == 2)
        let parsed = try #require(try StudentTableImport.parse(source, totalWeeks: 8, numbering: .mondayZero))
        #expect(parsed.courses.map(\.weekday) == [0, 6, 0])
        #expect(parsed.courses.last?.endPeriod == 12)
        #expect(parsed.courses.last?.weeks == Set(1...8))
    }

    @Test func quotedRowsKeepEmptyAndMultilineCellsAndReportPhysicalLines() throws {
        let tsv = "\u{FEFF}\t周一\t周二\t周三\r\n1\t\"课程\r\n张老师\tA101\"\t\t\"A \"\"B\"\"\"\r\n2\t\t\t"
        let rows = try StudentTableImport.readRows(tsv, delimiter: "\t")
        #expect(rows == [["", "周一", "周二", "周三"], ["1", "课程\n张老师\tA101", "", "A \"B\""], ["2", "", "", ""]])
        let annotated = "课程,星期,开始节,结束节,周次,\"学年\t学期\t备注\"\n语文,1,1,2,1-8,甲"
        #expect(try parse(annotated).first?.title == "语文")
        let csv = header + ",备注\r\n\"Intro, \"\"Ink\"\"\",1,1,2,,\"主楼, 302\",\"1,3,5-7\",\"两行\r\n备注\"\r\n"
        let courses = try parse(csv)
        #expect(courses == [ParsedCourse(title: "Intro, \"Ink\"", room: "主楼, 302",
                                         weekday: 0, startPeriod: 1, endPeriod: 2, weeks: [1, 3, 5, 6, 7])])
        for line in ["数学,2,3,4,陈老师,A201,1,3,5,", "\"未闭合,2,3,4,,,每周,",
                     "\"意外\"字,2,3,4,,,每周,", "\"意外\" \"字\",2,3,4,,,每周,"] {
            #expect(error(csv + line)?.line == 4)
        }
    }

    @Test func invalidWeekOrClockBlocksTheWholeBatchAndNamesTheBadRow() {
        let good = header + "\n英语,1,1,2,,,每周\n\n"
        for weeks in ["", "1 3", "1-16、", "1-8、7-9", "0-8单", "1-21双", "2-2单", "1-8周(双)备注", "2026-09-07"] {
            #expect(error(good + "高数,2,3,4,,,\(weeks)")?.line == 4)
        }
        for row in ["1,3,2", "7,0,1", "8,1,2", "周一鸣,2,4", "周日,08:00,09:35", "周六,20,21", "1,1-2,3"] {
            #expect(error(good + "设计,\(row),,,1-6")?.line == 4)
        }
        for name in ["", "123", "=A2", "=\"data\""] {
            #expect(error(good + "\(name),2,1,2,,,每周")?.line == 4)
        }
        #expect(error(good + "只有一个非空单元格")?.line == 4)
        #expect(error("高数,周二,1,2,1,3,5")?.line == 1)
        #expect(error("课程,星期,节次,周次\n数学,周一,1、3节,1-8")?.line == 2)
        #expect(error("课程\t星期\t节次\n数学\t周一\t第1节")?.line == 1)
    }

    @Test func gridsProseAndArchivesRemainAvailableToTheirOwnParsers() throws {
        for text in [
            "节次\t周一\t周二\t周三\n第1节\t\"高数\n张老师\nA302\n1-8周\"\t\t体育",
            "秋季课表\n节次,时间,周一,周二,周三\n第一节,08:00-08:45,语文,数学,",
            "周一 第1节 高数 1,3,5,7,9周",
            "周一 第1节 高数 \"实验班\" 1,3,5,7,9周",
            "九月,1,2,3,4,5,6",
            "周一\t第1节\t数学",
            "周一\t第1节\t高数\tA101",
            "周三 第3-4节 大学英语 李老师 B205 1-16周(单)",
            #"[{"name":"高数","day":1,"start":2,"end":3,"weeks":[1,2]}]"#,
            "<table><tr><td>高数,1,1,2,1-8</td></tr></table>"
        ] {
            #expect(try StudentTableImport.inspect(text) == nil)
        }
    }

    @Test func layeredGridHeadersWinOverIncompleteColumnLabels() throws {
        let grid = "节次\t星期\t\t\n节次\t周一\t周二\t周三\n第1节\t高数\t\t英语"
        let csv = grid.replacingOccurrences(of: "\t", with: ",")
        for source in [grid, "某大学课表\n" + grid, csv, "星期,节次,周次\n" + csv] {
            #expect(try StudentTableImport.inspect(source) == nil)
        }
        #expect(TimetableTextParser.parseTSV(grid).courses.map(\.weekday) == [0, 2])
        let detail = "课程,星期,开始节,结束节,周次\n中文写作,周三,一,二,1-8"
        #expect(try parse(detail) == [ParsedCourse(title: "中文写作", weekday: 2, startPeriod: 1, endPeriod: 2,
                                                    weeks: Set(1...8))])
    }

    @Test func brokenEncodingAndOversizedInputsDoNotYieldPartialCourses() {
        for invalid in ["\0", "\u{FFFD}"] {
            #expect(error(header + "\n高数\(invalid),1,1,2,,,每周") != nil)
        }
        #expect(error(header + String(repeating: "\n高数,1,1,2,,,每周", count: 401)) != nil)
        #expect(error(header + "\n" + String(repeating: "x", count: 1_048_576)) != nil)
        #expect(error(header) != nil)
    }
}
