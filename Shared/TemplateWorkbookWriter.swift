import Foundation
import zlib

/// 只生成一张无宏、无公式、无外部链接的工作表。整份文件在内存中组装。
enum TemplateWorkbookWriter {
    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let package = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let types = "application/vnd.openxmlformats-officedocument.spreadsheetml"

    static func make(for audience: ScheduleTemplate.Audience, columns: [String], rows: [[String]]) throws -> Data {
        guard columns == ScheduleTemplate.header(for: audience), columns.count <= 9, !columns.isEmpty,
              rows.count <= TeachingImport.maximumRows, rows.allSatisfy({ $0.count == columns.count }) else {
            throw TeachingImport.Issue("表格内容与模板不符，请核对列数和表头。")
        }
        let title = audience == .teacher ? "授课表" : "学生课表"
        let entries = [
            ("[Content_Types].xml", """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                  <Default Extension="xml" ContentType="application/xml"/>
                  <Override PartName="/xl/workbook.xml" ContentType="\(types).sheet.main+xml"/>
                  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="\(types).worksheet+xml"/>
                  <Override PartName="/xl/styles.xml" ContentType="\(types).styles+xml"/>
                </Types>
                """),
            ("_rels/.rels", """
                <Relationships xmlns="\(package)">
                  <Relationship Id="rId1" Type="\(office)/officeDocument" Target="xl/workbook.xml"/>
                </Relationships>
                """),
            ("xl/workbook.xml", """
                <workbook xmlns="\(main)" xmlns:r="\(office)">
                  <bookViews><workbookView activeTab="0"/></bookViews>
                  <sheets><sheet name="\(title)" sheetId="1" r:id="rId1"/></sheets>
                </workbook>
                """),
            ("xl/_rels/workbook.xml.rels", """
                <Relationships xmlns="\(package)">
                  <Relationship Id="rId1" Type="\(office)/worksheet" Target="worksheets/sheet1.xml"/>
                  <Relationship Id="rId2" Type="\(office)/styles" Target="styles.xml"/>
                </Relationships>
                """),
            ("xl/styles.xml", styles),
            ("xl/worksheets/sheet1.xml", try worksheet(columns: columns, rows: rows))
        ]
        let data = zip(entries)
        guard data.count <= SchoolWorkbook.maximumBytes else {
            throw TeachingImport.Issue("Excel 文件超过 8 MB，请分批导出。")
        }
        return data
    }

    // 深墨色表示必填，浅灰表示选填。正文使用 Excel 内置文本格式 49，保留周次和编号。
    private static let styles = """
        <styleSheet xmlns="\(main)">
          <fonts count="3">
            <font><sz val="11"/><color rgb="FF202124"/><name val="Calibri"/></font>
            <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
            <font><b/><sz val="11"/><color rgb="FF33363A"/><name val="Calibri"/></font>
          </fonts>
          <fills count="4">
            <fill><patternFill patternType="none"/></fill>
            <fill><patternFill patternType="gray125"/></fill>
            <fill><patternFill patternType="solid"><fgColor rgb="FF232426"/><bgColor indexed="64"/></patternFill></fill>
            <fill><patternFill patternType="solid"><fgColor rgb="FFE6E8EB"/><bgColor indexed="64"/></patternFill></fill>
          </fills>
          <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
          <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
          <cellXfs count="5">
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
            <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1">
              <alignment horizontal="center" vertical="center"/>
            </xf>
            <xf numFmtId="0" fontId="2" fillId="3" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1">
              <alignment horizontal="center" vertical="center"/>
            </xf>
            <xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyAlignment="1">
              <alignment horizontal="left" vertical="center" indent="1" wrapText="1"/>
            </xf>
            <xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1" applyAlignment="1">
              <alignment horizontal="center" vertical="center"/>
            </xf>
          </cellXfs>
          <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """

