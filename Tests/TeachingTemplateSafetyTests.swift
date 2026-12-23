import Foundation
import Testing
@testable import ScheduleCore

struct TeachingTemplateSafetyTests {
    private let header = "课程名称,教学班,星期,开始节,结束节,周次,地点,校区,教学任务编号\r\n"
    private let shifted = "数学,甲班,周一,1,2,1,3,5,A101"

    private func rows(_ source: String, weeks: Int = 20) throws -> [TeachingImportRow] {
        try TeachingImport.parse(source, totalWeeks: weeks, periodCount: 10)
    }

    private func failure(_ source: String) throws -> TeachingImport.Issue {
        do {
            _ = try rows(source)
            Issue.record("Expected the entire template to be rejected")
            return TeachingImport.Issue("unexpected success")
        } catch let error as TeachingImport.Issue {
            return error
        }
    }

    @Test func unquotedWeekListCannotShiftIntoRoomCampusOrCode() throws {
        for input in [shifted, "数学,甲班,周一,1,2,1,3,A101",
                      "数学,甲班,周一,1,2,1-4,7-9,A101,东区",
                      "数学,甲班,周一,1,2,１,３,５,A101"] {
            let problem = try failure(input)
            #expect(problem.line == 1)
            #expect(problem.message.contains("1、3、5"))
            #expect(problem.message.contains("双引号"))
            #expect(problem.recovery == nil)
        }
        let source = header + "\"晚课\",\"甲班\r\n乙班\",周一,11,12,1-22,B205\r\n\r\n" + shifted
        let problem = try failure(source)
        #expect(problem.line == 5)
        #expect(problem.recovery == nil)
        #expect(try failure(header + shifted + ",东区,T01").line == 2)
    }

    @Test func safeWeekListsAndNumericRoomsKeepTheirMeaning() throws {
        for weeks in ["1、3、5", "\"1,3,5\"", "1，3，5"] {
            let row = try #require(rows("数学,甲班,周一,1,2,\(weeks),A101").first)
            #expect(row.course.weeks == [1, 3, 5])
            #expect(row.course.room == "A101")
            #expect(row.teaching == TeachingAssignment(groups: ["甲班"]))
        }
        let plain = try #require(rows("数学,甲班,周一,1,2,1,3").first)
        #expect(plain.course.room == "3")
        let room = try #require(rows(header + "数学,甲班,周一,1,2,1-16,302,东区,T01").first)
        #expect(room.course.room == "302")
        #expect(room.line == 2)
        for input in ["数学,甲班,周一,1,2,1,\"3\",5,A101", "数学,甲班,周一,1,2,\"1\",3,5,A101",
                      shifted.replacingOccurrences(of: ",", with: "\t")] {
            let row = try #require(rows(input).first)
            #expect(row.course.weeks == [1])
            #expect(row.course.room == "3")
            #expect(row.teaching.campus == "5")
            #expect(row.teaching.taskCode == "A101")
        }
    }

