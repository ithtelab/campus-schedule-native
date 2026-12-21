import Foundation
import Testing
@testable import ScheduleCore

/// 构造数据只描述两个结构契约，不代表任何一所学校已经验证。
struct AcademicVerifiedSourceTests {
    private let course = ParsedCourse(title: "高数", teacher: "陈老师", room: "A302", weekday: 0,
                                      startPeriod: 1, endPeriod: 2, weeks: Set(1...16))
    private let row = #"{"teachingTaskId":"T18","kcmc":"高数","xqj":1,"jcs":1,"jce":2,"zcd":"1-16","xm":"陈老师","cdmc":"A302"}"#

    private func page(_ rows: String? = nil, student: String = "S42", term: String = "2026-1") -> String {
        #"<script>window.scheduleData={"studentId":"\#(student)","termId":"\#(term)","courses":[\#(rows ?? row)]};</script>"#
    }

    private func verify(_ html: String, expected: Set<ParsedCourse>? = nil,
                        numbering: AcademicSystemProfile.WeekdayNumbering = .automatic) -> AcademicVerifiedSource? {
        // 合成数据仅用可重复的替代函数，实际应用由调用方提供作用域密钥。
        AcademicVerifiedSource.extract(html: html, totalWeeks: 20, numbering: numbering, expected: expected ?? [course],
                                       tag: { String($0.reversed()) })
    }

    @Test func anchorsAccountTermAndTaskIndependentlyOfRoom() throws {
        let initial = try #require(verify(page()))
        var moved = course
        moved.room = "C406"
        let next = try #require(verify(page().replacingOccurrences(of: "A302", with: "C406"), expected: [moved]))
        #expect(initial.sameAccountAndTerm(as: next))
        #expect(initial.tasks[course] == next.tasks[moved])
        let differentStudent = try #require(verify(page(student: "S43")))
        let differentSemester = try #require(verify(page(term: "2026-2")))
        let differentTask = try #require(verify(page().replacingOccurrences(of: "T18", with: "T19")))
        #expect(!initial.sameAccountAndTerm(as: differentStudent))
        #expect(!initial.sameAccountAndTerm(as: differentSemester))
        #expect(initial.sameAccountAndTerm(as: differentTask))
        #expect(initial.tasks[course] != differentTask.tasks[course])
        let data = try JSONEncoder().encode(initial)
        let encoded = String(decoding: data, as: UTF8.self)
        #expect(!encoded.contains("S42"))
        #expect(!encoded.contains("T18"))
        #expect(!encoded.contains("2026-1"))
        #expect(try JSONDecoder().decode(AcademicVerifiedSource.self, from: data) == initial)
    }

    @Test func supportsSecondRootWithExplicitYearAndSemesterAndMatchingCount() throws {
        let html = """
        <html><head><script type="text/javascript">
        var kbData = {"xh":"001234","xnm":2026,"xqm":"3","total":1,
          "kbList":[{"jxb_id":"K101","kcmc":"高数","xqj":"1","jcs":"1","jce":"2",
                     "zcd":"1-16周","xm":"陈老师","cdmc":"A302"}]};
        </script></head><body>课表</body></html>
        """
        let initial = try #require(verify(html))
        let nextYear = try #require(verify(html.replacingOccurrences(of: "2026", with: "2027")))
        let nextTerm = try #require(verify(html.replacingOccurrences(of: #""xqm":"3""#, with: #""xqm":"12""#)))
        #expect(!initial.sameAccountAndTerm(as: nextYear))
        #expect(!initial.sameAccountAndTerm(as: nextTerm))
        #expect(verify(html.replacingOccurrences(of: #""total":1"#, with: #""total":2"#)) == nil)
        #expect(verify(html.replacingOccurrences(of: #""xqm":"3","#, with: "")) == nil)
        #expect(verify(html.replacingOccurrences(of: "jxb_id", with: "teachingTaskId")) == nil)
    }

