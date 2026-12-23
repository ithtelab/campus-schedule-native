import Foundation

/// 特定教务系统的页面特征与提取策略。
///
/// 大部分学校能用通用表格提取处理。少数系统把课表渲染成 `<div>` 网格或用内嵌
/// JSON 传递数据，HTML 里没有 `<table>`，需要专门的提取入口。
///
/// 这里只识别**系统类型**并给出提取提示，真正的解析仍复用文本/网格解析器 ——
/// 保持一条解析路径，避免为每所学校维护解析逻辑。
public enum AcademicSystemProfile {
    private static let encodingError = "文字编码无法识别，请将原文件另存为 UTF-8 后重新导入。"

    public enum WeekdayNumbering: String, CaseIterable, Hashable, Sendable {
        case automatic, mondayOne, mondayZero
        public var title: String {
            switch self {
            case .automatic: "自动识别"
            case .mondayOne: "周一对应 1"
            case .mondayZero: "周一对应 0"
            }
        }
    }

    /// 后台检查没有人可选表。多个不同的候选同时出现时，不按数量或页面顺序猜测。
    public static func parsePage(_ html: String, totalWeeks: Int, numbering: WeekdayNumbering = .automatic) -> ParseOutcome {
        let candidates = pageCandidates(html, totalWeeks: totalWeeks, numbering: numbering)
        guard candidates.count == 1, let only = candidates.first else {
            return ParseOutcome(courses: [], warnings: ["页面有多张不同的课表。请选择本学期的课表，或单独打开后再提取。"])
        }
        return only
    }

    /// 网页和 HTML 文件共用同一入口。只返回有内容的选择项，失败时返回一个带原因的空结果。
    public static func pageCandidates(_ html: String, totalWeeks: Int,
                                      numbering: WeekdayNumbering = .automatic) -> [ParseOutcome] {
        guard !html.contains("\u{fffd}"), !html.contains("\0") else {
            return [ParseOutcome(courses: [], warnings: [encodingError])]
        }
        let incomplete = "页面里没有唯一、完整的学期课表。请打开本学期课表，核对后手动导入。"
        let document = AcademicVerifiedSource.document(in: html)
        // 原始 JSON 的字符串里可能包含尖括号，不能把它重新解释成网页。
        if isJSONDocument(html) {
            guard case .candidate(let json) = document,
                  let courses = AcademicVerifiedSource.documentCourses(json, totalWeeks: totalWeeks, numbering: numbering)
            else { return [ParseOutcome(courses: [], warnings: [incomplete])] }
            return [ParseOutcome(courses: courses)]
        }
        let page = HTMLTableExtractor.page(in: html)
        if let issue = page.issue { return [ParseOutcome(courses: [], warnings: [issue])] }
        let tables = visibleGrids(in: page, totalWeeks: totalWeeks, numbering: numbering)
        var visible = distinct(tables.filter { !$0.courses.isEmpty }, totalWeeks: totalWeeks)
        // 已发现课表结构时保留定位到格的失败原因，不能回退到旧脚本或把校历的各行当作课程。
        if visible.isEmpty, let invalid = tables.first { return [invalid] }
        let unread = tables.filter { $0.courses.isEmpty }
        if let invalid = unread.first {
            let notice = "页面还有 \(unread.count) 张未能读取的表格。\(invalid.warnings.first ?? incomplete)"
            for index in visible.indices { visible[index].warnings.append(notice) }
        }
        if visible.count > 1 { return requiringSelection(visible) }
        var rendered = visible.first

        var warnings: [String] = []
        var embedded: [ParseOutcome] = []
        // 严格来源校验始终读取原文，不能把删掉了隐藏片段的 HTML 当作单一可信来源。
        switch document {
        case .candidate(let json):
            // 纯 JSON 响应的 pre 中不允许嵌入标签。不能用无关的 pre 为标题或属性内的脚本文字背书。
            let standalonePre = page.hasPre && !page.suppressedSource && !html.localizedCaseInsensitiveContains("<script")
            if (page.hasJSONScript || standalonePre),
               let courses = AcademicVerifiedSource.documentCourses(json, totalWeeks: totalWeeks, numbering: numbering) {
                embedded = [ParseOutcome(courses: courses)]
            } else {
                warnings.append(incomplete)
            }
            if standalonePre {
                return embedded.isEmpty ? [ParseOutcome(courses: [], warnings: warnings)] : embedded
            }
        case .ambiguous, .absent:
            if case .ambiguous = document { warnings.append(incomplete) }
            for candidate in assignments(in: page.scripts) {
                guard let outcome = courses(fromEmbeddedJSON: candidate, totalWeeks: totalWeeks, numbering: numbering) else { continue }
                if outcome.courses.isEmpty { warnings.append(contentsOf: outcome.warnings) }
                else { embedded.append(outcome) }
            }
        }

        var fallback: ParseOutcome?
        if rendered == nil, !page.text.isEmpty {
            let lines = TimetableTextParser.parseLines(page.text, totalWeeks: totalWeeks)
            if lines.courses.isEmpty { fallback = lines }
            else { rendered = lines }
        }
        if let rendered {
            if !embedded.isEmpty && !embedded.allSatisfy({ agree([rendered], with: $0.courses, totalWeeks: totalWeeks) }) {
                var manual = rendered
                manual.warnings.insert("页面内容和内嵌课表不一致。以下按页面预览，请核对后手动导入，本次不启用自动检查。", at: 0)
                return [manual]
            }
            if embedded.isEmpty {
                var manual = rendered
                if !warnings.isEmpty { manual.warnings.insert(incomplete, at: 0) }
                return [manual]
            }
        }

        if rendered == nil, page.suppressedSource, !embedded.isEmpty {
            return [ParseOutcome(courses: [], warnings: ["页面还有隐藏课表，无法确认内嵌数据对应的学期。请单独打开本学期课表。"])]
        }
        var choices = distinct(embedded, totalWeeks: totalWeeks)
        if choices.count > 1 { return requiringSelection(choices) }
        if !choices.isEmpty {
            if page.suppressedSource || !warnings.isEmpty {
                choices[0].warnings.insert(incomplete, at: 0)
            }
            return choices
        }
        if page.hasFrames {
            warnings.append("无法读取子页面中的课表。请在学校网站单独打开课表，或导出文件后再导入。")
        }
        if warnings.isEmpty { warnings = fallback?.warnings ?? ["没有找到当前可见的课表，请打开本学期课表后再提取。"] }
        return [ParseOutcome(courses: [], warnings: warnings)]
    }

