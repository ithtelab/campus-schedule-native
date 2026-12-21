import Foundation

/// 特定教务系统的页面特征与提取策略。
///
/// 大部分学校能用通用表格提取处理。少数系统把课表渲染成 `<div>` 网格或用内嵌
/// JSON 传递数据，HTML 里没有 `<table>`，需要专门的提取入口。
///
/// 这里只识别**系统类型**并给出提取提示，真正的解析仍复用文本/网格解析器 ——
/// 保持一条解析路径，避免为每所学校维护解析逻辑。
public enum AcademicSystemProfile {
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

    /// 网页提取与 HTML 文件导入共用，避免把原始 HTML 当作纯文本解析。
    public static func parsePage(_ html: String, totalWeeks: Int, numbering: WeekdayNumbering = .automatic) -> ParseOutcome {
        let tables = grids(in: html, totalWeeks: totalWeeks)
        let best = tables.max { $0.courses.count < $1.courses.count }
        let incomplete = "页面里没有唯一、完整的学期课表。请打开本学期课表，核对后手动导入。"
        func reconcile(_ parsed: ParseOutcome) -> ParseOutcome {
            guard var grid = best, !agree(tables, with: parsed.courses, totalWeeks: totalWeeks) else { return parsed }
            // 动态网页的内嵌脚本可能仍是切换学期前的数据。只让用户核对当前表格，
            // 警告同时阻止首次连接及后续 GET 把不同来源的课次当作同一张表。
            grid.warnings.insert("页面表格和内嵌课表不一致。以下按页面表格预览，请核对后手动导入，本次不启用自动检查。", at: 0)
            return grid
        }
        var warnings: [String] = []
        switch AcademicVerifiedSource.document(in: html) {
        case .candidate(let json):
            if let courses = AcademicVerifiedSource.documentCourses(json, totalWeeks: totalWeeks, numbering: numbering) {
                return reconcile(ParseOutcome(courses: courses))
            }
            var manual = best ?? .empty
            manual.warnings.insert(incomplete, at: 0)
            return manual
        case .ambiguous: warnings.append(incomplete)
        case .absent: break
        }
        for candidate in embeddedJSON(from: html) {
            if var outcome = courses(fromEmbeddedJSON: candidate, totalWeeks: totalWeeks, numbering: numbering) {
                if !outcome.courses.isEmpty {
                    if warnings.contains(incomplete) { outcome.warnings.insert(incomplete, at: 0) }
                    return reconcile(outcome)
                }
                warnings.append(contentsOf: outcome.warnings)
            }
        }
        if var grid = best {
            if warnings.contains(incomplete) { grid.warnings.insert(incomplete, at: 0) }
            return grid
        }
        if warnings.contains(incomplete) { return ParseOutcome(courses: [], warnings: warnings) }
        // 保留块之间的换行，同时去掉脚本和样式，避免误把页面代码识别为课程。
        var fallback = TimetableTextParser.parseLines(HTMLTableExtractor.cellText(visibleHTML(html)), totalWeeks: totalWeeks)
        if fallback.courses.isEmpty { fallback.warnings = warnings + fallback.warnings }
        return fallback
    }

    private static func visibleHTML(_ html: String) -> String {
        html.replacingOccurrences(of: #"(?is)<!--.*?(?:-->|\z)|<(script|style|template)\b[^>]*>.*?(?:</\1\s*>|\z)"#,
                                  with: "", options: .regularExpression)
    }

    static func grids(in html: String, totalWeeks: Int) -> [ParseOutcome] {
        guard html.range(of: "<table", options: .caseInsensitive) != nil else { return [] }
        return HTMLTableExtractor.extractTables(from: visibleHTML(html)).compactMap {
            let grid = TimetableTextParser.parseGrid($0, totalWeeks: totalWeeks)
            return grid.courses.isEmpty ? nil : grid
        }
    }

    /// 行数或顺序可能不同。按课程信息及各自实际覆盖的周次比较，不能漏掉一周换教室。
    static func agree(_ tables: [ParseOutcome], with courses: [ParsedCourse], totalWeeks: Int) -> Bool {
        guard !tables.isEmpty else { return true }
        guard (1...53).contains(totalWeeks) else { return false }
        func grouped(_ rows: [ParsedCourse]) -> [ParsedCourse: Set<Int>] {
            var result: [ParsedCourse: Set<Int>] = [:]
            for var row in rows {
                let weeks = row.weeks.isEmpty ? Set(1...totalWeeks) : row.weeks
                row.weeks = []
                result[row, default: []].formUnion(weeks)
            }
            return result
        }
        let expected = grouped(courses)
        return tables.allSatisfy { $0.warnings.isEmpty && grouped($0.courses) == expected }
    }

    /// 页面里的内嵌 JSON 候选容器。正方、URP 等把课表数据放在 `var xxx = {...}`。
    public static func embeddedJSON(from html: String) -> [String] {
        var results: [String] = []
        // 只定位赋值开头，再扫描成对括号，不能让 weeks 数组提前截断整个 JSON。
        let patterns = [
            #"(?:var|let|const)\s+\w*(?:course|kb|schedule|timetable|data)\w*\s*=\s*"#,
            #"window\.\w+\s*=\s*"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(html.startIndex..., in: html)
            for match in regex.matches(in: html, range: range) {
                guard let assignment = Range(match.range, in: html),
                      let candidate = balancedJSON(in: html, from: assignment.upperBound) else { continue }
                // 太短的多半不是课表数据，过滤噪音。
                if candidate.count > 40, !results.contains(candidate) { results.append(candidate) }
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
