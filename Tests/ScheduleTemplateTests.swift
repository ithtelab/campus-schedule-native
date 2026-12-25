import Foundation
import Testing
@testable import ScheduleCore

struct ScheduleTemplateTests {
    private let student = ["课程名称", "星期", "开始节", "结束节", "周次", "教师", "地点"]
    private let teacher = ["课程名称", "教学班", "星期", "开始节", "结束节", "周次", "地点", "校区", "教学任务编号"]

    @Test func emptyTemplatesOnlyContainTheMatchingHeader() throws {
        #expect(ScheduleTemplate.header(for: .student) == student)
        #expect(ScheduleTemplate.header(for: .teacher) == teacher)
        for format in ScheduleTemplate.Format.allCases {
            let studentFile = try ScheduleTemplate.data(for: .student, format: format)
            let teacherFile = try ScheduleTemplate.data(for: .teacher, format: format)
            if format == .xlsx {
                let studentSheets = try SchoolWorkbook.read(studentFile)
                let teacherSheets = try SchoolWorkbook.read(teacherFile)
                #expect(studentSheets.map(\.tsv) == [student.joined(separator: "\t")])
                #expect(teacherSheets.map(\.tsv) == [teacher.joined(separator: "\t")])
                #expect(throws: TeachingImport.Issue.self) { try ScheduleTemplate.teacherText(fromXLSX: teacherFile) }
            } else {
                let delimiter = format == .csv ? "," : "\t"
                #expect(studentFile == Data(("\u{FEFF}" + student.joined(separator: delimiter) + "\r\n").utf8))
                #expect(teacherFile == TeachingImport.template(tabSeparated: format == .tsv))
                do {
                    _ = try TeachingImport.parse(TeachingImport.decoded(studentFile), totalWeeks: 16, periodCount: 10)
                    Issue.record("空白学生模板应提示切换身份")
                } catch let issue as TeachingImport.Issue {
                    #expect(issue.message.contains("我上课"))
                }
            }
        }
    }

    @Test func excelKeepsTextFormattingAndFrozenHeaderWithoutSampleRows() throws {
        let data = try ScheduleTemplate.data(for: .teacher, format: .xlsx)
        // The native writer uses STORE, so these checks also cover blank cells on the very last input row.
        for fragment in [#"state="frozen""#, #"topLeftCell="A2""#, #"numFmtId="49""#,
                         #"sqref="C2:C401""#, #"<c r="F2" s="3"/>"#, #"<c r="I401" s="3"/>"#] {
            #expect(data.range(of: Data(fragment.utf8)) != nil)
        }
    }