    private static func isJSONDocument(_ html: String) -> Bool {
        let first = html.first { !$0.isWhitespace && $0 != "\u{feff}" }
        return first == "{" || first == "["
    }

    /// 在生成冲突对和比较本地课程前限制单次工作量，不截取课表前若干行。
    static func pageLimitWarning(for outcome: ParseOutcome) -> String? {
        guard outcome.courses.count > 400 else { return nil }
        return "这张课表有 \(outcome.courses.count) 条安排，单次最多导入 400 条。请分批导出后再导入。"
    }

    /// 连接只能复查完整、未修改的学校数据。是否允许自动更新教室仍由来源验证和独立回读判定。
    static func refreshBaseline(_ outcome: ParseOutcome, matching plan: ImportPlanner.Plan) -> Set<ParsedCourse>? {
        guard !outcome.courses.isEmpty, pageLimitWarning(for: outcome) == nil, outcome.warnings.isEmpty,
              plan.warnings.isEmpty, !plan.wasEdited, plan.courses == outcome.courses else { return nil }
        let baseline = Set(outcome.courses)
        return baseline.count == outcome.courses.count ? baseline : nil
    }

    private static func requiringSelection(_ candidates: [ParseOutcome]) -> [ParseOutcome] {
        candidates.map { candidate in
            var manual = candidate
            manual.warnings.insert("页面有多张不同的课表。本次仅导入所选课表，不启用自动检查。", at: 0)
            return manual
        }
    }

