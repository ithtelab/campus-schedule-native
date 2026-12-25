import Foundation

/// 学生和老师分别使用原有导入器。默认只生成空表，不从学期或剪贴板读取数据。
public enum ScheduleTemplate {
    public enum Audience: String, Sendable { case student, teacher }
    public enum Format: String, CaseIterable, Sendable { case xlsx, csv, tsv }

    public static func header(for audience: Audience) -> [String] {
        switch audience {
        case .student:
            let fields: [StudentTableImport.Field] = [.title, .weekday, .start, .end, .weeks, .teacher, .room]
            return fields.map(\.rawValue)
        case .teacher:
            // 沿用授课导入器的顺序及用词，也保证旧版 CSV / TSV 模板逐字节兼容。
            let header = String(decoding: TeachingImport.template(tabSeparated: true), as: UTF8.self)
            return header.split { $0 == "\t" || $0.isNewline || $0 == "\u{FEFF}" }.map(String.init)
        }
    }

    /// 复制表格时常会省略末尾两列。只识别模板自己的字段，学校自带的额外列仍可手动映射。
    static func recognizesHeader(_ cells: [String], for audience: Audience) -> Bool {
        let names = header(for: audience)
        let fields = cells.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let keys = Set(fields)
        return keys.count == fields.count && Set(names.dropLast(2)).isSubset(of: keys)
            && keys.isSubset(of: Set(names))
    }

    /// rows 不含表头。只允许省略尾部两个选填单元格，缺失位置仍导出为空列。
    public static func data(for audience: Audience, format: Format, rows: [[String]] = []) throws -> Data {
        let columns = header(for: audience)
        guard rows.count <= TeachingImport.maximumRows else {
            throw TeachingImport.Issue("一次最多导出 400 条安排，请分批导出。")
        }
        var body = [[String]]()
        var remaining = TeachingImport.maximumBytes
        for (index, row) in rows.enumerated() {
            try Task.checkCancellation()
            guard row.count >= columns.count - 2, row.count <= columns.count else {
                throw TeachingImport.Issue("列数与模板不符，请保留原有的列。", line: index + 2)
            }
            for (field, value) in zip(columns, row) {
                remaining -= value.utf8.count
                guard remaining >= 0, value.utf8.count <= 4_096 else {
                    throw TeachingImport.Issue("请缩短「\(field)」内容，整表文字不能超过 1 MB。", line: index + 2)
                }
                try validate(value, field: field, line: index + 2, format: format)
            }
            body.append(row + Array(repeating: "", count: columns.count - row.count))
        }
        let delimiter = format == .csv ? "," : "\t"
        // Excel 回读也会先转为 TSV，连同转义和分隔符一并核算导入上限。
        var text = "\u{FEFF}" + columns.joined(separator: delimiter) + "\r\n"
        for row in body {
            let cells = row.map { value -> String in
                // CSV 整行加引号，避免紧随周次的短数字教室被误判为周次列表。
                guard format == .csv || value.contains("\"") else { return value }
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            text += cells.joined(separator: delimiter) + "\r\n"
        }
        guard text.utf8.count <= TeachingImport.maximumBytes else {
            throw TeachingImport.Issue("课表内容超过 1 MB，请分批导出。")
        }
        if format == .xlsx {
            return try TemplateWorkbookWriter.make(for: audience, columns: columns, rows: body)
        }
        return Data(text.utf8)
    }

    /// 保留原始 TSV，用户核对完作息后，再由授课预览按实际学期解析每周、单双周。
    public static func teacherText(fromXLSX data: Data) throws -> String {
        let sheets: [SchoolWorkbook.Sheet]
        do {
            sheets = try SchoolWorkbook.read(data)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TeachingImport.Issue(error.localizedDescription)
        }
        return try teacherText(from: sheets)
    }

    static func teacherText(from sheets: [SchoolWorkbook.Sheet]) throws -> String {
        guard let sheet = sheets.first, sheets.count == 1 else {
            throw TeachingImport.Issue("文件中有多张工作表。请只保留一张要导入的授课表，另存后重试。")
        }
        if let warning = sheet.warnings.first {
            throw TeachingImport.Issue(warning + "请只保留要导入的授课表。")
        }
        _ = try TeachingImport.parse(sheet.tsv, totalWeeks: TeachingImport.maximumWeeks,
                                     periodCount: TeachingImport.maximumPeriods)
        return sheet.tsv
    }

    private static func validate(_ value: String, field: String, line: Int, format: Format) throws {
        guard value.rangeOfCharacter(from: .controlCharacters) == nil,
              !value.contains(where: \.isNewline), !value.contains("\u{FFFD}"),
              !value.contains("\u{FFFF}"), !value.contains("\u{FFFE}") else {
            throw TeachingImport.Issue("「\(field)」含换行或不可识别的字符，请改为单行文字。", line: line)
        }
        let normalized = value.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = normalized.unicodeScalars.first, "=+-@".unicodeScalars.contains(first), normalized != "-" {
            throw TeachingImport.Issue("请去掉「\(field)」开头的公式符号，再导出为普通文字。", line: line)
        }
        // Excel 用 _xHHHH_ 表示特殊字符，禁止把类似的原文静默改成换行或其他含义。
        if format == .xlsx, value.contains("_"),
           value.range(of: #"_[xX][0-9a-fA-F]{4}_"#, options: .regularExpression) != nil {
            throw TeachingImport.Issue("「\(field)」含 Excel 转义标记，请调整文字或使用 TSV。", line: line)
        }
    }
}
