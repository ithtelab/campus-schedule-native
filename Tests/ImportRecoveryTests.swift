import Foundation
import Testing
@testable import ScheduleCore

struct ImportRecoveryTests {
    @Test func eveningOnlyGridCanBePreviewedAgainWithoutAnotherLogin() throws {
        let html = """
        <table>
            <tr><th>节次</th><th>周一</th><th>周二</th><th>周三</th></tr>
            <tr><td>第11-12节</td><td>大学英语 B205 1-16周</td><td></td><td></td></tr>
        </table>
        """
        let outcome = AcademicSystemProfile.parsePage(html, totalWeeks: 16)
        #expect(outcome.courses.count == 1)
        #expect(outcome.warnings.isEmpty)
        var preview = ImportPlanner.plan(outcome, existing: [], totalWeeks: 16)
        #expect(!preview.isApplicable)
        let required = try #require(preview.periodRecovery?.requiredCount)
        #expect(required == 12)
        preview.warnings.append("此次只导入课表，未更新自动检查的登录会话。")
        let source = try #require(preview.recoverySource)
        let corrected = ImportPlanner.plan(source, existing: [], totalWeeks: 16, periodCount: required)
        #expect(corrected.courses == outcome.courses)
        #expect(corrected.courses.first?.startPeriod == 11)
        #expect(corrected.courses.first?.endPeriod == 12)
        #expect(corrected.courses.first?.room == "B205")
        #expect(corrected.warnings == ["此次只导入课表，未更新自动检查的登录会话。"])
        #expect(corrected.periodRecovery == nil)
    }

    @Test func recoveredPreviewRechecksConflictsAndExistingSchedules() throws {
        let text = """
        周一 第1-2节 大学英语 B205 1-16周
        周三 第10-11节 物理实验 B208 1-16周
        周三 第11-12节 高等数学 A302 1-18周
        """
        let existing = TimetableTextParser.parseLines("""
        周一 第1-2节 大学英语 B206 1-16周
        周三 第9-10节 工程制图 A201 1-16周
        """, totalWeeks: 16).courses
        let outcome = TimetableTextParser.parseLines(text, totalWeeks: 16)
        let preview = ImportPlanner.plan(outcome, existing: existing, totalWeeks: 16)
        #expect(preview.courses.count == 1)
        #expect(preview.replacedCount == 1)
        #expect(preview.conflicts.isEmpty)
        #expect(preview.periodRecovery?.requiredCount == 12)
        let source = try #require(preview.recoverySource)
        #expect(source == outcome)
        let updated = ImportPlanner.plan(source, existing: existing, totalWeeks: 16, periodCount: 12)
        #expect(updated.courses.count == 3)
        #expect(updated.replacedCount == 1)
        #expect(updated.conflicts.count == 2)
        #expect(updated.conflicts.contains { $0.fromSameImport })
        #expect(updated.conflicts.contains { $0.existingTitle == "工程制图" })
        #expect(updated.warnings.count == 1)
        #expect(updated.warnings.first?.contains("高等数学") == true)
        #expect(updated.warnings.first?.contains("部分周次") == true)
    }

    @Test func previewDetectsRoomChangeEvenWhenCountsAreUnchanged() {
        let source = TimetableTextParser.parseLines("周一 第1-2节 大学英语 B205 1-16周")
        let other = TimetableTextParser.parseLines("周一 第1-2节 大学英语 B206 1-16周")
        let preview = ImportPlanner.plan(source, existing: source.courses, totalWeeks: 16)
        let current = ImportPlanner.plan(.empty, existing: other.courses, totalWeeks: 16)
        #expect(preview.basis != current.basis)
        #expect(preview.basis == ImportPlanner.plan(.empty, existing: source.courses, totalWeeks: 16).basis)
        #expect(preview.basis != ImportPlanner.plan(.empty, existing: source.courses, totalWeeks: 17).basis)
        #expect(preview.basis != ImportPlanner.plan(.empty, existing: source.courses, totalWeeks: 16, periodCount: 12).basis)
    }

    @Test func invalidOrOutOfSemesterRowsDoNotRequestExtraPeriods() {
        let outcome = TimetableTextParser.parseLines("""
        周一 第1节 大学英语 B205 1-16周
        周二 第11-12节 物理实验 17-18周
        周三 第20-21节 高等数学 1-16周
        """, totalWeeks: 16)
        let preview = ImportPlanner.plan(outcome, existing: [], totalWeeks: 16)
        #expect(preview.courses.count == 1)
        #expect(preview.periodRecovery == nil)
        #expect(!preview.warnings.contains { $0.contains("部分周次") })
    }