    @Test func standardFilesAndReorderedHeadersStillMapByColumn() throws {
        let csv = header + "设计基础,2401/2402,周二,3,4,1-16,B205,东区,T01\r\n"
            + "线性代数,2403,周四,5,6,1、3、5、7,C103,西区,T02\r\n"
        let parsed = try rows("\u{FEFF}" + csv)
        let tsv = try rows(csv.replacingOccurrences(of: ",", with: "\t"))
        #expect(parsed == tsv)
        try #require(parsed.count == 2)
        #expect(parsed[0].teaching.groups == ["2401", "2402"])
        #expect(parsed[1].course.weeks == [1, 3, 5, 7])
        let reordered = "班级,课程,周次,开始节,结束节,星期,教室,校区,教学任务编号\n"
        let one = try #require(rows(reordered + "甲,语文,1-8,1,2,周三,101,东区,T01").first)
        #expect(one.course.weekday == 2)
        #expect(one.course.room == "101")
        #expect(try failure("班级,课程,星期,开始节,结束节,周次,教室,校区,教学任务编号\n"
            + "甲,语文,周三,1,2,1,3,5,A101").line == 2)
    }

    @Test func duplicateRowsAndSubsetsAreIdempotent() throws {
        let original = try rows("数学,甲/乙,周一,1,2,1-16,A101,东区,T01")
        let repeated = try rows("数学,乙/甲,周一,1,2,1-16,A101,东区,T01\n数学,甲/乙,周一,1,2,1、3、5,A101")
        let result = try TeachingImport.changes(for: repeated, existing: original)
        #expect(result.isEmpty)
        #expect(result.skipped == 2)
        let first = try TeachingImport.changes(for: original + repeated, existing: [])
        #expect(first.additions == original)
        #expect(first.extensions.isEmpty)
        #expect(first.skipped == 2)
    }

    @Test func splitAssignmentsCannotBeJoinedUnderAnArbitraryCourseID() throws {
        let existing = try rows("数学,甲,周一,1,2,1-8,A101\n数学,甲,周一,1,2,9-16,A101")
        let repeated = try rows("数学,甲,周一,1,2,1-16,A101")
        let result = try TeachingImport.changes(for: repeated, existing: existing)
        #expect(result.isEmpty)
        #expect(result.skipped == 1)
        let extended = try rows("数学,甲,周一,1,2,1-20,A101")
        #expect(throws: TeachingImport.Issue.self) {
            try TeachingImport.changes(for: extended, existing: existing)
        }
        let targeted = try rows("数学,甲,周一,1,2,9-20,A101")
        let extensionOnly = try TeachingImport.changes(for: targeted, existing: existing)
        #expect(extensionOnly.extensions.first?.index == 1)
        #expect(extensionOnly.extensions.first?.addedWeeks == Set(17...20))
        #expect(extensionOnly.additions.isEmpty)
    }

    @Test func expandedCalendarOnlyAddsNewWeeksToTheMatchedAssignment() throws {
        let existing = try rows("数学,丙,周一,1,2,每周,B205\n数学,甲/乙,周一,1,2,每周,A101,东区,T01", weeks: 16)
        let input = try rows(header + "数学,乙/甲,周一,1,2,1-18,A101\r\n数学,乙/甲,周一,1,2,每周,A101", weeks: 22)
        let changes = try TeachingImport.changes(for: input, existing: existing)
        #expect(!changes.isEmpty)
        #expect(changes.additions.isEmpty)
        #expect(changes.skipped == 1)
        try #require(changes.extensions.count == 1)
        let change = changes.extensions[0]
        #expect(change.index == 1)
        #expect(change.row.line == 3)
        #expect(change.originalWeeks == Set(1...16))
        #expect(change.addedWeeks == Set(17...22))
        #expect(change.row.course.weeks == Set(1...22))
        #expect(change.row.teaching == existing[1].teaching)
        #expect(existing[1].course.weeks == Set(1...16))
        let journal = TeachingRecord(courseID: "original", week: 8, topic: "期中复习")
        #expect(TeachingRecord.isValid([journal], role: .teacher, weeksByCourse: ["original": change.row.course.weeks]))
        let repeated = try TeachingImport.changes(for: input, existing: [existing[0], change.row])
        #expect(repeated.isEmpty)
        #expect(repeated.skipped == 2)
    }

    @Test func reorderedGroupsCannotOverwriteDifferentTasksOrPartiallyOverlappingWeeks() throws {
        let existing = try rows("数学,甲/乙,周一,1,2,8-9,A101,东区,T01")
        for row in ["数学,乙/甲,周一,1,2,9-10,A101,东区,T01",
                    "数学,甲/乙,周一,1,2,8-10,A102,东区,T01",
                    "数学,甲/乙,周一,1,2,8-10,A101,西区,T01",
                    "数学,甲/乙,周一,1,2,8-10,A101,东区,T02",
                    "数学,甲,周一,1,2,8-10,A101",
                    "数学,甲,周一,1,2,8-10,A101,东区,T01"] {
            let batch = try rows(header + "数学,甲/乙,周二,1,2,8-9,A101,东区,T01\r\n" + row)
            do {
                _ = try TeachingImport.changes(for: batch, existing: existing)
                Issue.record("A conflicting teaching row was accepted")
            } catch let issue as TeachingImport.Issue {
                #expect(issue.line == 3)
                #expect(issue.message.contains("数学"))
            }
        }
        let distinct = try rows("数学,甲/乙,周二,1,2,8-9,A101,东区,T01\n数学,丙,周一,1,2,8-9,A101,东区,T02")
        let changes = try TeachingImport.changes(for: distinct, existing: existing)
        #expect(changes.additions == distinct)
        #expect(changes.extensions.isEmpty)
    }

    @Test func encodingReplacementCharactersDoNotReachPreview() throws {
        let input = "数\u{FFFD}学,甲班,周一,1,2,1-16,A101"
        #expect(try failure(input).message.contains("UTF-8"))
        #expect(throws: TeachingImport.Issue.self) { try TeachingImport.decoded(Data(input.utf8)) }
    }
}