    private static func distinct(_ outcomes: [ParseOutcome], totalWeeks: Int) -> [ParseOutcome] {
        guard outcomes.count > 1, (1...53).contains(totalWeeks) else { return outcomes }
        var choices: [ParseOutcome] = []
        var seen: [[ParsedCourse: Set<Int>]] = []
        for outcome in outcomes {
            let grouped = coverage(outcome.courses, totalWeeks: totalWeeks)
            if let index = seen.firstIndex(of: grouped) {
                for warning in outcome.warnings where !choices[index].warnings.contains(warning) {
                    choices[index].warnings.append(warning)
                }
            } else {
                seen.append(grouped)
                choices.append(outcome)
            }
        }
        return choices
    }

    private static func visibleGrids(in page: HTMLTableExtractor.Page, totalWeeks: Int,
                                     numbering: WeekdayNumbering = .automatic) -> [ParseOutcome] {
        page.tables.compactMap { table in
            let horizontalHeader = table.rows.firstIndex(where: TimetableTextParser.isGridHeader)
            var grid: ParseOutcome
            if let listed = courseList(in: table, before: horizontalHeader ?? table.rows.count,
                                       totalWeeks: totalWeeks, numbering: numbering) {
                grid = listed
            } else if horizontalHeader != nil {
                grid = TimetableTextParser.parseGrid(table.rows, totalWeeks: totalWeeks)
            } else { return nil }
            grid.warnings.insert(contentsOf: table.warnings, at: 0)
            return grid
        }
    }

    /// 逐行排课表只接受有明确字段的表头。直接交给学生表格校验，保留空列、行号和格内标点。
    private static func courseList(in source: HTMLTableExtractor.Table, before limit: Int, totalWeeks: Int,
                                   numbering: WeekdayNumbering) -> ParseOutcome? {
        for (index, header) in source.rows.prefix(limit).enumerated() where header.count >= 3 {
            let fields = Set(header.compactMap(StudentTableImport.Field.matching))
            guard fields.contains(.title), fields.contains(.weekday),
                  !fields.isDisjoint(with: [.periods, .start, .weeks]) else { continue }
            let mapping = StudentTableImport.headerMapping(header)
            let rows = source.rows.indices.dropFirst(index).compactMap { offset -> StudentTableImport.Row? in
                let cells = source.rows[offset].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard cells.contains(where: { !$0.isEmpty }) else { return nil }
                return StudentTableImport.Row(line: offset + 1, cells: cells)
            }
            let table = StudentTableImport.Table(delimiter: "\t", heading: nil, rows: rows, suggestedMapping: mapping)
            do {
                var parsed = try table.parse(mapping: mapping, totalWeeks: totalWeeks, numbering: numbering)
                let unused = table.unusedColumns(mapping).filter { column in
                    rows.dropFirst().contains { $0.cells.indices.contains(column) && !$0.cells[column].isEmpty }
                }
                if !unused.isEmpty {
                    let columns = unused.map { String($0 + 1) }.joined(separator: "、")
                    parsed.warnings.append("第 \(columns) 列未对应课程字段。请核对原表，需要调整时请复制表格后选择对应列。")
                }
                let unique = TimetableTextParser.deduplicate(parsed.courses)
                if unique.count < parsed.courses.count {
                    parsed.warnings.append("已合并 \(parsed.courses.count - unique.count) 条完全重复的安排，请核对原表。")
                    parsed.courses = unique
                }
                return parsed
            } catch {
                return ParseOutcome(courses: [], warnings: ["逐行课表中，\(error.localizedDescription) 请核对表头和原行，或复制表格后调整列。"])
            }
        }
        return nil
    }

