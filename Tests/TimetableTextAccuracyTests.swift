import Foundation
import Testing
@testable import ScheduleCore

struct TimetableTextAccuracyTests {
    private typealias Parser = TimetableTextParser
    private let odd: Set<Int> = [1, 3, 5, 7]

    @Test(arguments: [
        "1-8周（单）", "1-8周 （单）", "1-8周(单)", "1-8周 (单)", "1-8周\u{00a0}（ 单 ）",
        "1 - 8 周 ( 单 )", "（第1～8周（单））", "1-8单周", "1-8周单周", "1-8(单)周", "单周 1-8周"
    ])
    func parityAndRangeStayTogether(_ notation: String) {
        let line = "高数 陈老师 A302 \(notation)"
        let expected = ParsedCourse(title: "高数", teacher: "陈老师", room: "A302",
                                    weekday: 0, startPeriod: 1, endPeriod: 2, weeks: odd)
        #expect(Parser.parseWeeks(notation) == odd)
        #expect(Parser.parseLines("周一 第1-2节 \(line)") == ParseOutcome(courses: [expected]))
        #expect(Parser.parseTSV("节次\t周一\t周二\n第1-2节\t\(line)\t") == ParseOutcome(courses: [expected]))
        #expect(Parser.parseGrid([["节次", "周一", "周二"], ["1-2", line, ""]]) == ParseOutcome(courses: [expected]))
    }

    @Test func parenthesizedWeeksAndPrefixConditionsRemainExplicit() {
        for notation in ["（1-8周）", "(1 - 8 周)", "第１－８周", "1–8周", "1—8周", "1至8周"] {
            let parsed = Parser.parseLines("周一 第1节 高数 \(notation)")
            #expect(parsed.courses.first?.title == "高数")
            #expect(parsed.courses.first?.weeks == Set(1...8))
        }
        let attached = Parser.parseLines("周一 第1-2节 高数（单周） 1-16周")
        #expect(attached.courses.first?.title == "高数")
        #expect(attached.courses.first?.weeks == [1, 3, 5, 7, 9, 11, 13, 15])
        #expect(Parser.parseCourseCell("高数 双周 1-8周")?.weeks == [2, 4, 6, 8])
        #expect(Parser.parseCourseCell("高数 1-8周\n（双）")?.weeks == [2, 4, 6, 8])
        #expect(Parser.parseCourseCell("高数 1、3、5、7周")?.weeks == odd)
        #expect(Parser.parseCourseCell("高数 1-8周 10-12周")?.weeks == Set(1...8).union(10...12))
    }

    @Test func parityOnlyAffectsItsOwnSegment() {
        let cases: [(String, Set<Int>)] = [
            ("1-8周(单),9-12周", odd.union(9...12)),
            ("1-8周（单） 9-12周", odd.union(9...12)),
            ("1-8周,9-12周(单)", Set(1...8).union([9, 11])),
            ("1-8周(单)、9-12周（双）", odd.union([10, 12])),
            ("1-8周(单)；9-12周(双)", odd.union([10, 12])),
            ("1-8周,9-16周", Set(1...16))
        ]
        for (expression, expected) in cases {
            #expect(Parser.parseWeeks(expression) == expected)
            let parsed = Parser.parseLines("周一 第1节 高数 \(expression)")
            #expect(parsed.courses.first?.weeks == expected)
            #expect(parsed.warnings.isEmpty)
        }
    }