    @Test func englishFieldsMustHaveUnambiguousWeekdayNumbering() throws {
        let json = """
        <script>const courseData = {"studentId":"S42","termId":"2026-1","totalCount":1,
        "courses":[{"teachingTaskId":"T18","courseName":"高数","weekday":1,"startSection":1,
        "endSection":2,"weeks":[1,2,3],"teacher":"陈老师","room":"A302"}]};</script>
        """
        var short = course
        short.weeks = [1, 2, 3]
        #expect(verify(json, expected: [short]) == nil)
        #expect(verify(json, expected: [short], numbering: .mondayZero) == nil)
        #expect(verify(json, expected: [short], numbering: .mondayOne) != nil)
        for weeks in ["[1,2,3,false]", "[1,2,3,3]", "[1,2,3,25]", "[1,2,3,1.5]"] {
            let changed = json.replacingOccurrences(of: "[1,2,3]", with: weeks)
            #expect(verify(changed, expected: [short], numbering: .mondayOne) == nil)
        }
    }

    @Test func acceptsSplitRowsForOneTaskOnlyWhenWeeksAreDisjoint() throws {
        let first = row.replacingOccurrences(of: "1-16", with: "1-7,9-16")
        let eighth = row.replacingOccurrences(of: "1-16", with: "8").replacingOccurrences(of: "A302", with: "B205")
        var usual = course
        usual.weeks.remove(8)
        var moved = course
        moved.weeks = [8]
        moved.room = "B205"
        let split = try #require(verify(page(first + "," + eighth), expected: [usual, moved]))
        let original = try #require(verify(page()))
        #expect(split.tasks[usual] == original.tasks[course])
        #expect(split.tasks[moved] == original.tasks[course])
        #expect(verify(page(row + "," + eighth), expected: [course, moved]) == nil)
    }

