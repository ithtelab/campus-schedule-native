import Foundation
import Testing
@testable import ScheduleCore

struct ImportInputValidationTests {
    @Test func sparseClipboardKeepsLeadingAndInteriorEmptyColumns() {
        let text = "\t周一\t周二\t周三\t周四\r\n第1节\t\t\t大学英语\t\r\n第3-4节\t物理实验\t\t\t高等数学"
        let parsed = TimetableTextParser.parseTSV(text)
        #expect(parsed.courses.map(\.weekday) == [2, 0, 3])
        #expect(parsed.courses.map(\.title) == ["大学英语", "物理实验", "高等数学"])
        #expect(TimetableTextParser.parseTSV("周一 第1节 物理实验") == .empty)
        let line = "周三\t第1节\t物理实验"
        #expect(TimetableTextParser.parseTSV(line) == .empty)
        #expect(TimetableTextParser.parseLines(line).courses.first?.weekday == 2)
    }

    @Test func distinctTeachersReachConflictReviewAndTrueDuplicatesAreRemoved() {
        let parsed = TimetableTextParser.parseLines("""
        周五 第1-2节 物理实验 周老师 实验楼502 1-16周
        周五 第1-2节 物理实验 张老师 实验楼502 1-16周
        周五 第1-2节 物理实验 周老师 实验楼502 1-16周
        """)
        #expect(parsed.courses.map(\.teacher) == ["周老师", "张老师"])
        #expect(parsed.courses.first?.room == "实验楼502")
        let plan = ImportPlanner.plan(parsed, existing: [], totalWeeks: 20)
        #expect(plan.courses.isEmpty)
        #expect(plan.warnings.contains { $0.contains("教师") })
    }

    @Test func titleAndRoomAreNotWeekMarkers() {
        let cell = TimetableTextParser.parseCourseCell("单片机原理\n周老师\n1-201\n双周", totalWeeks: 4)
        #expect(cell?.title == "单片机原理")
        #expect(cell?.teacher == "周老师")
        #expect(cell?.room == "1-201")
        #expect(cell?.weeks == [2, 4])
        #expect(TimetableTextParser.parseCourseCell("实验设计\n实验502")?.room == "实验502")
        #expect(TimetableTextParser.parseCourseCell("实验设计\n19-20周", totalWeeks: 18) == nil)
        #expect(TimetableTextParser.parseCourseCell("实验设计\n第1-2节1-8周(单)")?.weeks == [1, 3, 5, 7])
    }

    @Test func shareNumericFieldsRejectBooleansFractionsAndUnrepresentableIntegers() throws {
        let json = """
        [
          {"name":"星期极值","dayOfWeek":\(Int.min),"beginNumber":1,"length":2},
          {"name":"节次极值","dayOfWeek":1,"beginNumber":\(Int.max),"length":1},
          {"name":"时长极值","dayOfWeek":1,"beginNumber":1,"length":"\(Int.max)"},
          {"name":"超大浮点","dayOfWeek":1e70,"beginNumber":1,"length":2},
          {"name":"布尔","dayOfWeek":true,"beginNumber":1,"length":1},
          {"name":"非整数","dayOfWeek":1.2,"beginNumber":1,"length":1},
          {"name":"末节","dayOfWeek":7,"beginNumber":"20","length":1.0}
        ]
        """
        let parsed = try #require(ShareCodeParser.parse(json))
        #expect(parsed.courses.map(\.title) == ["末节"])
        #expect(parsed.courses.first?.endPeriod == 20)
        #expect(!parsed.warnings.isEmpty)
    }

    @Test func wakeUpDefaultsOnlyMissingStep() throws {
        let json = """
        {"courses":[
          {"courseName":"错误星期","day":"\(Int.min)","startNode":0},
          {"courseName":"错误开始","day":1,"startNode":\(Int.max)},
          {"courseName":"错误长度","day":1,"startNode":1,"step":\(Int.max)},
          {"courseName":"非法时长","day":1,"startNode":1,"step":"?"},
          {"courseName":"零节","day":1,"startNode":1,"step":0},
          {"courseName":"正常","day":1,"startNode":0}
        ]}
        """
        let parsed = try #require(ShareCodeParser.parse(json))
        #expect(parsed.courses == [ParsedCourse(title: "正常", weekday: 0, startPeriod: 1, endPeriod: 2)])
        #expect(!parsed.warnings.isEmpty)
    }

    @Test func shareWeeksNeverExpandInvalidDataIntoAnEntireTerm() throws {
        let json = """
        {"data":[
          {"name":"缺省","dayOfWeek":1,"beginNumber":1,"length":2},
          {"name":"裁剪","dayOfWeek":2,"beginNumber":1,"length":2,"weeks":[1,"3",22]},
          {"name":"空集合","dayOfWeek":3,"beginNumber":1,"length":2,"weeks":[]},
          {"name":"越界","dayOfWeek":4,"beginNumber":1,"length":2,"weeks":"21-30"},
          {"name":"未知","dayOfWeek":5,"beginNumber":1,"length":2,"weeks":"未知周"},
          {"name":"奇数","dayOfWeek":6,"beginNumber":1,"length":2,"weeks":"1-6周(单)"}
        ]}
        """
        let parsed = try #require(ShareCodeParser.parse(json))
        #expect(parsed.courses.map(\.title) == ["缺省", "裁剪", "奇数"])
        #expect(parsed.courses.map(\.weeks) == [Set<Int>(), [1, 3], [1, 3, 5]])
        #expect(!parsed.warnings.isEmpty)
        let invalid = try #require(ShareCodeParser.parse(#"{"courseName":"课","day":1,"startNode":0,"week":0}"#))
        #expect(invalid.courses.isEmpty && !invalid.warnings.isEmpty)
    }

    @Test func embeddedNumbersValidatedBeforeDayOffsetAndDefaultPeriod() throws {
        let json = """
        [
          {"kcmc":"星期极值","xqj":"\(Int.min)","jcs":1},
          {"kcmc":"节次极值","xqj":1,"jcs":\(Int.max)},
          {"kcmc":"非法节次","xqj":1,"jcs":1,"jce":1e80},
          {"kcmc":"非法周次","xqj":1,"jcs":1,"zcd":[false,true]},
          {"kcmc":"正常","xqj":1,"jcs":19,"zcd":"1-3"}
        ]
        """
        let parsed = try #require(AcademicSystemProfile.courses(fromEmbeddedJSON: json, totalWeeks: 20))
        #expect(parsed.courses == [ParsedCourse(title: "正常", weekday: 0, startPeriod: 19, endPeriod: 20,
                                              weeks: [1, 2, 3])])
        #expect(!parsed.warnings.isEmpty)
    }
}