    private static func worksheet(columns: [String], rows: [[String]]) throws -> String {
        let letters = Array("ABCDEFGHI")
        let limit = TeachingImport.maximumRows + 1
        var definitions = "", hints = "", header = ""
        var styles = [Int]()
        for (index, field) in columns.enumerated() {
            let letter = letters[index]
            let style = ["星期", "开始节", "结束节"].contains(field) ? 4 : 3
            styles.append(style)
            let width = style == 4 ? 12 : field == "课程名称" ? 30 : 23
            definitions += #"<col min="\#(index + 1)" max="\#(index + 1)" width="\#(width)" customWidth="1" style="\#(style)"/>"#
            let required = index < columns.count - 2
            header += cell("\(letter)1", value: field, style: required ? 1 : 2)
            let range = "\(letter)2:\(letter)\(limit)"
            let title = field + (required ? " · 必填" : " · 选填")
            let day = field == "星期"
            let options = day ? #"<formula1>"周一,周二,周三,周四,周五,周六,周日"</formula1>"# : ""
            hints += """
                <dataValidation type="\(day ? "list" : "none")" allowBlank="1" showInputMessage="1" showErrorMessage="0"
                  promptTitle="\(title)" prompt="\(hint(for: field))" sqref="\(range)">\(options)</dataValidation>
                """
        }
        // 预设输入格的文本格式，不在工作表中写入会被误导入的示例或说明行。
        var body = #"<row r="1" ht="30" customHeight="1">\#(header)</row>"#
        for number in 2...limit {
            try Task.checkCancellation()
            body += #"<row r="\#(number)">"#
            for index in columns.indices {
                let reference = "\(letters[index])\(number)"
                let value = number - 2 < rows.count ? rows[number - 2][index] : ""
                body += cell(reference, value: value, style: styles[index])
            }
            body += "</row>"
        }
        return """
            <worksheet xmlns="\(main)">
              <dimension ref="A1:\(letters[columns.count - 1])\(limit)"/>
              <sheetViews><sheetView workbookViewId="0" tabSelected="1">
                <pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>
                <selection pane="bottomLeft" activeCell="A2" sqref="A2"/>
              </sheetView></sheetViews>
              <sheetFormatPr defaultRowHeight="23" customHeight="1"/>
              <cols>\(definitions)</cols>
              <sheetData>\(body)</sheetData>
              <dataValidations count="\(columns.count)">\(hints)</dataValidations>
            </worksheet>
            """
    }

    private static func hint(for field: String) -> String {
        switch field {
        case "课程名称": "每行填写一个上课时段。同一门课每周上两次，请分两行填写。"
        case "星期": "选择周一至周日，也可填 1 至 7。"
        case "开始节": "填 1 至 20 的节次数字，例如第 3 节填 3。"
        case "结束节": "填最后一节的节次。只上一节课时与开始节相同。"
        case "周次": "可填每周、单周、双周、1-16、1-8周（单）或 1、3、5。"
        case "教学班": "合班授课时用斜线分隔，例如一班/二班。"
        case "教学任务编号": "按原文填写，保留开头的零。"
        case "地点": "填写教学楼和教室。"
        default: "没有\(field)信息时保留空白。"
        }
    }

    private static func cell(_ reference: String, value: String, style: Int) -> String {
        let start = #"<c r="\#(reference)" s="\#(style)""#
        guard !value.isEmpty else { return start + "/>" }
        let escaped = value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return start + #" t="inlineStr"><is><t xml:space="preserve">\#(escaped)</t></is></c>"#
    }

    /// 标准 ZIP 的 STORE 模式。只有 6 个固定 ASCII 路径，空模板不到 100 KB。
    private static func zip(_ entries: [(String, String)]) -> Data {
        func little(_ number: Int, _ width: Int = 2) -> Data {
            Data((0..<width).map { UInt8(truncatingIfNeeded: number >> (8 * $0)) })
        }
        var local = Data(), central = Data()
        for (name, contents) in entries {
            let path = Data(name.utf8), xml = Data(contents.utf8)
            let crc = xml.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count))
            }
            // ZIP v2.0，无加密、无压缩。固定为 DOS 允许的最早日期，不记录设备信息。
            var fields = little(20) + Data(count: 6) + little(0x21)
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