    @Test func explicitWeeksAreClippedOnceAndAttributedToTheCourse() {
        let parsed = TimetableTextParser.parseTSV("""
        节次\t周一\t周二\t周三
        第1节\t英语 1-17周(双)\t高数 1-17周(单)\t体育 1-16周
        """, totalWeeks: 16)
        let preview = ImportPlanner.plan(parsed, existing: [], totalWeeks: 16)
        #expect(preview.courses.count == 3)
        #expect(preview.courses.first { $0.title == "高数" }?.weeks == [1, 3, 5, 7, 9, 11, 13, 15])
        #expect(preview.warnings.count == 1)
        #expect(preview.warnings.first?.contains("高数") == true)
        #expect(preview.warnings.first?.contains("英语") == false)
        #expect(preview.warnings.first?.contains("体育") == false)
    }

    @Test func normalTextDoesNotDisableAutomaticChecks() {
        let parsed = TimetableTextParser.parseLines("""
        周一 第1节 物理实验 周老师 1-17周(双)
        周三 第2节 高等数学 A302 单周
        周五 第3节 单片机原理 B205 全学期
        周六 第4节 体育
        """, totalWeeks: 16)
        #expect(parsed.courses.count == 4)
        #expect(parsed.warnings.isEmpty)
        #expect(ImportPlanner.plan(parsed, existing: [], totalWeeks: 16).warnings.isEmpty)
    }

    @Test func shareCodesAndEmbeddedSchedulesReportDroppedWeeks() throws {
        let chaoxing = try #require(ShareCodeParser.parse(
            #"{"name":"高数","dayOfWeek":2,"beginNumber":1,"length":2,"weeks":[1,3,22]}"#, totalWeeks: 16))
        let wakeup = try #require(ShareCodeParser.parse(
            #"{"courseName":"高数","day":1,"startNode":0,"step":2,"week":"1,3,22"}"#, totalWeeks: 16))
        let embedded = AcademicSystemProfile.parsePage(
            #"<script>var kbList = [{"kcmc":"高数","xqj":1,"jcs":1,"jce":2,"zcd":"1,3,22周"}];</script>"#,
            totalWeeks: 16)
        let raw = TimetableTextParser.parseLines("周一 第1-2节 高数 1,3,22周", totalWeeks: 24)
        for outcome in [chaoxing, wakeup, embedded, raw] {
            let preview = ImportPlanner.plan(outcome, existing: [], totalWeeks: 16)
            #expect(preview.courses.first?.weeks == [1, 3])
            #expect(preview.warnings.count == 1)
            #expect(preview.warnings.first?.contains("高数") == true)
            #expect(preview.warnings.first?.contains("部分周次") == true)
        }
    }

    @Test func validShareCodesAndEmbeddedSchedulesKeepEmptyWarnings() throws {
        let code = try #require(ShareCodeParser.parse(
            #"{"name":"英语","dayOfWeek":2,"beginNumber":1,"length":2,"weeks":[1,3,16]}"#, totalWeeks: 16))
        let page = AcademicSystemProfile.parsePage(
            #"<script>var kbList = [{"kcmc":"英语","xqj":1,"jcs":1,"jce":2,"zcd":"1-17周(双)"}];</script>"#,
            totalWeeks: 16)
        #expect(code.courses.count == 1)
        #expect(code.warnings.isEmpty)
        #expect(page.courses.count == 1)
        #expect(page.warnings.isEmpty)
    }

    @Test func periodSuggestionsStayOnTheSameDay() throws {
        let first = try #require(PeriodSuggestion.next(after: nil))
        #expect(first.start == "08:00")
        let evening = try #require(PeriodSuggestion.next(after: "20:35"))
        #expect(evening.start == "20:40")
        #expect(evening.end == "21:25")
        #expect(PeriodSuggestion.next(after: "23:09")?.end == "23:59")
        #expect(PeriodSuggestion.next(after: "23:10") == nil)
        #expect(PeriodSuggestion.next(after: "23:59") == nil)
        #expect(PeriodSuggestion.next(after: "not a time") == nil)
    }
}
