import Foundation
import Testing
import zlib
@testable import ScheduleCore

struct SchoolWorkbookTests {
    private let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private let package = "http://schemas.openxmlformats.org/package/2006/relationships"

    @Test func deflateAndSharedStringsProduceRealGridCourses() throws {
        // XlsxWriter 生成的三张表，保留 xl 下的工作簿、关系、样式、共享字符串和表格。
        // 用带 data descriptor 的标准 ZIP 重新打包，检验裸 DEFLATE、CRC 及跨行单元格。
        let encoded = """
        UEsDBBQACAAIAAAAIQAAAAAAAAAAAAAAAAAaAAAAeGwvX3JlbHMvd29ya2Jvb2sueG1sLnJlbHO9k81qwzAQhO99CrH3WLbThlAi
        51IKubbpAwhr/UNsSWi3P377ioSmDgSTg8lJzIid+UDazfan78QXBmqdVZAlKQi0pTOtrRV87F8XaxDE2hrdOYsKBiTYFg+bN+w0
        xxlqWk8ihlhS0DD7ZympbLDXlDiPNt5ULvSaowy19Lo86BplnqYrGcYZUFxkip1REHYmA7EfPN6S7aqqLfHFlZ89Wr5SIb9dOFCD
        yDFUhxpZwdkieTyyJKaCvA6T3xkmn4JZ3hlmOQXzOCcMx1n8BznKkzn5Ok9zMhAPXfzqZ4iTnqpfzVrf6IDmnUPcwzHF2P6DkRe7
        WPwCUEsHCBS4dMj3AAAA0wMAAFBLAwQUAAgACAAAACEAAAAAAAAAAAAAAAAAGAAAAHhsL3dvcmtzaGVldHMvc2hlZXQxLnhtbI2T
        QW+cMBCF7/0Vlu9dw8KSCgFREhS1h0pVm+buhQGsGA+yvbvtv6/NKhtn60MOSPY8vW/e2Ka6/TNLcgRtBKqappuEElAd9kKNNf39
        9Pj5CyXGctVziQpq+hcMvW0+VSfUL2YCsMQBlKnpZO1SMma6CWZuNriAcsqAeubWbfXIzKKB96tplmybJAWbuVD0TCj1Rxg4DKKD
        FrvDDMqeIRokty6+mcRiaFP1wml+HqJhqOldWrYFZU21dn4WcDLBmli+/wUSOgu9m58SP9ge8cWL31wp8Vb2n/dxDfVDkx4GfpD2
        J56+ghgn6yC7S7eWW95UGk9Er3CzcH9WaZm7nJ0v3rmq8/jcxyap2NE169znPBfjNmrcBsb0Yly1+1DbvtceQi17r7WhlsfDZNEw
        WSxGmwW4XRyXR3F5LPl9HuCKOK6I4oqrgc4HUQS4myscC65vBj3CA0hpSIcHZf2FBNW3V5b6e7+qt1nZ5usTesM01cJH+M71KJQh
        EgaHTDY3lOjzA1rXFpd1taNkj9bi/Lqb3E8E2u/c8Q6I9nXjm1x+y+YfUEsHCMoMwlmjAQAA2gMAAFBLAwQUAAgACAAAACEAAAAA
        AAAAAAAAAAAAGAAAAHhsL3dvcmtzaGVldHMvc2hlZXQyLnhtbI1QQU7DMBC88wpr78RpUQFVSSqkqoIDEkLA3U3WiVXbG9lbAr/H
        TtUKiQu3Ge3s7OxUmy9nxSeGaMjXsChKEOhb6ozva3h/213fg4isfKcseazhGyNsmqtqonCIAyKLZOBjDQPzuJYytgM6FQsa0aeJ
        puAUJxp6GceAqpuXnJXLsryVThkPJ4d1+I8HaW1a3FJ7dOj5ZBLQKk7x42DGCE3VmTTL/4iAuoaHBcimms9+GJziLyzyF3uiQyZP
        XQ1llso/2t2c4CWIDrU6Wn6l6RFNP3BqbHVx3ypWCY+qx2cVeuOjsKiTpizuQISTfsZM44xWIPbETO7MhlQQhsxuQGgiPpMc61J5
        8wNQSwcIl0Cb2QkBAAC2AQAAUEsDBBQACAAIAAAAIQAAAAAAAAAAAAAAAAAYAAAAeGwvd29ya3NoZWV0cy9zaGVldDMueG1sjVHf
        S8MwEH73rwj37tJOpmO0HcIY+iCIqO9Ze2nD2lxIslX/ey8tG4IvPgTuy+W+H5di+zX04ow+GLIl5IsMBNqaGmPbEj7e97drECEq
        26ieLJbwjQG21U0xkj+GDjEKJrChhC5Gt5Ey1B0OKizIoeWOJj+oyNC3MjiPqpmGhl4us+xeDspYmBk2/j8cpLWpcUf1aUAbZxKP
        vYpsP3TGBaiKxnAv5REedQmPOciqmGQ/DY7hVy1SigPRMYHnpoQsPZV/3u4nB69eNKjVqY9vND6habvIG1td2XcqqqrwNAqOkvPa
        nEqLyTc5m6rTJVsRPJNMnqt1Ic8sVvPhmYvsTOJUiy/Kt8YG0aPmmWzxAMLPmlMdyU3VCsSBYqThgjpeMvqE7kBoongBKdr126of
        UEsHCDUSocsvAQAA+gEAAFBLAwQUAAgACAAAACEAAAAAAAAAAAAAAAAADwAAAHhsL3dvcmtib29rLnhtbI1Sy04bMRTd8xWW9zAP
        khGJMkGiLQIJtSx4rN3xnYyFxx7ZHiasKyohxKKfULFouqi6Z0G/JiL8BdcTDSSsurLP9blH55yZ0e60lOQSjBVapTTaCikBlWku
        1CSlpyf7mzuUWMcUZ1IrSOkVWLo73hg12lx81fqC4L6yKS2cq4ZBYLMCSma3dAUKX3JtSuYQmklgKwOM2wLAlTKIwzAJSiYUXSoM
        zf9o6DwXGXzUWV2CcksRA5I5dG8LUVk6HuVCwtkyEGFV9ZmVaHsqKZHMuk9cOOAp7SHUDawNTF3t1UJ60A/7NBi/hjw2hEPOaulO
        0FqnjnXFvThOPNOzzgQ09m3JQzI9F4rrJqVxD5u96lDUp6Rp7+eCuwIHSTh4nR2AmBQupYMkCb14sKLe9tedRLXhnn7dzv/cz3/M
        Fn8fFz9n+MH84yEGiTDVUODFHPLIS62t/X5YZ8cr7Pg9e/79+vnbbHF38zT7t7Kz3f4eDgmF4BzUisR2670znDGZYY/+aJ3FvX40
        oCSvpfyAsy/qSLPWsV/qOhy/AFBLBwih0YXAmAEAAKACAABQSwMEFAAIAAgAAAAhAAAAAAAAAAAAAAAAABQAAAB4bC9zaGFyZWRT
        dHJpbmdzLnhtbG2R30oCQRTG732KYe51XAWx2F0hwesu6gFGHXVgd8ZmRsmuNCgyLOoi6KZAKLM/apcSYS/j6voWze7SH6ybge93
        vm/O4Rwzt+86oEmEpJxZ0EgkISCsxMuUVS24u1OIZyGQCrMydjgjFmwRCXN2zJRSAR1l0oI1peqbCMlSjbhYJnidMF2pcOFipaWo
        IlkXBJdljRDlOiiVTGaQiymDoMQbTFlwA4IGo3sNkv/StimpbSrbu3uYT9v+ZOb3hyZStokCHtX808PFS3+depdDnfiPvvX+9XbX
        6er5ejnqLq5evdEgtrg599sdb3oS20ol0zEjbmR0aj2y7D4uL4698e3qqQfS8ewfiwg/bnfnH+OoIEImtvVTRNpzAJrY0QcwoFYl
        7nABlN6n3nhIRIEzFVny2KFFQQNawS51WhFOBSC8AYmASxkXAURhF72vyey796/Z59Mzf9DxJu/e0f3P0Egf2P4EUEsHCKE4Sb1k
        AQAAHgIAAFBLAwQUAAgACAAAACEAAAAAAAAAAAAAAAAADQAAAHhsL3N0eWxlcy54bWylk1Fr3DAMx9/3KYzf29wdrKwjSR8KB4Vt
        DHqFvfpiJWew5WArx2WffnKcJncw6EOfLP8l/SRbdvl0cVacIUTjsZLb+40UgI3XBrtKvh32d9+kiKRQK+sRKjlClE/1lzLSaOH1
        BECCCRgreSLqvxdFbE7gVLz3PSB7Wh+cIt6Groh9AKVjSnK22G02D4VTBmVdth4pisYPSNzELNRl/CvOyrKylUVdNt76IIjxkIJY
        QeUgRzwra47BJLFVztgxy7skTB3Ncc6gD0kscoVpiZxkrF0a2Mks1GWviCDgnjditg9jz+WRLyNjprgPorugxu3u61XCtHDdow+a
        L//66FmqSwstcUIw3Smt5PsiOYm8Y0Mb1XlUNiHfM2aDsQ1Y+5om9Ke9YV9agYPbO3rRleRRp9O/m9zQbGZM3iT+NS2zP40Vl/aW
        v6CnQjf0RRVp3pX8lZ6UXRHiOBhLBv/TMDP1Ze118pI68su9qcIMDa0aLB0WZyVX+ydoM7jHJeq3OXuao1b7R5rU9mHqYP0e9T9Q
        SwcIGrwayY8BAABjAwAAUEsBAhQAFAAIAAgAAAAhABS4dMj3AAAA0wMAABoAAAAAAAAAAAAAAIABAAAAAHhsL19yZWxzL3dvcmti
        b29rLnhtbC5yZWxzUEsBAhQAFAAIAAgAAAAhAMoMwlmjAQAA2gMAABgAAAAAAAAAAAAAAIABPwEAAHhsL3dvcmtzaGVldHMvc2hl
        ZXQxLnhtbFBLAQIUABQACAAIAAAAIQCXQJvZCQEAALYBAAAYAAAAAAAAAAAAAACAASgDAAB4bC93b3Jrc2hlZXRzL3NoZWV0Mi54
        bWxQSwECFAAUAAgACAAAACEANRKhyy8BAAD6AQAAGAAAAAAAAAAAAAAAgAF3BAAAeGwvd29ya3NoZWV0cy9zaGVldDMueG1sUEsB
        AhQAFAAIAAgAAAAhAKHRhcCYAQAAoAIAAA8AAAAAAAAAAAAAAIAB7AUAAHhsL3dvcmtib29rLnhtbFBLAQIUABQACAAIAAAAIQCh
        OEm9ZAEAAB4CAAAUAAAAAAAAAAAAAACAAcEHAAB4bC9zaGFyZWRTdHJpbmdzLnhtbFBLAQIUABQACAAIAAAAIQAavBrJjwEAAGMD
        AAANAAAAAAAAAAAAAACAAWcJAAB4bC9zdHlsZXMueG1sUEsFBgAAAAAHAAcA1AEAADELAAAAAA==
        """
        let data = try #require(Data(base64Encoded: encoded, options: .ignoreUnknownCharacters))
        let sheets = try SchoolWorkbook.read(data)
        try #require(sheets.map(\.name) == ["秋季周课表"])
        #expect(sheets[0].warnings.isEmpty)
        let rows = try StudentTableImport.readRows(sheets[0].tsv, delimiter: "\t")
        try #require(rows.count == 6)
        #expect(rows[0] == ["大一课表", "", "", ""])
        #expect(rows[2] == ["1", "", "", "高等数学\n李老师\nB203\n1-16周\n第1-2节"])
        #expect(rows[4] == ["", "", "", ""])
        #expect(rows[5] == ["4", "", "选修课", ""])
        let result = TimetableTextParser.parseTSV(sheets[0].tsv)
        #expect(result.warnings.isEmpty)
        #expect(result.courses == [
            ParsedCourse(title: "高等数学", teacher: "李老师", room: "B203", weekday: 2,
                         startPeriod: 1, endPeriod: 2, weeks: Set(1...16)),
            ParsedCourse(title: "物理实验", weekday: 0, startPeriod: 2, endPeriod: 2, weeks: Set(3...8)),
            ParsedCourse(title: "选修课", weekday: 1, startPeriod: 4, endPeriod: 4)
        ])

        var damaged = data
        damaged[65] ^= 1
        #expect(throws: (any Error).self) { try SchoolWorkbook.read(damaged) }
    }

    @Test func inlineListKeepsLeadingColumnsMergedLabelsAndNumericRoom() throws {
        let sheet = worksheet("""
        <row r="1">\(inline("A1", "本学期课表"))</row>
        <row r="3">\(inline("B3", "课程"))\(inline("C3", "星期"))\(inline("D3", "节次"))
          \(inline("E3", "周次"))\(inline("F3", "地点"))</row>
        <row r="4">
          <c r="B4" t="inlineStr"><is><r><t>综合</t></r><r><t>英语</t></r><rPh sb="0" eb="1"><t>zong</t></rPh></is></c>
          <c r="C4" t="n"><v>1.0</v></c>\(inline("D4", "1-2"))\(inline("E4", "1,3,5"))
          <c r="F4"><v>302</v></c>
        </row>
        <row r="5">\(inline("C5", "周五"))\(inline("D5", "3-4"))\(inline("E5", "2-6周"))</row>
        """, merges: ["A1:F1", "B4:B5"])
        let data = workbook([("春季", sheet)])
        let padded = Data([0, 1, 2]) + data
        let result = try #require(try SchoolWorkbook.read(padded.dropFirst(3)).first)
        let table = try #require(try StudentTableImport.inspect(result.tsv))
        #expect(table.heading?.line == 1)
        #expect(table.rows.map(\.line) == [3, 4, 5])
        let outcome = try table.parse(mapping: table.suggestedMapping, totalWeeks: 20)
        #expect(outcome.courses == [
            ParsedCourse(title: "综合英语", room: "302", weekday: 0, startPeriod: 1, endPeriod: 2, weeks: [1, 3, 5]),
            ParsedCourse(title: "综合英语", weekday: 4, startPeriod: 3, endPeriod: 4, weeks: Set(2...6))
        ])
    }

    @Test func usesRelationshipsInWorkbookOrderAndRoundTripsQuotedText() throws {
        let first = worksheet("<row>\(inline("A1", "试验&amp;设计_x000D_&quot;春季&quot;&#9;课"))\(inline("AA1", "末列"))</row>")
        let second = worksheet("<row><c t=\"inlineStr\"><is><t><![CDATA[物理课]]></t></is></c></row>")
        let sheets = try SchoolWorkbook.read(workbook([("乙", first), ("空", worksheet("")), ("甲", second)]))
        try #require(sheets.map(\.id) == ["乙", "甲"])
        let cells = try #require(try StudentTableImport.readRows(sheets[0].tsv, delimiter: "\t").first)
        #expect(cells.count == 27)
        #expect(cells.first == "试验&设计\n\"春季\"\t课")
        #expect(cells.last == "末列")
        #expect(sheets[1].tsv == "物理课")
    }

    @Test func formulasDatesAndErrorsCannotBecomeScheduleFields() throws {
        let ok = worksheet("<row>\(inline("A1", "可用"))</row>")
        for (xml, reason) in [
            ("<c r=\"B2\"><f>1+1</f><v>2</v></c>", "公式"),
            ("<c r=\"B2\" t=\"d\"><v>2026-03-01</v></c>", "日期"),
            ("<c r=\"B2\" s=\"1\"><v>46000</v></c>", "日期"),
            ("<c r=\"B2\" s=\"2\"><v>0.5</v></c>", "时间"),
            ("<c r=\"B2\" t=\"e\"><v>#REF!</v></c>", "错误值")
        ] {
            let invalid = worksheet("<row r=\"2\">\(inline("A2", "英语"))\(xml)</row>")
            let sheets = try SchoolWorkbook.read(workbook([("待修正", invalid), ("课表", ok)]))
            try #require(sheets.map(\.name) == ["课表"])
            let warning = try #require(sheets[0].warnings.first)
            #expect(warning.contains("待修正") && warning.contains("B2") && warning.contains(reason))
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("单表", invalid)])) }
        }
    }

    @Test func refusesConflictingOrAmbiguousMerges() {
        let rows = """
        <row r="1">\(inline("A1", "节次"))\(inline("B1", "周一"))\(inline("C1", "周二"))</row>
        <row r="2"><c r="A2"><v>1</v></c>\(inline("B2", "数学"))</row>
        <row r="3"><c r="A3"><v>3</v></c></row>
        """
        for merges in [["B2:C2"], ["B2:B3"], ["A2:A3"], ["C2:C3", "B3:C3"], ["B2:XFD1048576"]] {
            #expect(throws: (any Error).self) {
                try SchoolWorkbook.read(workbook([("课表", worksheet(rows, merges: merges))]))
            }
        }
    }

    @Test func exportedWorkbookWithCustomIntegerStylePreservesPeriodsAndWeekParity() throws {
        let header = ["课程名称", "星期", "开始节", "结束节", "周次", "教师", "地点"]
        let labels = zip("ABCDEFG", header).map { inline("\($0.0)1", $0.1) }.joined()
        let row = """
        <row r="2"><c r="A2" t="str"><v>工程制图</v></c><c r="B2" t="str"><v>周二</v></c>
        <c r="C2" t="n" s="2"><v>3</v></c><c r="D2" t="n" s="2"><v>4</v></c>
        <c r="E2" t="str"><v>1-8周（单）</v></c><c r="F2" t="str"><v>于老师</v></c>
        <c r="G2" t="str"><v>东楼 103</v></c></row>
        """
        let page = worksheet("<row r=\"1\">\(labels)</row>" + row)
        let data = workbook([("课表", page)], formats: #"<numFmt numFmtId="164" formatCode="0"/>"#)
        let sheet = try #require(try SchoolWorkbook.read(data).first)
        let table = try #require(try StudentTableImport.inspect(sheet.tsv))
        let parsed = try table.parse(mapping: table.suggestedMapping, totalWeeks: 8)
        #expect(parsed.courses == [ParsedCourse(title: "工程制图", teacher: "于老师", room: "东楼 103",
            weekday: 1, startPeriod: 3, endPeriod: 4, weeks: [1, 3, 5, 7])])
    }

    @Test func onlyExplicitlyPlainCustomFormatsAreAccepted() throws {
        let raw = worksheet(#"<row><c r="A1" s="2"><v>3</v></c></row>"#)
        let simple = #"<numFmt numFmtId="164" formatCode="0"/>"#
        for code in ["0", "General", "@", "#,##0.00"] {
            let format = "<numFmt numFmtId=\"164\" formatCode=\"\(code)\"/>"
            let sheets = try SchoolWorkbook.read(workbook([("课表", raw)], formats: format))
            #expect(sheets.first?.tsv == "3")
        }
        for code in ["m-d", "hh:mm", "0%", "000", "0;0;0", "0节", ""] {
            let format = "<numFmt numFmtId=\"164\" formatCode=\"\(code)\"/>"
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("课表", raw)], formats: format)) }
        }
        #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("课表", raw)], formats: simple + simple)) }
        let date = worksheet(#"<row><c r="A1" s="1"><v>3</v></c></row>"#)
        let override = #"<numFmt numFmtId="14" formatCode="0"/>"#
        #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("课表", date)], formats: override)) }
    }

    @Test func inheritedDateFormatsAndHiddenCellsCannotSilentlyBecomeCourses() throws {
        let numeric = "<c r=\"A1\"><v>45678</v></c>"
        let direct = worksheet("<row>\(numeric)</row>")
        let byColumn = direct.replacingOccurrences(of: "<sheetData>",
            with: "<cols><col min=\"1\" max=\"16384\" style=\"1\"/></cols><sheetData>")
        let byRow = worksheet("<row s=\"1\" customFormat=\"1\">\(numeric)</row>")
        let hidden = worksheet("<row hidden=\"1\">\(inline("A1", "旧课程"))</row>")
        let sheets = try SchoolWorkbook.read(workbook([
            ("列格式", byColumn), ("行格式", byRow), ("隐藏行", hidden), ("普通数字", direct)
        ]))
        try #require(sheets.map(\.name) == ["普通数字"])
        #expect(sheets[0].tsv == "45678")
        #expect(sheets[0].warnings.filter { $0.contains("日期") }.count == 2)
        #expect(sheets[0].warnings.last?.contains("隐藏") == true)
    }

    @Test func mergedPeriodLabelIsSharedBeforeCourseMergeIsResolved() throws {
        let rows = """
        <row>\(inline("A1", "节次"))\(inline("B1", "周五"))\(inline("C1", "周日"))</row>
        <row>\(inline("A2", "3-4节"))\(inline("C2", "线性代数"))</row>
        <row>\(inline("B3", "大学物理"))</row>
        """
        let page = worksheet(rows, merges: ["C2:C3", "A2:A3"])
        let sheet = try #require(try SchoolWorkbook.read(workbook([("课表", page)])).first)
        let outcome = TimetableTextParser.parseTSV(sheet.tsv)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.courses == [
            ParsedCourse(title: "线性代数", weekday: 6, startPeriod: 3, endPeriod: 4),
            ParsedCourse(title: "大学物理", weekday: 4, startPeriod: 3, endPeriod: 4)
        ])
    }

    @Test func mergedCourseUsesNamedPeriodColumnAndNeverFallsBackToRowNumbers() throws {
        let rows = """
        <row>\(inline("A1", "序号"))\(inline("B1", "节次"))\(inline("C1", "周一"))\(inline("D1", "周二"))</row>
        <row><c r="A2"><v>1</v></c>\(inline("B2", "第3节"))\(inline("C2", "高数"))</row>
        <row><c r="A3"><v>2</v></c>\(inline("B3", "第4节"))</row>
        """
        let page = worksheet(rows, merges: ["C2:C3"])
        let sheet = try #require(try SchoolWorkbook.read(workbook([("课表", page)])).first)
        let outcome = TimetableTextParser.parseTSV(sheet.tsv)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.courses == [ParsedCourse(title: "高数", weekday: 0, startPeriod: 3, endPeriod: 4)])
        for replacement in ["", "第4、6节", "第5节"] {
            let broken = page.replacingOccurrences(of: "第4节", with: replacement)
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("课表", broken)])) }
        }
        let missingRow = worksheet(rows, merges: ["C2:C4"])
        #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("课表", missingRow)])) }
    }

    @Test func mergedCoursesShareOnlyPeriodsAndAnEmptyHorizontalMergeKeepsDayOffsets() throws {
        let lessons = "高数 张老师 A101 单周\n英语 李老师 B202 双周"
        let rows = """
        <row>\(inline("A1", "序号"))\(inline("B1", "节次"))\(inline("C1", "周一"))\(inline("D1", "周二"))\(inline("E1", "周三"))\(inline("F1", "周四"))</row>
        <row><c r="A2"><v>1</v></c><c r="B2"><v>3</v></c>\(inline("C2", lessons))<c r="D2"/>\(inline("F2", "物理"))</row>
        <row><c r="A3"><v>2</v></c><c r="B3"><v>4</v></c>\(inline("E3", "线性代数"))</row>
        """
        let page = worksheet(rows, merges: ["D2:E2", "C2:C3"])
        let sheet = try #require(try SchoolWorkbook.read(workbook([("课表", page)])).first)
        let cells = try StudentTableImport.readRows(sheet.tsv, delimiter: "\t")
        try #require(cells.count == 3)
        #expect(cells[1] == ["1", "3", lessons + "\n第3-4节", "", "", "物理"])
        #expect(cells[2] == ["2", "4", "", "", "线性代数", ""])
        let outcome = TimetableTextParser.parseTSV(sheet.tsv, totalWeeks: 8)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.courses == [
            ParsedCourse(title: "高数", teacher: "张老师", room: "A101", weekday: 0,
                         startPeriod: 3, endPeriod: 4, weeks: [1, 3, 5, 7]),
            ParsedCourse(title: "英语", teacher: "李老师", room: "B202", weekday: 0,
                         startPeriod: 3, endPeriod: 4, weeks: [2, 4, 6, 8]),
            ParsedCourse(title: "物理", weekday: 3, startPeriod: 3, endPeriod: 3),
            ParsedCourse(title: "线性代数", weekday: 2, startPeriod: 4, endPeriod: 4)
        ])
    }

    @Test func sequenceCanStillLabelPeriodsWhenItIsTheOnlyNonDayHeading() throws {
        let rows = """
        <row>\(inline("A1", "No"))\(inline("B1", "Mon"))\(inline("C1", "Tue"))</row>
        <row><c r="A2"><v>5</v></c>\(inline("C2", "高数"))</row>
        <row><c r="A3"><v>6</v></c></row>
        """
        let page = worksheet(rows, merges: ["C2:C3"])
        let sheet = try #require(try SchoolWorkbook.read(workbook([("课表", page)])).first)
        let outcome = TimetableTextParser.parseTSV(sheet.tsv)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.courses == [ParsedCourse(title: "高数", weekday: 1, startPeriod: 5, endPeriod: 6)])
    }

    @Test func rejectsMalformedAmbiguousAndExcessiveXML() {
        let text = worksheet("<row>\(inline("A1", "数学"))</row>")
        for xml in [
            worksheet(""), worksheet("<row><c r=\"A1\" t=\"s\"><v>1</v></c></row>"),
            worksheet("<row>\(inline("A1", "甲"))\(inline("A1", "乙"))</row>"),
            worksheet("<row>\(inline("A2", "错行"))</row>"),
            worksheet("<row>\(inline("BI1", "列越界"))</row>"),
            worksheet("<row r=\"402\">\(inline("A402", "行越界"))</row>"),
            worksheet("<row>\(inline("A1", String(repeating: "a", count: 4_097)))</row>"),
            "<!DOCTYPE worksheet [<!ENTITY name SYSTEM \"file:///unavailable\">]>" + text,
            "<!DOCTYPE worksheet [<!ENTITY x \"数据\">]>" + text,
            "<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?>" + text,
            "<worksheet><sheetData>", "<wrong/>"
        ] {
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("一", xml)])) }
        }
        #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("A", text), ("a", text)])) }
        let huge = inline("A1", String(repeating: "a", count: 4_096))
        let expanded = worksheet("<row>\(huge)</row>", merges: ["A1:A401"])
        #expect(throws: (any Error).self) { try SchoolWorkbook.read(workbook([("一", expanded)])) }
    }

    @Test func rejectsUnsafePathsPasswordsTruncationAndBadSizes() {
        let valid = worksheet("<row>\(inline("A1", "数学"))</row>")
        let file = workbook([("课表", valid)])
        for name in ["../x", "/xl/escape", "xl/./x", "xl/%2e%2e/x", "xl\\x", "xl/WORKBOOK.xml"] {
            let data = workbook([("课表", valid)], extra: [(name, "x")])
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(data) }
        }
        for target in ["../outside", "/xl/../s.xml", "https://example.invalid/sheet.xml"] {
            let data = workbook([("课表", valid)], target: target)
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(data) }
        }
        var encrypted = file, oversized = file
        if let central = file.range(of: Data([0x50, 0x4B, 1, 2])) {
            encrypted[central.lowerBound + 8] |= 1
            oversized[central.lowerBound + 27] = 0x7F
        }
        for bad in [Data(), file.dropLast(), file.prefix(10), encrypted, oversized,
                    Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]),
                    Data(count: SchoolWorkbook.maximumBytes + 1)] {
            #expect(throws: (any Error).self) { try SchoolWorkbook.read(bad) }
        }
    }

    private func inline(_ ref: String, _ xml: String) -> String {
        "<c r=\"\(ref)\" t=\"inlineStr\"><is><t>\(xml)</t></is></c>"
    }

    private func worksheet(_ rows: String, merges: [String] = []) -> String {
        let refs = merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined()
        return "<worksheet xmlns=\"\(main)\"><sheetData>\(rows)</sheetData><mergeCells>\(refs)</mergeCells></worksheet>"
    }

    private func workbook(_ sheets: [(String, String)], extra: [(String, String)] = [], target: String? = nil,
                          formats: String = "") -> Data {
        var entries: [(String, String)] = []
        var links = "<Relationships xmlns=\"\(package)\">"
        var book = "<workbook xmlns=\"\(main)\" xmlns:r=\"\(office)\"><sheets>"
        for (index, sheet) in sheets.enumerated() {
            let id = "r\(index)", path = "xl/worksheets/sheet\(sheets.count - index).xml"
            book += "<sheet name=\"\(sheet.0)\" sheetId=\"\(index + 1)\" r:id=\"\(id)\"/>"
            links += "<Relationship Id=\"\(id)\" Type=\"\(office)/worksheet\" Target=\"\(target ?? "/" + path)\"/>"
            entries.insert((path, sheet.1), at: 0)
        }
        links += "<Relationship Id=\"s\" Type=\"\(office)/styles\" Target=\"styles.xml\"/></Relationships>"
        entries.append(("xl/_rels/workbook.xml.rels", links))
        entries.append(("xl/workbook.xml", book + "</sheets></workbook>"))
        entries.append(("xl/styles.xml", """
        <styleSheet xmlns="\(main)"><numFmts>\(formats)</numFmts><cellXfs>
          <xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/>
        </cellXfs></styleSheet>
        """))
        return storedZIP(entries + extra)
    }

    // 构造未压缩的测试包，便于逐项替换关系、XML 和目录字段。所有数据都留在内存中。
    private func storedZIP(_ entries: [(String, String)]) -> Data {
        func little(_ value: Int, _ count: Int = 2) -> Data {
            Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
        }
        var local = Data(), central = Data()
        for (name, text) in entries {
            let path = Data(name.utf8), xml = Data(text.utf8)
            let crc = xml.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count))
            }
            var fields = little(20) + Data(count: 8)
            fields += little(Int(crc), 4) + little(xml.count, 4) + little(xml.count, 4)
            fields += little(path.count) + little(0)
            central += little(0x02014B50, 4) + little(20) + fields
            central += Data(count: 10) + little(local.count, 4) + path
            local += little(0x04034B50, 4) + fields + path + xml
        }
        var end = little(0x06054B50, 4) + Data(count: 4)
        end += little(entries.count) + little(entries.count)
        end += little(central.count, 4) + little(local.count, 4) + little(0)
        return local + central + end
    }
}