    /// 自动换教室的独立校验。被过滤的脚本、隐藏表或未能完整读取的页面不能因此获得可信资格。
    static func grids(in html: String, totalWeeks: Int) -> [ParseOutcome] {
        guard !html.contains("\u{fffd}"), !html.contains("\0") else {
            return [ParseOutcome(courses: [], warnings: [encodingError])]
        }
        if isJSONDocument(html) { return [] }
        let page = HTMLTableExtractor.page(in: html)
        // JSON 数据脚本须独立存在。手动预览忽略注释中的赋值，不能据此给自动更新放宽来源条件。
        let otherAssignment = page.hasJSONScript && html.range(
            of: #"(?i)(?:(?:var|let|const)\s+\w*(?:course|kb|schedule|timetable|data)\w*|window\.\w+)\s*=\s*[\[{]"#,
            options: .regularExpression) != nil
        let inactiveScript = !page.hasJSONScript && page.scripts.isEmpty && html.localizedCaseInsensitiveContains("<script")
        if page.issue != nil || page.suppressedSource || otherAssignment || inactiveScript {
            return [ParseOutcome(courses: [], warnings: ["页面含隐藏数据或未能完整读取，请手动核对。"])]
        }
        let grids = visibleGrids(in: page, totalWeeks: totalWeeks)
        if grids.isEmpty, !page.text.isEmpty, !page.hasPre || !page.scripts.isEmpty || page.hasJSONScript {
            let lines = TimetableTextParser.parseLines(page.text, totalWeeks: totalWeeks)
            if !lines.courses.isEmpty { return [lines] }
        }
        return grids
    }

    /// 行数或顺序可能不同。按课程信息及各自实际覆盖的周次比较，不能漏掉一周换教室。
    private static func coverage(_ rows: [ParsedCourse], totalWeeks: Int) -> [ParsedCourse: Set<Int>] {
        let allWeeks = Set(1...totalWeeks)
        var result: [ParsedCourse: Set<Int>] = [:]
        for var row in rows {
            let weeks = row.weeks.isEmpty ? allWeeks : row.weeks
            row.weeks = []
            if result[row] == nil { result[row] = weeks }
            else { result[row]?.formUnion(weeks) }
        }
        return result
    }

    static func agree(_ tables: [ParseOutcome], with courses: [ParsedCourse], totalWeeks: Int) -> Bool {
        guard !tables.isEmpty else { return true }
        guard (1...53).contains(totalWeeks) else { return false }
        let expected = coverage(courses, totalWeeks: totalWeeks)
        return tables.allSatisfy { $0.warnings.isEmpty && coverage($0.courses, totalWeeks: totalWeeks) == expected }
    }

    /// 只从活动脚本的赋值中寻找课表，忽略 HTML 注释、脚本注释和引号内的示例。
    public static func embeddedJSON(from html: String) -> [String] {
        if html.contains("<") { return assignments(in: HTMLTableExtractor.page(in: html).scripts) }
        return assignments(in: [html])
    }

    private static func assignments(in scripts: [String]) -> [String] {
        let pattern = #"(?i)/\*[\s\S]*?(?:\*/|\z)|//[^\r\n]*|<!--[\s\S]*?(?:-->|\z)|"(?:[^"\\]++|\\.)*+"|'(?:[^'\\]++|\\.)*+'|\x60(?:[^\x60\\]++|\\.)*+\x60|(\b(?:(?:var|let|const)\s+\w*(?:course|kb|schedule|timetable|data)\w*|window\.\w+)\s*=\s*)(?=[\[{])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var results: [String] = []
        for script in scripts {
            let range = NSRange(script.startIndex..., in: script)
            for match in regex.matches(in: script, range: range) {
                guard match.range(at: 1).location != NSNotFound,
                      let assignment = Range(match.range, in: script),
                      let candidate = balancedJSON(in: script, from: assignment.upperBound) else { continue }
                if candidate.utf8.count > 40, !results.contains(candidate) { results.append(candidate) }
                if results.count == 64 { return results }
            }
        }
        return results
    }

    private static func balancedJSON(in text: String, from start: String.Index) -> String? {
        guard start < text.endIndex, text[start] == "[" || text[start] == "{" else { return nil }
        var stack: [Character] = [], quoted = false, escaped = false
        for index in text[start...].indices {
            let character = text[index]
            if quoted {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { quoted = false }
                continue
            }
            if character == "\"" { quoted = true; continue }
            if character == "[" || character == "{" { stack.append(character); if stack.count > 64 { return nil } }
            if character == "]" || character == "}" {
                guard let open = stack.popLast(), (open == "[" && character == "]") || (open == "{" && character == "}") else { return nil }
                if stack.isEmpty { return String(text[start...index]) }
            }
        }
        return nil
    }

