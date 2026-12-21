import Foundation
import Testing
@testable import ScheduleCore

struct AcademicPageAgreementTests {
    private let json = #"{"studentId":"S42","termId":"2026-1","courses":[{"teachingTaskId":"Task-A","kcmc":"高等数学","xqj":1,"jcs":1,"jce":2,"zcd":"1-16","xm":"陈老师","cdmc":"A302"}]}"#

    private func source(_ html: String, expecting courses: [ParsedCourse]) -> AcademicVerifiedSource? {
        AcademicVerifiedSource.extract(html: html, totalWeeks: 20, numbering: .automatic,
                                       expected: Set(courses), tag: { String($0.reversed()) })
    }

    private func grid(room: String = "A302", weeks: String = "1-16周") -> String {
        """
        <table><thead><tr><th>节次</th><th>周一</th><th>周二</th><th>周三</th></tr></thead>
        <tbody><tr><td>第1-2节</td><td>高等数学<br>陈老师<br>\(room)<br>\(weeks)</td><td></td><td></td></tr></tbody>
        </table>
        """
    }

    @Test func webDocumentAndIndependentJSONReadProduceTheSameEvidence() throws {
        let reference = AcademicSystemProfile.parsePage("<script>window.scheduleData=\(json);</script>", totalWeeks: 20)
        let signed = try #require(source(json, expecting: reference.courses))
        #expect(reference.courses.count == 1)
        #expect(reference.warnings.isEmpty)
        let pretty = json.replacingOccurrences(of: ",", with: ",\n   ")
        for html in [
            json, "\u{feff}\n" + pretty, "<pre>\(pretty)</pre>",
            "<html><head><meta name=\"color-scheme\" content=\"light dark\"></head><body><pre style=\"word-wrap: break-word; white-space: pre-wrap;\">\(pretty)</pre></body></html>",
            "<script type='application/json'>\(json)</script>",
            "<html><body><script id=\"kb\" type=\"application/json\">\(pretty)</script></body></html>"
        ] {
            #expect(AcademicSystemProfile.parsePage(html, totalWeeks: 20) == reference)
            #expect(source(html, expecting: reference.courses) == signed)
        }
    }

    @Test func preDecodesHTMLTextExactlyOnce() throws {
        let literal = json.replacingOccurrences(of: "高等数学", with: "设计 &amp; 实践")
        let encoded = literal.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
        let raw = AcademicSystemProfile.parsePage(literal, totalWeeks: 20)
        let pre = AcademicSystemProfile.parsePage("<pre>\(encoded)</pre>", totalWeeks: 20)
        #expect(pre.courses.first?.title == "设计 &amp; 实践")
        #expect(pre == raw)
        let anchor = try #require(source(literal, expecting: raw.courses))
        #expect(source("<pre>\(encoded)</pre>", expecting: pre.courses) == anchor)
    }

    @Test func incompleteOrCompetingPayloadsCannotStartChecking() {
        let valid = AcademicSystemProfile.parsePage(json, totalWeeks: 20)
        let inert = "<script type=\"application/json\">\(json)</script>"
        for html in [
            json + json, "[\(json)]", #"{"data":\#(json)}"#,
            json.replacingOccurrences(of: "teachingTaskId", with: "teachingTaskID"),
            json.replacingOccurrences(of: "1-16", with: "1-30"),
            json.replacingOccurrences(of: #""jce":2,"#, with: ""),
            "<pre>\(json)</pre><pre>\(json)</pre>", "<div>其他数据</div><pre>\(json)</pre>",
            "<pre>\(json)</pre>" + inert, inert + inert, inert + "<script>window.data=\(json)</script>",
            "<!--" + inert + "-->", "<iframe>\(inert)</iframe>",
            "<script type='application/json' src='other'>\(json)</script>"
        ] {
            let result = AcademicSystemProfile.parsePage(html, totalWeeks: 20)
            #expect(!result.warnings.isEmpty)
            #expect(source(html, expecting: valid.courses) == nil)
        }
    }

    @Test func renderedTableWinsForManualPreviewButCannotAuthorizeAutomaticChanges() throws {
        let old = AcademicSystemProfile.parsePage(json, totalWeeks: 20)
        #expect(old.courses.first?.room == "A302")
        for script in ["<script>window.scheduleData=\(json);</script>", "<script type='application/json'>\(json)</script>"] {
            let html = script + grid(room: "B205")
            let manual = AcademicSystemProfile.parsePage(html, totalWeeks: 20)
            #expect(manual.courses.first?.room == "B205")
            #expect(manual.warnings.contains { $0.contains("不一致") })
            // 即使调用方绕过预览、显式传入任一边的课程，身份校验也必须拒绝。
            #expect(source(html, expecting: old.courses) == nil)
            #expect(source(html, expecting: manual.courses) == nil)
            let changedWeeks = script + grid(weeks: "1-15周")
            #expect(source(changedWeeks, expecting: old.courses) == nil)
            #expect(!AcademicSystemProfile.parsePage(changedWeeks, totalWeeks: 20).warnings.isEmpty)
        }
    }

    @Test func agreeingGridCanGroupWeeksDifferently() throws {
        let split = json.replacingOccurrences(of: "1-16", with: "1-8")
        let second = #"{"teachingTaskId":"Task-A","kcmc":"高等数学","xqj":1,"jcs":1,"jce":2,"zcd":"9-16","xm":"陈老师","cdmc":"A302"}"#
        let rows = String(split.dropLast(2)) + "," + second + "]}"
        let html = "<script>window.scheduleData=\(rows);</script>" + grid()
        let result = AcademicSystemProfile.parsePage(html, totalWeeks: 20)
        #expect(result.warnings.isEmpty)
        #expect(result.courses.count == 2)
        let signed = try #require(source(html, expecting: result.courses))
        #expect(Set(signed.tasks.values).count == 1)
    }

    @Test func plainTableAndOrdinaryEmbeddedImportsStillWork() {
        let normal = AcademicSystemProfile.parsePage(grid(), totalWeeks: 20)
        #expect(normal.warnings.isEmpty)
        #expect(normal.courses.first?.room == "A302")
        let html = #"<script>var kbList = [{"kcmc":"高等数学","xqj":1,"jcs":1,"jce":2,"zcd":"1-16","xm":"陈老师","cdmc":"A302"}];</script>"#
        #expect(AcademicSystemProfile.parsePage(html, totalWeeks: 20) == normal)
        #expect(AcademicSystemProfile.parsePage(html + grid(), totalWeeks: 20) == normal)
        #expect(source(html, expecting: normal.courses) == nil)
    }
}