    @Test func rejectsAnotherDocumentNestedDataAndCompetingCandidates() {
        let alternate = page(student: "S43")
        let nested = page().replacingOccurrences(of: #""courses":["#, with: #""courses":[{"extra":"#)
            .replacingOccurrences(of: "]}", with: "}]}")
        for html in [
            page() + page(), page() + alternate, "<iframe></iframe>" + page(),
            "<html></html><html>" + page() + "</html>", "<script>var snippet = '" + page() + "'</script>",
            "<frameset><frame></frameset>" + page(), "<!--" + page() + "-->", "<template>" + page() + "</template>",
            "<script>window.other = [1,2,3];</script>" + page(),
            page().replacingOccurrences(of: "<script>", with: "<script src='other.js'>"),
            page().replacingOccurrences(of: ";</script>", with: "; more();</script>"),
            page().replacingOccurrences(of: "</script>", with: ""),
            nested, page(row + "," + row), page(row + #",{"kcmc":"未解析"}"#),
            page().replacingOccurrences(of: #""courses":"#, with: #""another":{"studentId":"S43"},"courses":"#),
            page().replacingOccurrences(of: #""studentId":"S42""#, with: #""studentId":"S43","studentId":"S42""#),
            page().replacingOccurrences(of: #""studentId":"S42""#, with: #""\u0073tudentId":"S43","studentId":"S42""#)
        ] {
            #expect(verify(html) == nil)
        }
    }

    @Test func rejectsDefaultsAliasesPartialWeeksAndMismatchedImport() {
        for changed in [
            row.replacingOccurrences(of: #""jce":2,"#, with: ""),
            row.replacingOccurrences(of: #""xm":"陈老师","#, with: ""),
            row.replacingOccurrences(of: #""zcd":"1-16","#, with: ""),
            row.replacingOccurrences(of: #""teachingTaskId":"T18","#, with: ""),
            row.replacingOccurrences(of: #""jcs":1"#, with: #""jcs":1,"start":1"#),
            row.replacingOccurrences(of: #""jcs":1"#, with: #""jcs":2,"jcs":1"#),
            row.replacingOccurrences(of: #""xqj":1"#, with: #""xqj":true"#),
            row.replacingOccurrences(of: #""T18""#, with: "null")
        ] {
            #expect(verify(page(changed)) == nil)
        }
        for schedule in ["1-16,21", "1-16,0", "1-16,invalid", "1-16,", "1-16,14", "1-16,6-5"] {
            #expect(verify(page(row.replacingOccurrences(of: "1-16", with: schedule))) == nil)
        }
        for student in ["", " ", "000", "unknown", "S42|2026", "anonymous"] {
            #expect(verify(page(student: student)) == nil)
        }
        #expect(verify(page(term: "")) == nil)
        #expect(verify(page(term: "current")) == nil)
        #expect(verify(page(), expected: []) == nil)
        #expect(verify(page().replacingOccurrences(of: "A302", with: "C406")) == nil)
        #expect(AcademicVerifiedSource.extract(html: page(), totalWeeks: 20, numbering: .automatic,
                                               expected: [course], tag: { _ in "" }) == nil)
    }

    @Test func rejectsPlaceholdersEvenWhenTheyMatchTheImportedCourse() {
        var missing = course
        missing.teacher = "教师待定"
        #expect(verify(page().replacingOccurrences(of: "陈老师", with: missing.teacher), expected: [missing]) == nil)
        missing = course
        missing.room = "待确认"
        #expect(verify(page().replacingOccurrences(of: "A302", with: missing.room), expected: [missing]) == nil)
        missing = course
        missing.weeks = Set(1...20)
        #expect(verify(page().replacingOccurrences(of: "1-16", with: "1-30"), expected: [missing]) == nil)
    }

    @Test func permitsOnlyRecognizedFixedRoutesAndPublicParameters() throws {
        let host = "https://jw.example.edu"
        let entrance = try #require(URL(string: host + "/jwglxt/xtgl/login_slogin.html"))
        for path in ["/table", "/portal/table?term=2026", "/schedule?term=2026-1&lang=zh_CN",
                     "/jwglxt/kbcx/xskbcx_cxXskbcxIndex.html?gnmkdm=N2151&xnm=2026&xqm=3",
                     "/jsxsd/xskb/xskb_list.do?xnxq01id=2026-2027-1"] {
            let pageURL = try #require(URL(string: host + path))
            let scope = try #require(AcademicRefreshScope(entrance: entrance, page: pageURL))
            #expect(AcademicVerifiedSource.permitsReuse(scope))
        }
        for path in ["/table?studentId=S42", "/table?xh=0123456", "/table?ticket=ST-abc",
                     "/table?sessionId=abc", "/table?c%6Fde=abc", "/table?url=login",
                     "/table?term=2026&TERM=2027", "/table?term=123456789", "/table?term=2026;xh=001",
                     "/table?term=%2526xh", "/table?unsafe", "/table;jsessionid=a",
                     "/table/001234", "/student/S42/table", "/table/ST-abc", "/table%2F01234",
                     "/table/../session", "/table/70d38e7d-d532-4585-ad22-f8316c4ea204"] {
            let pageURL = try #require(URL(string: host + path))
            let outbound = try #require(AcademicRefreshScope(entrance: entrance, page: pageURL))
            let inbound = try #require(AcademicRefreshScope(entrance: pageURL, page: entrance))
            #expect(!AcademicVerifiedSource.permitsReuse(outbound))
            #expect(!AcademicVerifiedSource.permitsReuse(inbound))
        }
    }

    @Test func existingHTTPExceptionMayOnlyQualifyForSourceRetention() throws {
        let entrance = try #require(URL(string: "http://jw.qit.edu.cn/jwglxt/xtgl/login_slogin.html"))
        let pageURL = try #require(URL(string: "http://jw.qit.edu.cn/jwglxt/kbcx/table.html"))
        let scope = try #require(AcademicRefreshScope(entrance: entrance, page: pageURL))
        #expect(scope.usesHTTP)
        #expect(AcademicVerifiedSource.permitsReuse(scope))
    }
}
