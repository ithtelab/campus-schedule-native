import Foundation
import Testing
@testable import ScheduleCore

/// 合成页面只验证本机解析和来源门槛，不代表任何学校已通过登录或自动更新验证。
struct AcademicPageAccuracyTests {
    private let header = "<tr><th>节次</th><th>周一</th><th>周二</th><th>周三</th></tr>"
    private let oldScript = #"<script>var kbList=[{"kcmc":"旧课","xqj":1,"jcs":1,"jce":2,"zcd":"1-8周"}];</script>"#
    private let packet = #"{"studentId":"S42","termId":"2026-1","courses":[{"teachingTaskId":"Task-A","kcmc":"高等数学","xqj":1,"jcs":1,"jce":2,"zcd":"1-16","xm":"陈老师","cdmc":"A302"}]}"#

    private func grid(_ cells: String, attributes: String = "") -> String {
        "<table \(attributes)>\(header)<tr><td>1</td>\(cells)</tr></table>"
    }

    private func parse(_ html: String) -> ParseOutcome {
        AcademicSystemProfile.parsePage(html, totalWeeks: 20)
    }

    @Test func hiddenTablesAndAncestorsNeverCompeteWithTheVisibleTimetable() {
        let active = grid("<td>新课</td>")
        let older = "<td>旧课甲</td><td>旧课乙</td>"
        for attribute in [
            "hidden", #"hidden="false""#, "ARIA-HIDDEN='TRUE'", "style='DISPLAY : none !important;'",
            "style='visibility:collapse'", "style='visibility:hidden'", "style='opacity: 0.0'",
            "style='content-visibility:hidden'"
        ] {
            let html = grid(older, attributes: attribute) + active + "<section \(attribute)>\(grid(older))</section>"
            #expect(HTMLTableExtractor.extractTables(from: html).count == 1)
            #expect(parse(html).courses.map(\.title) == ["新课"])
        }
        let visible = grid("<td>英语</td>", attributes: #"aria-hidden="false" data-hidden="true" title="1 > 0 hidden""#)
        #expect(parse(visible).courses.map(\.title) == ["英语"])
        for tag in ["details", "dialog"] {
            let collapsed = "<\(tag)>\(grid(older))</\(tag)>"
            #expect(parse(collapsed + active).courses.map(\.title) == ["新课"])
            #expect(parse("<\(tag) open>\(active)</\(tag)>").courses.map(\.title) == ["新课"])
        }
        let css = "<style>/* 旧学期 */ .old, table#other { display: none !important }</style>"
        let offline = css + "<div class='pane old'>\(grid(older))</div>" + grid(older, attributes: "id=other") + active
        #expect(parse(offline).courses.map(\.title) == ["新课"])
        let printOnly = "<style media='print'>.week { display:none }</style>" + grid("<td>体育</td>", attributes: "class=week")
        #expect(parse(printOnly).courses.map(\.title) == ["体育"])
    }

    @Test func hiddenCellsKeepTheirColumnAndDoNotLeakTextOrRows() throws {
        let html = """
        <table>\(header)
          <tr hidden><td>1</td><td>旧课</td></tr>
          <tr><td>2</td><td hidden>旧课甲</td><td style="display:none">旧课乙</td>
            <td><span hidden>旧课丙</span><div>英语</div><div>1-8周</div></td></tr>
        </table>
        """
        let outcome = parse(html)
        let course = try #require(outcome.courses.first)
        #expect(outcome.courses.count == 1)
        #expect(course.title == "英语" && course.weekday == 2)
        #expect(course.startPeriod == 2 && course.weeks == Set(1...8))
    }

    @Test func textIsDecodedOnceAndIncompleteMarkupCannotBecomeASchedule() {
        #expect(HTMLTableExtractor.decodeEntities("&#x4E2D;&#25991; &amp;lt; &#38;gt;") == "中文 &lt; &gt;")
        let corrupt = parse(grid("<td>高\u{fffd}数</td>"))
        #expect(corrupt.courses.isEmpty)
        #expect(corrupt.warnings.first?.contains("UTF-8") == true)
        let truncated = parse(oldScript + "<table>\(header)<tr><td>1</td><td>数学</td>")
        #expect(truncated.courses.isEmpty)
        #expect(truncated.warnings.first?.contains("完整") == true)
        #expect(parse(oldScript.replacingOccurrences(of: "</script>", with: "")).courses.isEmpty)
    }

    @Test func inertScriptsAndCommentsCannotOverrideVisibleLines() {
        let line = "<div>周三 第3节 新课 1-8周</div>"
        let script = oldScript.replacingOccurrences(of: "<script>", with: "").replacingOccurrences(of: "</script>", with: "")
        for inactive in [
            "<!--\(oldScript)-->", "<div hidden>\(oldScript)</div>", "<template>\(oldScript)</template>",
            "<noscript>\(oldScript)</noscript>", "<textarea>\(oldScript)</textarea>",
            "<script>// \(script)\n</script>", "<script>/* \(script) */</script>",
            "<script>let sample = '\(script)'</script>", "<script type='text/plain'>\(script)</script>"
        ] {
            #expect(AcademicSystemProfile.embeddedJSON(from: inactive).isEmpty)
            #expect(parse(inactive + line).courses.map(\.title) == ["新课"])
        }
        let config = parse(#"<script type="application/json">{"theme":"dark"}</script>"# + line)
        #expect(config.courses.map(\.title) == ["新课"])
        #expect(!config.warnings.isEmpty)
        let conflict = parse(oldScript + line)
        #expect(conflict.courses.map(\.title) == ["新课"])
        #expect(conflict.warnings.contains { $0.contains("不一致") })
        let spans = "<div><span>周三</span><span>第3节</span><span>英语 1-8周</span></div>"
        #expect(parse(spans).courses.map(\.title) == ["英语"])
    }

    @Test func frameSnapshotsRespectVisibilityAndDoNotParseFallbackHTML() {
        let active = grid("<td>新课</td>")
        let older = grid("<td>旧课甲</td><td>旧课乙</td>")
        let child = "<html><body>\(older)</body></html>"
        let legacy = "<html><body>\(active)<iframe hidden src='/sub'></iframe></body></html>\n" + child
        #expect(parse(legacy).courses.map(\.title) == ["新课"])
        for dimension in ["width='0'", "height=0"] {
            #expect(parse(legacy.replacingOccurrences(of: "hidden", with: dimension)).courses.map(\.title) == ["新课"])
        }
        let visible = "<html><body><iframe src='/sub'></iframe></body></html>\n" + child
        #expect(parse(visible).courses.map(\.title) == ["旧课甲", "旧课乙"])
        let mixed = "<html><body><iframe hidden data-frame-skipped></iframe><iframe src='/sub'></iframe></body></html>\n" + child
        #expect(parse(mixed).courses.map(\.title) == ["旧课甲", "旧课乙"])
        let inaccessible = parse("<iframe src='https://other.invalid/sub'>\(older)</iframe>")
        #expect(inaccessible.courses.isEmpty)
        #expect(inaccessible.warnings.first?.contains("导出") == true)
    }

    @Test func differentTablesRequireChoiceEvenWhenCountsDiffer() {
        let first = grid("<td>高数</td><td>英语</td>")
        for second in [grid("<td>体育</td><td>化学</td>"), grid("<td>体育</td>")] {
            let html = first + second
            let choices = AcademicSystemProfile.pageCandidates(html, totalWeeks: 20)
            #expect(choices.map { $0.courses.first?.title } == ["高数", "体育"])
            #expect(choices.allSatisfy { $0.warnings.first?.contains("不启用自动检查") == true })
            #expect(parse(html).courses.isEmpty)
            #expect(parse(html).warnings.first?.contains("选择") == true)
        }
        #expect(parse(first + first) == parse(first))
        let secondScript = oldScript.replacingOccurrences(of: "旧课", with: "新课")
        #expect(AcademicSystemProfile.pageCandidates(oldScript + secondScript, totalWeeks: 20).count == 2)
        #expect(parse(oldScript + secondScript).courses.isEmpty)
    }

    @Test func namedCourseListsUseColumnMappingAndCompeteWithOtherVisibleTimetables() throws {
        let html = """
        <table><tr><th colspan='6'>本学期</th></tr>
        <tr><th>课程名称</th><th>教师</th><th>星期</th><th>节次</th><th>教室</th><th>周次</th></tr>
        <tr><td>数学</td><td></td><td>周三</td><td>第3-4节</td><td>302</td><td>1、3、5</td></tr></table>
        """
        let listed = parse(html)
        let course = try #require(listed.courses.first)
        #expect(listed.warnings.isEmpty)
        #expect(course.title == "数学" && course.teacher.isEmpty && course.room == "302")
        #expect(course.weekday == 2 && course.startPeriod == 3 && course.endPeriod == 4)
        #expect(course.weeks == [1, 3, 5])
        let gridAndList = html + grid("<td>英语</td>")
        #expect(parse(gridAndList).courses.isEmpty)
        #expect(AcademicSystemProfile.pageCandidates(gridAndList, totalWeeks: 20).count == 2)
        let shifted = html.replacingOccurrences(of: "<td></td>", with: "")
        let invalid = parse(oldScript + shifted)
        #expect(invalid.courses.isEmpty)
        #expect(invalid.warnings.contains { $0.contains("第 3 行") })
        let unmapped = html.replacingOccurrences(of: "教室", with: "未知字段")
        #expect(parse(unmapped).warnings.contains { $0.contains("第 5 列") })
        let numeric = html.replacingOccurrences(of: "周三", with: "2")
        #expect(AcademicSystemProfile.parsePage(numeric, totalWeeks: 20, numbering: .mondayZero).courses.first?.weekday == 2)
    }

    @Test func anAcademicCalendarCannotBecomeNumericCoursesOrExposeOldScriptData() {
        let calendar = """
        <table><tr><th>月</th><th>周次</th><th>一</th><th>二</th><th>三</th><th>四</th><th>五</th></tr>
        <tr><td rowspan="2">9</td><td>1</td><td>1</td><td>2</td><td>3</td><td>4</td><td>5</td></tr>
        <tr><td>2</td><td>8</td><td>9</td><td>10</td><td>11</td><td>12</td></tr></table>
        """
        for html in [calendar, oldScript + calendar] {
            let outcome = parse(html)
            #expect(outcome.courses.isEmpty)
            #expect(outcome.warnings.first?.contains("校历") == true)
        }
        let timetable = grid("<td>高数 张老师 A301 1-8周</td>")
        #expect(parse(calendar + timetable).courses.map(\.title) == ["高数"])
    }

    @Test func mergedCellPreservesBothWeekPatternsAndItsRealPeriodBounds() throws {
        let html = """
        <table>\(header)<tbody>
        <tr><td>1</td><td rowspan="2"><div>高数 张老师 A101 单周</div><div>英语 李老师 B202 双周</div></td><td></td></tr>
        <tr><td>2</td><td></td><td>体育 1-8周</td></tr></tbody></table>
        """
        let courses = parse(html).courses
        #expect(courses.count == 3)
        let math = try #require(courses.first { $0.title == "高数" })
        let english = try #require(courses.first { $0.title == "英语" })
        #expect(math.startPeriod == 1 && math.endPeriod == 2 && math.weekday == 0)
        #expect(english.startPeriod == 1 && english.endPeriod == 2 && english.weekday == 0)
        #expect(math.weeks == Set(stride(from: 1, through: 19, by: 2)))
        #expect(english.weeks == Set(stride(from: 2, through: 20, by: 2)))
        let sport = try #require(courses.first { $0.title == "体育" })
        #expect(sport.weekday == 2 && sport.startPeriod == 2 && sport.endPeriod == 2)
    }

    @Test func mergedPeriodsFollowThePeriodHeaderInsteadOfTheRowNumber() throws {
        let html = """
        <table><tr><th>序号</th><th>节次</th><th>周一</th><th>周二</th><th>周三</th></tr>
        <tr><td>1</td><td>第3节</td><td rowspan="2">线性代数 1-8周</td><td></td><td></td></tr>
        <tr><td>2</td><td>第4节</td><td></td><td>英语 9-16周</td></tr></table>
        """
        let parsed = parse(html)
        let math = try #require(parsed.courses.first { $0.title == "线性代数" })
        #expect(math.weekday == 0 && math.startPeriod == 3 && math.endPeriod == 4)
        let english = try #require(parsed.courses.first { $0.title == "英语" })
        #expect(english.weekday == 2 && english.startPeriod == 4 && english.endPeriod == 4)
    }

    @Test func inlineFontChangesDoNotSplitTitlesWeeksOrRoomNamesInsideParagraphs() throws {
        let cell = """
        <td><p><span><span>设计基础</span></span><span>1</span><span>班</span></p>
        <p><span>[4-8</span><span>周</span><span>]</span><span>陈默</span><span>[2</span><span>号教学楼</span><span>212]</span></p>
        <p><br></p><p><span>色彩</span><span>2班</span></p>
        <p><span>[9-16</span><span>周]</span><span>李琳</span><span>[教2101(东)]</span></p></td>
        """
        let html = grid(cell)
        let table = try #require(HTMLTableExtractor.extractTables(from: html).first)
        #expect(table[1][1] == "设计基础1班\n[4-8周]陈默[2号教学楼212]\n色彩2班\n[9-16周]李琳[教2101(东)]")
        let courses = parse(html).courses
        #expect(courses.count == 2)
        let design = try #require(courses.first { $0.title == "设计基础1班" })
        let color = try #require(courses.first { $0.title == "色彩2班" })
        #expect(design.teacher == "陈默" && design.room == "2号教学楼212" && design.weeks == Set(4...8))
        #expect(color.teacher == "李琳" && color.room == "教2101(东)" && color.weeks == Set(9...16))
    }

    @Test func repeatedPhysicalRowsUseTheActualPeriodLabelsForEveryEntry() throws {
        let html = """
        <table><tr><th>节次/时间</th><th>星期一</th><th>星期二</th><th>星期三</th></tr>
        <tr><td rowspan="2">第3节<br>10:00-10:45</td>
        <td rowspan="7">XY123《数学》<br>张三、李四/2-17周/教学楼429<br><br>
        <span>AB321《物理》<br>陈默/6-8周3-4节/教学楼东楼F201</span></td><td></td><td></td></tr>
        <tr></tr><tr><td rowspan="2">第4节<br>10:55-11:40</td></tr><tr></tr>
        <tr><td rowspan="3">第5节<br>12:00-12:45</td></tr><tr></tr><tr></tr>
        </table>
        """
        let courses = parse(html).courses
        #expect(courses.count == 2)
        let math = try #require(courses.first { $0.title.contains("数学") })
        let physics = try #require(courses.first { $0.title.contains("物理") })
        #expect(math.startPeriod == 3 && math.endPeriod == 5 && math.weeks == Set(2...17))
        #expect(math.teacher == "张三、李四" && math.room == "教学楼429")
        #expect(physics.startPeriod == 3 && physics.endPeriod == 4 && physics.weeks == Set(6...8))
        #expect(physics.teacher == "陈默" && physics.room == "教学楼东楼F201")
        let evening = parse("""
        <table>\(header)<tr><td>第11节</td><td rowspan="3">英语 1-8周</td></tr>
        <tr><td>第12节</td></tr><tr><td>第11-13节晚上<br>18:00-20:20</td></tr></table>
        """)
        #expect(evening.courses.count == 1)
        #expect(evening.courses.first?.startPeriod == 11 && evening.courses.first?.endPeriod == 13)
    }

    @Test func localPeriodNumbersOnlyJoinAcrossCompleteOrderedDayParts() {
        let heading = "<tr><th>时段</th><th>节次</th><th>周一</th><th>周二</th><th>周三</th></tr>"
        func part(_ label: String, _ course: String, second: Int = 2) -> String {
            """
            <tr><td rowspan="2">\(label)</td><td>1</td><td rowspan="2">\(course) 1-8周</td></tr>
            <tr><td>\(second)</td></tr>
            """
        }
        let morning = part("<p>上</p><p>午</p>", "数学")
        let afternoon = part("下午", "英语")
        let night = part("晚上", "体育")
        let result = parse("<table>\(heading)\(morning)\(afternoon)\(night)</table>")
        #expect(result.courses.map(\.startPeriod) == [1, 3, 5])
        #expect(result.courses.map(\.endPeriod) == [2, 4, 6])
        #expect(result.warnings.contains { $0.contains("学校作息") })
        let partial = part("下午", "英语", second: 3).replacingOccurrences(of: "<td>1</td>", with: "<td>2</td>")
        for incomplete in [morning + night, part("上午", "数学", second: 3) + afternoon, afternoon + night, morning + partial] {
            let blocked = parse("<table>\(heading)\(incomplete)</table>")
            #expect(!blocked.courses.contains { $0.title == "英语" || $0.title == "体育" })
            #expect(blocked.warnings.contains { $0.contains("全天连续编号") })
        }
        let absolute = afternoon.replacingOccurrences(of: "<td>1</td>", with: "<td>5</td>")
            .replacingOccurrences(of: "<td>2</td>", with: "<td>6</td>")
        let unchanged = parse("<table>\(heading)\(morning)\(absolute)</table>")
        #expect(unchanged.courses.map(\.startPeriod) == [1, 5])
        #expect(unchanged.courses.map(\.endPeriod) == [2, 6])
    }

    @Test func spansNeverFillMissingPeriodsOrCrossRowGroups() {
        let gap = parse("<table>\(header)<tr><td>1</td><td rowspan=2>英语</td></tr><tr><td>3</td></tr></table>")
        #expect(gap.courses.map(\.startPeriod) == [1, 3])
        #expect(gap.courses.map(\.endPeriod) == [1, 3])
        #expect(gap.warnings.contains { $0.contains("不连续") })
        let html = """
        <table>\(header)<tbody><tr><td>1</td><td rowspan='0'>高数</td></tr><tr><td>2</td></tr></tbody>
        <tbody><tr><td>3</td><td>体育</td></tr></tbody></table>
        """
        for value in ["0", "3"] {
            let outcome = parse(html.replacingOccurrences(of: "rowspan='0'", with: "rowspan='\(value)'"))
            #expect(outcome.courses.map(\.weekday) == [0, 0])
            #expect(outcome.courses.map(\.endPeriod) == [2, 3])
            if value == "3" { #expect(outcome.warnings.contains { $0.contains("超过本组") }) }
        }
        let wide = parse(grid("<td colspan='2'>高数</td><td>英语</td>"))
        #expect(wide.courses.map(\.weekday) == [2])
        #expect(wide.warnings.contains { $0.contains("横跨多列") })
        let stated = parse("<table>\(header)<tr><td>1</td><td rowspan='2'>数学 第1节</td></tr><tr><td>2</td></tr></table>")
        #expect(stated.courses.first?.endPeriod == 1)
        #expect(stated.warnings.contains { $0.contains("合并范围不同") })
    }

    @Test func removingHiddenCandidatesNeverConfersVerifiedSourceStatus() {
        let script = "<script>window.scheduleData=\(packet);</script>"
        let active = parse(script).courses
        #expect(active.count == 1)
        let hiddenGrid = grid("<td>旧课</td>", attributes: "hidden")
        let inert = #"<script type="application/json">\#(packet)</script>"#
        for html in [
            script + hiddenGrid, "<div hidden>\(script)</div>", "<pre hidden>\(packet)</pre>",
            "<section hidden><script type='application/json'>\(packet)</script></section>",
            "<title>\(inert)</title>", "<title>\(inert)</title><pre>普通提示</pre>",
            "<div data-caption='\(inert)'></div><pre>普通提示</pre>",
            script + grid("<td>新课</td>") + grid("<td>另一门课</td>")
        ] {
            #expect(parse(html).courses.isEmpty)
            #expect(AcademicVerifiedSource.extract(html: html, totalWeeks: 20, numbering: .automatic,
                                                    expected: Set(active), tag: { String($0.reversed()) }) == nil)
        }
    }

    @Test func renewalValidatesTheSchoolTableWithoutMergingLocalChanges() throws {
        let school = parse(packet)
        var local = try #require(school.courses.first)
        local.teacher = "王老师"
        let merged = ImportPlanner.plan(school, existing: [local], totalWeeks: 20)
        #expect(AcademicSystemProfile.refreshBaseline(school, matching: merged) == nil)
        let renewal = ImportPlanner.plan(school, existing: [], totalWeeks: 20)
        #expect(AcademicSystemProfile.refreshBaseline(school, matching: renewal) == Set(school.courses))
        var edited = renewal
        edited.wasEdited = true
        #expect(AcademicSystemProfile.refreshBaseline(school, matching: edited) == nil)
        var changed = renewal
        changed.courses[0].room = "B205"
        #expect(AcademicSystemProfile.refreshBaseline(school, matching: changed) == nil)
        let tooShort = ImportPlanner.plan(school, existing: [], totalWeeks: 20, periodCount: 1)
        #expect(AcademicSystemProfile.refreshBaseline(school, matching: tooShort) == nil)
        let uncertain = ParseOutcome(courses: school.courses, warnings: ["尚未选表"])
        #expect(AcademicSystemProfile.refreshBaseline(uncertain, matching: renewal) == nil)
    }

    @Test func oversizedPagesRequireBatchImportBeforeGeneratingPairs() {
        let courses = (1...401).map {
            ParsedCourse(title: "专题 \($0)", weekday: 0, startPeriod: 1, endPeriod: 2)
        }
        let limit = ParseOutcome(courses: Array(courses.prefix(400)))
        let larger = ParseOutcome(courses: courses)
        #expect(AcademicSystemProfile.pageLimitWarning(for: limit) == nil)
        #expect(AcademicSystemProfile.pageLimitWarning(for: larger)?.contains("401") == true)
        #expect(AcademicSystemProfile.pageLimitWarning(for: larger)?.contains("分批") == true)
        let plan = ImportPlanner.Plan(courses: courses, conflicts: [], replacedCount: 0, warnings: [])
        #expect(AcademicSystemProfile.refreshBaseline(larger, matching: plan) == nil)
    }
}
