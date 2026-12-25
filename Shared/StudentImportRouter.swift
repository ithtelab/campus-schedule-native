import Foundation

/// 粘贴、OCR 校对稿、文件、工作表使用同一套判别顺序，不在不同入口各猜一次格式。
enum StudentImportRouter {
    enum Destination: Sendable {
        case schedule(ClassmateSchedule)
        case columns(StudentTableImport.Table)
        case pages([ParseOutcome])
        case courses(ParseOutcome)
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func route(_ source: String, term: ClassmateSchedule.Term,
                      numbering: AcademicSystemProfile.WeekdayNumbering = .automatic) throws -> Destination {
        let raw = source.drop(while: { $0 == "\u{feff}" })
        guard raw.contains(where: { !$0.isWhitespace }) else { throw Problem("没有课表内容，请重新选择。") }
        let text = String(raw)
        guard text.utf8.count <= 4_194_304 else { throw Problem("内容超过 4 MB，请只保留课表部分。") }
        guard !text.contains("\u{fffd}"), !text.contains("\0") else {
            throw Problem("文件中有无法识别的字符，请另存为 UTF-8 后再试。")
        }
        if CalendarScheduleImport.recognizes(text) {
            guard let start = term.startDate else { throw ClassmateSchedule.Issue.calendar }
            var parsed = CalendarScheduleImport.parse(text, semesterStart: start,
                totalWeeks: term.totalWeeks, periods: term.periods.map { (start: $0.start, end: $0.end) })
            if !parsed.courses.isEmpty {
                parsed.warnings.append("日历可能包含非课程活动，请核对课名、教室和课次，只勾选要上课的安排。")
            }
            return .courses(parsed)
        }
        let first = text.first(where: { !$0.isWhitespace })
        var isJSON = false
        if first == "{" || first == "[" {
            let data = Data(text.utf8)
            let root = try? JSONSerialization.jsonObject(with: data)
            isJSON = root != nil
            if let dictionary = root as? [String: Any] {
                if let format = dictionary["format"] as? String, format.hasPrefix("kejiance.mcp.") {
                    throw Problem("这是 AI 助手的文件。请到「设置 → AI 助手」使用，课表未改动。")
                }
                if dictionary["format"] as? String == ClassmateSchedule.identifier {
                    return .schedule(try ClassmateSchedule.read(data))
                }
                if dictionary["semesters"] != nil && dictionary["schema"] != nil {
                    throw Problem("这是完整备份，请从「文件」选择备份，先核对恢复范围。")
                }
            }
            if isJSON, let known = ShareCodeParser.parse(text, totalWeeks: term.totalWeeks) { return .courses(known) }
        }
        if text.range(of: #"<(?:html|table|div|script|body|pre|thead|iframe)\b"#,
                      options: [.regularExpression, .caseInsensitive]) != nil || isJSON {
            let options = AcademicSystemProfile.pageCandidates(text, totalWeeks: term.totalWeeks, numbering: numbering)
            if options.count == 1, let first = options.first { return .courses(first) }
            if options.count > 1 { return .pages(options) }
            throw Problem("没有找到可导入的课表，请打开本学期的课程表后再试。")
        }
        if let known = ShareCodeParser.parse(text, totalWeeks: term.totalWeeks) { return .courses(known) }
        if let table = try StudentTableImport.inspect(text) {
            let header = table.rows.first?.cells ?? []
            if ScheduleTemplate.recognizesHeader(header, for: .teacher) {
                throw Problem("这是授课模板。请切换到「我授课」导入，或改用学生课表模板。")
            }
            if table.rows.count == 1, ScheduleTemplate.recognizesHeader(header, for: .student) {
                throw Problem("模板只有表头。请从第二行开始填写课程，保存后重新导入。")
            }
            return .columns(table)
        }
        if text.contains("\t") {
            let grid = TimetableTextParser.parseTSV(text, totalWeeks: term.totalWeeks)
            if !grid.courses.isEmpty || !grid.warnings.isEmpty { return .courses(grid) }
        } else if text.contains(","),
                  let cells = try? StudentTableImport.readRows(text, delimiter: ","),
                  cells.contains(where: TimetableTextParser.isGridHeader) {
            return .courses(TimetableTextParser.parseGrid(cells, totalWeeks: term.totalWeeks))
        }
        return .courses(TimetableTextParser.parseLines(text, totalWeeks: term.totalWeeks))
    }
}