    @Test(arguments: ScheduleTemplate.Format.allCases)
    func studentEditsSurviveReimportAndMissingTrailingCells(_ format: ScheduleTemplate.Format) throws {
        func read(_ rows: [[String]]) throws -> ParseOutcome {
            let data = try ScheduleTemplate.data(for: .student, format: format, rows: rows)
            let text = format == .xlsx
                ? try #require(SchoolWorkbook.read(data).first).tsv : String(decoding: data, as: UTF8.self)
            return try #require(try StudentTableImport.parse(text, totalWeeks: 16))
        }
        let original = ["设计 & 工艺, \"A\" <B>", "周五", "3", "4", "1-8周（单）", "李老师", "302"]
        let first = try read([original])
        #expect(first.courses == [ParsedCourse(title: original[0], teacher: "李老师", room: "302", weekday: 4,
                                               startPeriod: 3, endPeriod: 4, weeks: [1, 3, 5, 7])])
        let repeated = ImportPlanner.plan(first, existing: first.courses, totalWeeks: 16)
        #expect(repeated.unchangedCount == 1 && repeated.addedCount == 0)
        var edited = original
        edited[6] = "艺术楼 401"
        let next = try read([edited, ["大学英语", "周日", "1", "2", "双周"]])
        let plan = ImportPlanner.plan(next, existing: first.courses, totalWeeks: 16)
        #expect(plan.updatedCount == 1 && plan.addedCount == 1)
        let sunday = try #require(plan.courses.first { $0.weekday == 6 })
        #expect(sunday.weeks == [2, 4, 6, 8, 10, 12, 14, 16])
        #expect(sunday.teacher.isEmpty && sunday.room.isEmpty)
    }

    @Test(arguments: ScheduleTemplate.Format.allCases)
    func teachingRowsKeepNumbersAndExtendWeeksWithoutDuplicates(_ format: ScheduleTemplate.Format) throws {
        func read(_ rows: [[String]]) throws -> [TeachingImportRow] {
            let data = try ScheduleTemplate.data(for: .teacher, format: format, rows: rows)
            let text = format == .xlsx
                ? try ScheduleTemplate.teacherText(fromXLSX: data) : try TeachingImport.decoded(data)
            return try TeachingImport.parse(text, totalWeeks: 16, periodCount: 10)
        }
        let original = ["设计, \"A\" & <B>", "一班/二班", "周三", "1", "2", "1", "3", "南校区", "000151"]
        let first = try read([original])
        let row = try #require(first.first)
        #expect(row.teaching == TeachingAssignment(groups: ["一班", "二班"], campus: "南校区", taskCode: "000151"))
        #expect(row.course.title == original[0] && row.course.room == "3" && row.course.weeks == [1])
        let repeated = try TeachingImport.changes(for: first, existing: first)
        #expect(repeated.isEmpty && repeated.skipped == 1)
        var edited = original
        edited[5] = "1、3、5"
        let next = try read([edited, ["物理", "三班", "7", "3", "4", "每周", "304"]])
        let changes = try TeachingImport.changes(for: next, existing: first)
        #expect(changes.extensions.map(\.addedWeeks) == [[3, 5]])
        let added = try #require(changes.additions.first)
        #expect(added.course.room == "304" && added.course.weeks == Set(1...16))
        #expect(added.teaching.taskCode.isEmpty && added.teaching.campus.isEmpty)
    }

    @Test func teachingImportRejectsStudentFilesInvalidWorkbooksAndAmbiguousSheets() throws {
        let studentFile = try ScheduleTemplate.data(for: .student, format: .xlsx,
                                                    rows: [["声乐", "周一", "1", "1", "每周"]])
        do {
            _ = try ScheduleTemplate.teacherText(fromXLSX: studentFile)
            Issue.record("不应将学生课表解释成授课安排")
        } catch let issue as TeachingImport.Issue {
            #expect(issue.message.contains("我上课"))
        }
        #expect(throws: TeachingImport.Issue.self) { try ScheduleTemplate.teacherText(fromXLSX: Data("CSV".utf8)) }
        let text = "声乐\t一班\t周一\t1\t1\t每周\t304"
        let first = SchoolWorkbook.Sheet(name: "春季", tsv: text, warnings: [])
        let second = SchoolWorkbook.Sheet(name: "秋季", tsv: text, warnings: [])
        let warning = SchoolWorkbook.Sheet(name: "春季", tsv: text, warnings: ["已跳过含公式的工作表。"])
        #expect(throws: TeachingImport.Issue.self) { try ScheduleTemplate.teacherText(from: [first, second]) }
        #expect(throws: TeachingImport.Issue.self) { try ScheduleTemplate.teacherText(from: [warning]) }
    }

    @Test func teachingWorkbookStillUsesTheSelectedSemesterAndItsRecoveryFlow() throws {
        let file = try ScheduleTemplate.data(for: .teacher, format: .xlsx,
                                             rows: [["物理", "二班", "周一", "9", "11", "1-18", "204"]])
        let text = try ScheduleTemplate.teacherText(fromXLSX: file)
        do {
            _ = try TeachingImport.parse(text, totalWeeks: 12, periodCount: 8)
            Issue.record("超出原学期时应先核对周次和作息")
        } catch let issue as TeachingImport.Issue {
            #expect(issue.line == 2)
            #expect(issue.recovery == TeachingImport.Recovery(totalWeeks: 18, periodCount: 11))
        }
    }

    @Test func finalEditableExcelRowAndAllTermBoundariesSurvive() throws {
        let rows = (1...400).map { ["校本课\($0)", "一班", "周日", "20", "20", "53", "03"] }
        let file = try ScheduleTemplate.data(for: .teacher, format: .xlsx, rows: rows)
        let text = try ScheduleTemplate.teacherText(fromXLSX: file)
        let parsed = try TeachingImport.parse(text, totalWeeks: 53, periodCount: 20)
        #expect(parsed.count == 400)
        let last = try #require(parsed.last)
        #expect(last.line == 401)
        #expect(last.course == ParsedCourse(title: "校本课400", room: "03", weekday: 6,
                                             startPeriod: 20, endPeriod: 20, weeks: [53]))
    }

    @Test func rejectFormulasAmbiguousControlsAndOversizeInputs() throws {
        let valid = ["英语", "周一", "1", "2", "1-8"]
        for format in ScheduleTemplate.Format.allCases {
            for title in ["=1+2", "　＝2", " +1", "-cmd", "@SUM", "A\tB", "A\nB", "C\u{0}", String(repeating: "a", count: 4_097)] {
                let row = [title] + valid.dropFirst()
                #expect(throws: TeachingImport.Issue.self) {
                    try ScheduleTemplate.data(for: .student, format: format, rows: [row])
                }
            }
            for rows in [[["空列"]], Array(repeating: valid, count: 401)] {
                #expect(throws: TeachingImport.Issue.self) {
                    try ScheduleTemplate.data(for: .student, format: format, rows: rows)
                }
            }
        }
        #expect(throws: TeachingImport.Issue.self) {
            try ScheduleTemplate.data(for: .student, format: .xlsx, rows: [valid + ["_x000A_"]])
        }
        // 单元格各自没有超限，但加上双引号转义后会超过导入器的 1 MB 总上限。
        let long = valid + [String(repeating: "\"", count: 1_500)]
        #expect(throws: TeachingImport.Issue.self) {
            try ScheduleTemplate.data(for: .student, format: .xlsx, rows: Array(repeating: long, count: 400))
        }
    }
}