    @Test func overlapShowsTheSourceAndExpandedWeeks() {
        let parsed = Parser.parseLines("周五 第3-4节 英语 1-8周 1-12周(单)")
        #expect(parsed.courses.first?.weeks == Set(1...8).union([9, 11]))
        #expect(parsed.warnings.contains { $0.contains("第 1 行") && $0.contains("1-12周(单)") &&
            $0.contains("重叠") && $0.contains("1、2、3、4、5、6、7、8、9、11") })
    }

    @Test func badOrOutOfTermWeeksNeverDefaultToEveryWeek() {
        for notation in ["19-21周", "（未知周）", "9-3周", "单周 双周", "1-8周(单)（双）"] {
            let parsed = Parser.parseLines("周一 第3节 数学 \(notation)", totalWeeks: 16)
            #expect(parsed.courses.isEmpty)
            #expect(!parsed.warnings.isEmpty)
        }
        let clipped = Parser.parseLines("周一 第2节 英语 1-8周(单),9-17周(双)", totalWeeks: 16)
        #expect(clipped.courses.first?.weeks == odd.union([10, 12, 14, 16]))
        #expect(clipped.warnings.isEmpty)
        #expect(Parser.parseWeeks("1-999999999周(单)", totalWeeks: 8) == odd)
    }

    @Test func weekdayMarkersAreDistinctFromNamesAndSubjects() {
        #expect(Parser.parseWeekday("Money and Banking") == nil)
        #expect(Parser.parseWeekday("周一鸣") == nil)
        #expect(Parser.parseWeekday("周五 第1节 Money and Banking") == 4)
        let mon = Parser.parseLines("Mon Seminar 周五 第1节 1-8周")
        #expect(mon.courses.first?.title == "Mon Seminar")
        #expect(mon.courses.first?.weekday == 4)
        #expect(Parser.parseWeekday("Friday") == 4)
        #expect(Parser.parseWeekday("周三第1节") == 2)
        let plain = Parser.parseLines("\u{FEFF}周五 第1节 Money and Banking 陈老师 A302 1-8周（单）")
        #expect(plain.courses == [ParsedCourse(title: "Money and Banking", teacher: "陈老师", room: "A302",
                                             weekday: 4, startPeriod: 1, endPeriod: 1, weeks: odd)])
        let grid = Parser.parseTSV("节次\t周一\t周二\t周三\n第1 - 2节\t\t\t高等数学 周一鸣 A302 1-8周")
        #expect(grid.courses == [ParsedCourse(title: "高等数学", teacher: "周一鸣", room: "A302",
                                            weekday: 2, startPeriod: 1, endPeriod: 2, weeks: Set(1...8))])
        let explicitDay = Parser.parseGrid([["节次", "周一", "周二"], ["1", "周四 数学 1-8周", "Mon Seminar 1-8周"]])
        #expect(explicitDay.courses.map(\.weekday) == [3, 1])
        #expect(explicitDay.courses.map(\.title) == ["数学", "Mon Seminar"])
    }

    @Test func extractingPeriodsAndRemovingThemUseIdenticalBoundaries() {
        for periods in ["第1～2节", "第1 - 2节", "第１－２节", "第 1 至 2 节", "第1，2节", "第一至二节", "第一二节"] {
            let result = Parser.parseLines("周一 \(periods) 高等数学")
            #expect(result.courses == [ParsedCourse(title: "高等数学", weekday: 0, startPeriod: 1, endPeriod: 2)])
        }
        #expect(Parser.parsePeriods("第十一、十二节")?.end == 12)
        let three = Parser.parseLines("周一 第1、2、3节 数学 1-8周")
        #expect(three.courses == [ParsedCourse(title: "数学", weekday: 0, startPeriod: 1, endPeriod: 3, weeks: Set(1...8))])
        for invalid in ["第1、3节", "第1，2，4节", "第3至1节", "第0节", "第21节"] {
            #expect(Parser.parsePeriods(invalid) == nil)
            let parsed = Parser.parseLines("周二 \(invalid) 数学")
            #expect(parsed.courses.isEmpty)
            #expect(!parsed.warnings.isEmpty)
            let grid = Parser.parseGrid([["节次", "周一", "周二"], ["1", "数学 \(invalid)", ""]])
            #expect(grid.courses.isEmpty)
            #expect(!grid.warnings.isEmpty)
        }
    }

    @Test func allTeacherAndRoomComponentsAreRetained() {
        let parsed = Parser.parseLines("""
        周一 第1节 室内设计 张老师 A302 1-8周
        周二 第2节 高等数学 张老师 李老师 教学楼 302 1-8周
        周日 第9-10节 晚自习 东区 C301 9-16周
        周三 第3节 单片机原理 周老师 1-201 双周
        周五 第5节 数学 302 单周
        """, totalWeeks: 16)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.courses.map(\.title) == ["室内设计", "高等数学", "晚自习", "单片机原理", "数学"])
        #expect(parsed.courses.map(\.teacher) == ["张老师", "张老师、李老师", "", "周老师", ""])
        #expect(parsed.courses.map(\.room) == ["A302", "教学楼 302", "东区 C301", "1-201", "302"])
        #expect(parsed.courses.last?.weeks == [1, 3, 5, 7, 9, 11, 13, 15])
        #expect(!Parser.looksLikeRoom("室内设计"))
    }

    @Test func rowsWithMissingOrAmbiguousFieldsAreAccountedFor() {
        let parsed = Parser.parseLines("周一 第1-2节 高等数学\n\n周三 3-4 英语\n周四 08:00-09:35 设计基础\n生物 第3节")
        #expect(parsed.courses.map(\.title) == ["高等数学", "英语"])
        #expect(parsed.courses.last?.startPeriod == 3)
        #expect(parsed.courses.last?.endPeriod == 4)
        #expect(parsed.warnings.contains { $0.contains("第 3 行") && $0.contains("英语") })
        #expect(parsed.warnings.contains { $0.contains("第 4 行") && $0.contains("设计基础") })
        #expect(parsed.warnings.contains { $0.contains("第 5 行") && $0.contains("生物") })
        let extra = Parser.parseTSV("节次\t周一\t周二\n1\t高数\t\t英语")
        #expect(extra.warnings.contains { $0.contains("第 2 行第 4 列") && $0.contains("英语") })
    }

    @Test func twoStatementsOnOneLineDoNotShareTimeOrWeeks() {
        let parsed = Parser.parseLines("周一 第1-2节 高数 陈老师 A302 1-8周；周三 第3-4节 英语 李老师 B205 9-16周")
        #expect(parsed.courses == [
            ParsedCourse(title: "高数", teacher: "陈老师", room: "A302", weekday: 0, startPeriod: 1, endPeriod: 2, weeks: Set(1...8)),
            ParsedCourse(title: "英语", teacher: "李老师", room: "B205", weekday: 2, startPeriod: 3, endPeriod: 4, weeks: Set(9...16))
        ])
    }

    @Test func quotedClipboardCellsPreserveLineBreaksAndEmptyColumns() {
        let text = "节次\t周一\t周二\t周三\r\n第1节\t\t\t\"高等数学\r\n张老师\r\nA101\r\n1-8周\""
        let grid = Parser.parseTSV(text)
        #expect(grid.courses == [ParsedCourse(title: "高等数学", teacher: "张老师", room: "A101",
                                            weekday: 2, startPeriod: 1, endPeriod: 1, weeks: Set(1...8))])
        #expect(Parser.parseTSV("节次\t周一\t周二\n第1节\t高数\t英语").courses.map(\.weekday) == [0, 1])
        let broken = Parser.parseTSV("节次\t周一\t周二\n第1节\t\"高数\n张老师")
        #expect(broken.courses.isEmpty)
        #expect(!broken.warnings.isEmpty)
    }

    @Test func sparseEnglishHTMLUsesTheOnlyRowHeadingAsItsPeriod() {
        // 与 CourseLinkUITests 中粘贴的稀疏网页完全相同。
        let html = "<table><tr><th>No</th><th>Mon</th><th>Tue</th><th>Wed</th></tr>"
            + "<tr><td>1</td><td></td><td></td><td>English</td></tr></table>"
        let parsed = AcademicSystemProfile.parsePage(html, totalWeeks: 20)
        #expect(parsed.courses == [ParsedCourse(title: "English", weekday: 2, startPeriod: 1, endPeriod: 1)])
        #expect(parsed.warnings.isEmpty)
    }

    @Test func sequenceColumnIsAPeriodOnlyWhenItIsTheSoleRowHeading() {
        for label in ["No", "No.", "序号", "编号"] {
            let simple = Parser.parseGrid([[label, "星期一", "星期二"], ["3", "", "英语"]])
            #expect(simple.courses == [ParsedCourse(title: "英语", weekday: 1, startPeriod: 3, endPeriod: 3)])
            #expect(simple.warnings.isEmpty)
            let named = Parser.parseGrid([[label, "节次", "星期一", "星期二"], ["1", "第3节", "数学", ""]])
            #expect(named.courses == [ParsedCourse(title: "数学", weekday: 0, startPeriod: 3, endPeriod: 3)])
            #expect(named.warnings.isEmpty)
            let missing = Parser.parseGrid([[label, "时段", "星期一", "星期二"], ["1", "上午", "数学", ""]])
            #expect(missing.courses.isEmpty)
            #expect(!missing.warnings.isEmpty)
        }
        #expect(Parser.parseGrid([["时段", "星期一", "星期二"], ["1", "英语", ""]]).courses.isEmpty)
    }

    @Test func rowNumbersAndTimeBlocksCannotOverridePeriodColumns() {
        let parsed = Parser.parseTSV("""
        序号\t时段\t节次\t周一\t周二
        1\t1\t第3节\t数学\t
        2\t上午\t4-5\t\t英语
        """)
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.courses == [
            ParsedCourse(title: "数学", weekday: 0, startPeriod: 3, endPeriod: 3),
            ParsedCourse(title: "英语", weekday: 1, startPeriod: 4, endPeriod: 5)
        ])
        let repeated = [["节次", "节次", "周一", "周二"], ["上午", "第3节", "数学", ""]]
        #expect(Parser.parseGrid(repeated).courses.first?.startPeriod == 3)
        #expect(Parser.gridPeriod(repeated[1], header: repeated[0])?.start == 3)
        let merged = Parser.parseGrid([repeated[0], ["第3节", "第3节", "数学", ""]])
        #expect(merged == Parser.parseGrid(repeated))
        #expect(Parser.gridPeriod(["1", "第3节", "数学", ""], header: ["", "", "周一", "周二"])?.start == 3)
        #expect(Parser.gridPeriod(["1", "5", "数学", ""], header: ["", "节次", "周一", "周二"])?.start == 5)
    }

    @Test func missingOrAmbiguousPeriodCellsDoNotFallBackToSequenceNumbers() {
        for rows in [
            [["序号", "时段", "周一", "周二"], ["1", "2", "数学", ""]],
            [["序号", "节次", "周一", "周二"], ["1", "", "数学", ""]],
            [["", "节次", "周一", "周二"], ["1", "第3、5节", "数学", ""]],
            [["", "", "周一", "周二"], ["1", "3", "数学", ""]]
        ] {
            #expect(Parser.gridPeriod(rows[1], header: rows[0]) == nil)
            let parsed = Parser.parseGrid(rows)
            #expect(parsed.courses.isEmpty)
            #expect(parsed.warnings.contains { $0.contains("数学") && $0.contains("节次") })
        }
    }

    @Test func multipleCoursesInOneGridCellKeepTheirOwnWeeksAndFields() {
        let grid = Parser.parseGrid([
            ["节次", "周一", "周二"],
            ["1", "高数 张老师 A101 单周\n英语 李老师 B202 双周\n第1-2节", "数学\n1-8周\n英语\n9-16周"]
        ], totalWeeks: 16)
        #expect(grid.warnings.isEmpty)
        #expect(grid.courses == [
            ParsedCourse(title: "高数", teacher: "张老师", room: "A101", weekday: 0, startPeriod: 1, endPeriod: 2,
                         weeks: [1, 3, 5, 7, 9, 11, 13, 15]),
            ParsedCourse(title: "英语", teacher: "李老师", room: "B202", weekday: 0, startPeriod: 1, endPeriod: 2,
                         weeks: [2, 4, 6, 8, 10, 12, 14, 16]),
            ParsedCourse(title: "数学", weekday: 1, startPeriod: 1, endPeriod: 1, weeks: Set(1...8)),
            ParsedCourse(title: "英语", weekday: 1, startPeriod: 1, endPeriod: 1, weeks: Set(9...16))
        ])
        #expect(Parser.parseCourseCell("数学\n1-8周\n英语\n9-16周") == nil)
    }

    @Test func bracketedAndSlashSeparatedGridFieldsRetainWeeks() {
        for cell in ["设计基础1班\n[4-16周]陈老师[2号教学楼212]", "设计基础1班[4-16周]陈老师[2号教学楼212]"] {
            let parsed = Parser.parseCourseCell(cell)
            #expect(parsed == ParsedCourse(title: "设计基础1班", teacher: "陈老师", room: "2号教学楼212",
                                          weekday: 0, startPeriod: 1, endPeriod: 1, weeks: Set(4...16)))
        }
        let first = "A123《设计基础》\n陈老师/1-8周/艺术楼429"
        let second = "B234《平面设计》\n赵老师/9-16周/艺术楼201"
        let grid = Parser.parseGrid([["节次", "周一", "周二"], ["1", first + "\n\n" + second, ""]])
        #expect(grid.courses.map(\.title) == ["A123《设计基础》", "B234《平面设计》"])
        #expect(grid.courses.map(\.teacher) == ["陈老师", "赵老师"])
        #expect(grid.courses.map(\.room) == ["艺术楼429", "艺术楼201"])
        #expect(grid.courses.map(\.weeks) == [Set(1...8), Set(9...16)])
        #expect(Parser.parseCourseCell(first) == grid.courses.first)
    }

    @Test func bracketedAssignmentsKeepNamesAndCampusSuffixes() {
        let cell = """
        设计基础1班
        [4-16周]陈默[2号教学楼212]
        色彩2班
        [17-18周]李琳[教2101(东)]
        """
        let parsed = Parser.parseGrid([["节次", "星期一", "星期二"], ["3-4", "", cell]])
        #expect(parsed.warnings.isEmpty)
        #expect(parsed.courses == [
            ParsedCourse(title: "设计基础1班", teacher: "陈默", room: "2号教学楼212",
                         weekday: 1, startPeriod: 3, endPeriod: 4, weeks: Set(4...16)),
            ParsedCourse(title: "色彩2班", teacher: "李琳", room: "教2101(东)",
                         weekday: 1, startPeriod: 3, endPeriod: 4, weeks: [17, 18])
        ])
        let inline = Parser.parseLines("星期二 第3-4节 色彩2班[17-18周]李琳[教2101(东)]")
        #expect(inline.courses.first == parsed.courses.last)
        let flattened = cell.replacingOccurrences(of: "\n", with: "")
        #expect(Parser.parseGrid([["节次", "星期一", "星期二"], ["3-4", "", flattened]]) == parsed)
    }

    @Test func onlyTheDetailThatNamesItsOwnPeriodsOverridesTheMergedRow() {
        let cell = """
        XY123《课程甲》
        张三、李四/1-5周/教学楼429
        周一鸣/6-12周7-8节/教学楼东楼F201
        赵霞/13-17周/教学楼429
        【提示：请核对校区】
        AB321A 《课程乙》
        陈默/18-20周第9-10节/新楼201
        第3-4节
        """
        let parsed = Parser.parseGrid([["节次", "星期一", "星期二"], ["3", "", cell]])
        #expect(parsed.courses.map(\.title) == ["XY123《课程甲》", "XY123《课程甲》", "XY123《课程甲》", "AB321A 《课程乙》"])
        #expect(parsed.courses.map(\.teacher) == ["张三、李四", "周一鸣", "赵霞", "陈默"])
        #expect(parsed.courses.map(\.room) == ["教学楼429", "教学楼东楼F201", "教学楼429", "新楼201"])
        #expect(parsed.courses.map(\.weekday) == [1, 1, 1, 1])
        #expect(parsed.courses.map(\.startPeriod) == [3, 7, 3, 9])
        #expect(parsed.courses.map(\.endPeriod) == [4, 8, 4, 10])
        #expect(parsed.courses.map(\.weeks) == [Set(1...5), Set(6...12), Set(13...17), Set(18...20)])
        #expect(parsed.warnings.count == 1)
        #expect(parsed.warnings.first?.contains("请核对校区") == true)
    }

    @Test func slashInCourseNameDoesNotStartAnotherAssignment() {
        let normal = Parser.parseCourseCell("C/C++ 陈老师 A302 1-8周")
        #expect(normal?.title == "C/C++")
        let cell = "C/C++ 程序设计\n陈默、李琳／1-8周（单）／教学楼东楼F201"
        let course = Parser.parseCourseCell(cell)
        #expect(course == ParsedCourse(title: "C/C++ 程序设计", teacher: "陈默、李琳", room: "教学楼东楼F201",
                                     weekday: 0, startPeriod: 1, endPeriod: 1, weeks: odd))
    }

    @Test func invalidLaterDetailLeavesTheWholeCellForReview() {
        for trailing in ["缺失明细的课程", "赵霞/1-8周1、3节/教学楼201", "A101/1-8周/张三", "赵霞/9-16周/",
                         "赵霞/9-10周\n张三/11-12周/教学楼202"] {
            let cell = "AB123《课程甲》\n陈默/1-8周/教学楼302\n" + trailing
            let parsed = Parser.parseGrid([["节次", "周一", "周二"], ["1", cell, "英语"]])
            #expect(parsed.courses.map(\.title) == ["英语"])
            #expect(parsed.warnings.contains { $0.contains("第 2 行第 2 列") && $0.contains("课程明细") })
        }
    }

    @Test func unresolvedCourseBlocksAreFlaggedAtTheirCell() {
        let grid = Parser.parseGrid([["节次", "周一", "周二"], ["1", "高数\n英语\n1-8周", "体育"]])
        #expect(grid.courses.map(\.title) == ["体育"])
        #expect(grid.warnings.contains { $0.contains("第 2 行第 2 列") && $0.contains("高数") && $0.contains("英语") })
        let incomplete = Parser.parseGrid([["节次", "周一"], ["1", "高数 张老师 1-8周\n英语 李老师"]])
        #expect(incomplete.courses.isEmpty)
        #expect(incomplete.warnings.first?.contains("第 2 行第 2 列") == true)
    }

    @Test func decodingFailuresBlockTheWholeInput() {
        for marker in ["\u{FFFD}", "\0"] {
            let lines = Parser.parseLines("周一 第1节 高数\n周三 第2节 英\(marker)语")
            let grid = Parser.parseGrid([["节次", "周一", "周二"], ["1", "高数", "英\(marker)语"]])
            for parsed in [lines, grid] {
                #expect(parsed.courses.isEmpty)
                #expect(parsed.warnings.first?.contains("UTF-8") == true)
            }
        }
        let input = "\u{FEFF}周一 第1节 \u{200B}高数"
        #expect(Parser.parseLines(input).courses.first?.title == "高数")
    }

    @Test func calendarDatesAreNotNumericCourseTitles() {
        let calendar = [
            ["月", "周", "一", "二", "三", "四", "五", "六", "日"],
            ["9", "1", "1", "2", "3", "4", "5", "6", "7"],
            ["9", "2", "8", "9", "10", "11", "12", "13", "14"]
        ]
        let parsed = Parser.parseGrid(calendar)
        #expect(parsed.courses.isEmpty)
        #expect(parsed.warnings.contains { $0.contains("校历") })
        #expect(!Parser.looksLikeCalendar([["节次", "周一", "周二", "周三"], ["1", "高数 302", "", "英语 201"]]))
    }
}