    /// 从内嵌 JSON 里按常见字段名提取课程，覆盖正方与 URP 的命名习惯。
    public static func courses(fromEmbeddedJSON json: String, totalWeeks: Int,
                               numbering: WeekdayNumbering = .mondayOne) -> ParseOutcome? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let objects = ShareCodeParser.collectObjects(root)

        let dayKeys = ["weekday", "weekDay", "xqj", "dayOfWeek", "day"]
        let startKeys = ["startNode", "startSection", "jcs", "beginNumber", "start"]
        let endKeys = ["endNode", "endSection", "jce", "end"]
        let titleKeys = ["courseName", "kcmc", "name", "title"]
        let roomKeys = ["room", "place", "cdmc", "location", "jsmc"]
        let teacherKeys = ["teacher", "xm", "teacherName", "jsxm", "teacher_names"]
        let weekKeys = ["weeks", "week", "zcd", "weekRange"]

        func first(_ object: [String: Any], _ keys: [String]) -> Any? {
            for key in keys where object[key] != nil { return object[key] }
            return nil
        }

        let scheduleObjects = objects.filter { first($0, titleKeys) is String && first($0, startKeys) != nil }
        guard !scheduleObjects.isEmpty else { return nil }
        let days = scheduleObjects.compactMap { ShareCodeParser.intValue(first($0, dayKeys)) }
        let resolved: WeekdayNumbering
        if numbering != .automatic { resolved = numbering }
        else if days.contains(0) && days.contains(7) {
            return ParseOutcome(courses: [], warnings: ["课表混用了不同的星期格式，请核对数据后再导入。"])
        }
        else if days.contains(0) && !days.contains(7) { resolved = .mondayZero }
        else if days.contains(7) && !days.contains(0) { resolved = .mondayOne }
        else if scheduleObjects.allSatisfy({ $0["xqj"] != nil }) { resolved = .mondayOne }
        else {
            return ParseOutcome(courses: [], warnings: ["无法确定课表的星期格式，请在「星期格式」中选择周一对应 0 还是 1，再重新提取。"])
        }

        var courses: [ParsedCourse] = []
        var skipped = 0
        var clippedWeeks = WeekClippingNotice()
        let monday = resolved == .mondayZero ? 0 : 1
        for object in scheduleObjects {
            var clipped = false
            // 限定范围后再进行偏移计算。仅缺失结束节次时默认两节课，非法字段不作推断。
            guard let titleValue = (first(object, titleKeys) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !titleValue.isEmpty,
                  let dayValue = ShareCodeParser.intValue(first(object, dayKeys)), (monday...(monday + 6)).contains(dayValue),
                  let startValue = ShareCodeParser.intValue(first(object, startKeys)), (1...20).contains(startValue),
                  let endValue = ShareCodeParser.intValue(first(object, endKeys) ?? (startValue + 1)),
                  (startValue...20).contains(endValue),
                  let weeks = ShareCodeParser.parseShareWeeks(first(object, weekKeys), totalWeeks: totalWeeks, clipped: &clipped) else {
                skipped += 1; continue
            }
            if clipped { clippedWeeks.record(titleValue) }
            courses.append(ParsedCourse(
                title: titleValue,
                teacher: (first(object, teacherKeys) as? String) ?? "",
                room: (first(object, roomKeys) as? String) ?? "",
                weekday: dayValue - monday,
                startPeriod: startValue,
                endPeriod: endValue,
                weeks: weeks
            ))
        }
        var warnings: [String] = []
        if skipped > 0 { warnings.append("有 \(skipped) 条课程信息不完整或超出范围，已跳过。请核对课程名、星期、节次和周次。") }
        clippedWeeks.appendWarning(to: &warnings, totalWeeks: totalWeeks)
        return ParseOutcome(courses: TimetableTextParser.deduplicate(courses), warnings: warnings)
    }

    /// 页面上是否有内嵌课表数据的迹象。
    public static func hasEmbeddedSchedule(_ html: String) -> Bool {
        let lowered = html.lowercased()
        return ["kblist", "coursename", "kcmc", "timetable", "schedule"].contains { lowered.contains($0) }
    }
}
