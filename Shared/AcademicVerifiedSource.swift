import Foundation

/// 自动换教室需要比手动导入更完整的证据。原始账号和教学任务号只参与本次计算，
/// 不进入课表、备份或连接。调用方用设备私有密钥和学校来源限定 tag 的作用域。
struct AcademicVerifiedSource: Codable, Equatable, Sendable {
    let studentTag: String
    let termTag: String
    let tasks: [ParsedCourse: String]

    func sameAccountAndTerm(as other: Self) -> Bool {
        !studentTag.isEmpty && !termTag.isEmpty && studentTag == other.studentTag && termTag == other.termTag
    }

    /// 只接受两种明确标记了课表归属的单独数据对象。表格、文本、默认节次和
    /// 整学期推断仍可用于人工导入，不能据此给后台写入授权。
    static func extract(html: String, totalWeeks: Int,
                        numbering: AcademicSystemProfile.WeekdayNumbering,
                        expected: Set<ParsedCourse>, tag: (String) -> String) -> Self? {
        guard (1...400).contains(expected.count),
              let json = solePayload(in: html),
              let packet = validated(json, totalWeeks: totalWeeks, numbering: numbering),
              Set(packet.courses) == expected,
              AcademicSystemProfile.agree(AcademicSystemProfile.grids(in: html, totalWeeks: totalWeeks),
                                           with: packet.courses, totalWeeks: totalWeeks) else { return nil }
        let source = packet.source
        let studentTag = tag("student|\(source.account)")
        let termTag = tag("term|\(source.account)|\(source.term)")
        guard !studentTag.isEmpty, !termTag.isEmpty, studentTag != termTag else { return nil }
        var tasks: [ParsedCourse: String] = [:]
        var owners: [String: String] = [:]
        for (course, task) in zip(packet.courses, packet.taskIDs) {
            let taskTag = tag("task|\(source.account)|\(source.term)|\(task)")
            guard !taskTag.isEmpty, taskTag != studentTag, taskTag != termTag else { return nil }
            if let other = owners[taskTag], other != task { return nil }
            owners[taskTag] = task
            tasks[course] = taskTag
        }
        return Self(studentTag: studentTag, termTag: termTag, tasks: tasks)
    }

    /// JSON 文档只走完整课表校验，不从未知的嵌套对象中猜测账号或拼接课程。
    static func documentCourses(_ json: String, totalWeeks: Int,
                                numbering: AcademicSystemProfile.WeekdayNumbering) -> [ParsedCourse]? {
        validated(json, totalWeeks: totalWeeks, numbering: numbering)?.courses
    }

    private static func validated(_ json: String, totalWeeks: Int, numbering: AcademicSystemProfile.WeekdayNumbering)
        -> (source: Source, courses: [ParsedCourse], taskIDs: [String])? {
        guard (1...53).contains(totalWeeks),
              let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let source = Source(root), (1...400).contains(source.rows.count),
              keyCount(in: json) == root.count + source.rows.reduce(0, { $0 + $1.count }),
              let result = AcademicSystemProfile.courses(fromEmbeddedJSON: json, totalWeeks: totalWeeks, numbering: numbering),
              result.warnings.isEmpty, result.courses.count == source.rows.count else { return nil }
        var taskIDs: [String] = []
        var owners: [String: (title: String, teacher: String)] = [:]
        var occupied: [Slot: Set<Int>] = [:]

        // 只遍历根数组里的直接子项，不能从其他片段或嵌套对象补齐身份。
        // 正常解析器会保留行顺序；每一行仍复核实际内容，避免未来排序变化时错绑任务。
        for (row, course) in zip(source.rows, result.courses) {
            guard row.count == 8,
                  let task = identifier(row[source.taskKey]),
                  matches(row, course: course, totalWeeks: totalWeeks, numbering: numbering) else { return nil }
            if let other = owners[task], other.title != course.title || other.teacher != course.teacher { return nil }
            owners[task] = (course.title, course.teacher)
            let slot = Slot(weekday: course.weekday, start: course.startPeriod, end: course.endPeriod)
            guard occupied[slot, default: []].isDisjoint(with: course.weeks) else { return nil }
            occupied[slot, default: []].formUnion(course.weeks)
            taskIDs.append(task)
        }
        return (source, result.courses, taskIDs)
    }

    private struct Slot: Hashable {
        let weekday: Int
        let start: Int
        let end: Int
    }

    private struct Source {
        let account: String
        let term: String
        let taskKey: String
        let rows: [[String: Any]]

        init?(_ root: [String: Any]) {
            var payload = root
            let count = payload.removeValue(forKey: "totalCount") ?? payload.removeValue(forKey: "total")
            if payload.count == 3, let student = AcademicVerifiedSource.identifier(payload["studentId"]),
               let semester = AcademicVerifiedSource.identifier(payload["termId"]), let list = payload["courses"] as? [[String: Any]] {
                account = "studentId|\(student)"
                term = semester
                taskKey = "teachingTaskId"
                rows = list
            } else if payload.count == 4, let student = AcademicVerifiedSource.identifier(payload["xh"]),
                      let year = AcademicVerifiedSource.identifier(payload["xnm"]),
                      year.range(of: #"\A(?:19|20)[0-9]{2}\z"#, options: .regularExpression) != nil,
                      let semester = AcademicVerifiedSource.identifier(payload["xqm"]),
                      let list = payload["kbList"] as? [[String: Any]] {
                account = "xh|\(student)"
                term = "\(year)|\(semester)"
                taskKey = "jxb_id"
                rows = list
            } else { return nil }
            if let count, ShareCodeParser.intValue(count) != rows.count { return nil }
        }
    }

    private static func identifier(_ value: Any?) -> String? {
        if let text = value as? String {
            guard (1...128).contains(text.utf8.count),
                  text.range(of: #"\A[A-Za-z0-9][A-Za-z0-9_.:-]*\z"#, options: .regularExpression) != nil,
                  !text.allSatisfy({ $0 == "0" }),
                  !["null", "none", "unknown", "undefined", "anonymous", "guest", "test", "na",
                    "me", "self", "current", "latest", "default", "this", "previous", "next", "all"].contains(text.lowercased())
            else { return nil }
            return text
        }
        guard let number = ShareCodeParser.intValue(value), (1...9_007_199_254_740_991).contains(number) else { return nil }
        return String(number)
    }

    private static func matches(_ row: [String: Any], course: ParsedCourse, totalWeeks: Int,
                                numbering: AcademicSystemProfile.WeekdayNumbering) -> Bool {
        func field(_ keys: [String]) -> Any? { keys.lazy.compactMap { row[$0] }.first }
        guard let title = field(["courseName", "kcmc", "name", "title"]) as? String,
              title == course.title, !title.isEmpty, title.utf8.count <= 512,
              let teacher = field(["teacher", "xm", "teacherName", "jsxm", "teacher_names"]) as? String,
              teacher.utf8.count <= 512, CourseDisplay.teacher(teacher) == course.teacher,
              let room = field(["room", "place", "cdmc", "location", "jsmc"]) as? String,
              room.utf8.count <= 512, CourseDisplay.room(room) == course.room,
              let day = ShareCodeParser.intValue(field(["weekday", "weekDay", "xqj", "dayOfWeek", "day"])),
              ShareCodeParser.intValue(field(["startNode", "startSection", "jcs", "beginNumber", "start"])) == course.startPeriod,
              ShareCodeParser.intValue(field(["endNode", "endSection", "jce", "end"])) == course.endPeriod,
              let weeks = explicitWeeks(field(["weeks", "week", "zcd", "weekRange"]), totalWeeks: totalWeeks),
              !weeks.isEmpty, weeks == course.weeks else { return false }
        switch numbering {
        case .mondayOne: return day == course.weekday + 1
        case .mondayZero: return day == course.weekday
        case .automatic:
            // 解析器已经拒绝含糊的 1…6。余下的课表由 0、7 或 xqj 确认起点。
            return day == course.weekday || day == course.weekday + 1
        }
    }

    /// 一项非法就放弃自动写入，避免宽松解析丢掉不认识的周次后仍声称整张课表未变。
    private static func explicitWeeks(_ value: Any?, totalWeeks: Int) -> Set<Int>? {
        if let list = value as? [Any] {
            guard list.count <= totalWeeks else { return nil }
            let numbers = list.compactMap(ShareCodeParser.intValue)
            guard Set(numbers).count == list.count, numbers.allSatisfy({ (1...totalWeeks).contains($0) }) else { return nil }
            return Set(numbers)
        }
        guard let raw = value as? String else {
            guard let number = ShareCodeParser.intValue(value), (1...totalWeeks).contains(number) else { return nil }
            return [number]
        }
        guard raw.utf8.count <= 512 else { return nil }
        let parts = raw.split(omittingEmptySubsequences: false, whereSeparator: { ",，;、".contains($0) })
        var weeks: Set<Int> = []
        for part in parts {
            let piece = part.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
            guard piece.range(of: #"\A第?[0-9]{1,2}(?:[-~～—至][0-9]{1,2})?(?:周(?:\([单双]\))?)?\z"#,
                              options: .regularExpression) != nil else { return nil }
            let odd = piece.hasSuffix("(单)"), even = piece.hasSuffix("(双)")
            guard !odd && !even || parts.count == 1 else { return nil }
            let bounds = piece.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            guard let first = bounds.first, let last = bounds.last, first > 0, last >= first, last <= totalWeeks else { return nil }
            for week in first...last where (!odd || !week.isMultiple(of: 2)) && (!even || week.isMultiple(of: 2)) {
                guard weeks.insert(week).inserted else { return nil }
            }
        }
        return weeks
    }

    enum Document {
        case absent, ambiguous, candidate(String)
    }

    /// WebKit 可能把 JSON 响应显示成一个 pre，而后台 GET 直接得到原始 JSON。
    /// pre 按 HTML 文本只反转义一次，脚本和原始响应里的 JSON 不反转义。
    static func document(in html: String) -> Document {
        guard html.utf8.count <= 4 * 1024 * 1024 else { return .ambiguous }
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let text = html.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        if text.first == "{" || text.first == "[" { return .candidate(text) }
        if text.range(of: #"<pre\b[^<>]*>\s*[\[{]"#, options: options) != nil {
            let preStart = #"\A(?:<!doctype\s+html>\s*)?(?:<html\b[^<>]*>\s*)?(?:<head>\s*(?:<meta\b[^<>]*>\s*)*</head>\s*)?(?:<body\b[^<>]*>\s*)?<pre\b[^<>]*>"#
            let preEnd = #"</pre\s*>\s*(?:</body\s*>\s*)?(?:</html\s*>)?\z"#
            guard let start = text.range(of: preStart, options: options),
                  let end = text.range(of: preEnd, options: options), end.lowerBound > start.upperBound else { return .ambiguous }
            let body = text[start.upperBound..<end.lowerBound]
            guard !body.contains("<") else { return .ambiguous }
            let json = body.replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
            return .candidate(json)
        }
        guard text.range(of: #"<script\b[^<>]*\stype\s*=\s*["']?application/json\b"#, options: options) != nil else { return .absent }
        // 普通可执行脚本和 JSON 数据不能拼成一张表，外链、重复标签或混合 frame 不复用。
        let attributes = #"(?:\s+(?:id|class|nonce)\s*=\s*(?:"[^"<>]*"|'[^'<>]*'))*"#
        let opening = #"<script"# + attributes + #"\s+type\s*=\s*(?:"application/json"|'application/json')"# + attributes + #"\s*>"#
        guard isSingleDocument(text), let open = text.range(of: opening, options: options),
              let close = text.range(of: #"</script\s*>"#, options: options, range: open.upperBound..<text.endIndex),
              text[..<open.lowerBound].range(of: #"<script\b"#, options: options) == nil,
              text[close.upperBound...].range(of: #"<script\b"#, options: options) == nil,
              !insideComment(text[..<open.lowerBound]),
              AcademicSystemProfile.embeddedJSON(from: text).isEmpty else { return .ambiguous }
        let body = text[open.upperBound..<close.lowerBound]
        guard !body.contains("<") else { return .ambiguous }
        return .candidate(String(body))
    }

    private static func insideComment(_ prefix: Substring) -> Bool {
        guard let open = prefix.range(of: "<!--", options: .backwards) else { return false }
        return prefix[open.upperBound...].range(of: "-->") == nil
    }

    private static func isSingleDocument(_ html: String) -> Bool {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        guard html.utf8.count <= 4 * 1024 * 1024,
              html.range(of: #"<(?:i?frame|frameset|template|noscript|textarea|object|embed)\b"#, options: options) == nil
        else { return false }
        if let first = html.range(of: #"<html\b"#, options: options),
           html[first.upperBound...].range(of: #"<html\b"#, options: options) != nil { return false }
        return true
    }

    private static func solePayload(in html: String) -> String? {
        switch document(in: html) {
        case .candidate(let json): return json
        case .ambiguous: return nil
        case .absent: break
        }
        guard isSingleDocument(html) else { return nil }
        // 不接受相同值的两次赋值，普通导入器的候选数组会对它们去重。
        let assignment = #"(?:(?:var|let|const)\s+[a-z0-9_]*(?:course|kb|schedule|timetable|data)[a-z0-9_]*|window\.[a-z0-9_]+)\s*=\s*"#
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        guard let open = html.range(of: #"<script(?:\s+type\s*=\s*["'](?:text|application)/javascript["'])?\s*>\s*"# + assignment,
                                    options: options),
              let close = html.range(of: #"</script\s*>"#, options: options, range: open.upperBound..<html.endIndex),
              let candidates = try? NSRegularExpression(pattern: assignment + #"[\[{]"#, options: .caseInsensitive),
              candidates.numberOfMatches(in: html, range: NSRange(html.startIndex..., in: html)) == 1 else { return nil }
        let prefix = html[..<open.lowerBound]
        guard !insideComment(prefix) else { return nil }
        if let outer = prefix.range(of: "<script", options: [.caseInsensitive, .backwards]),
           prefix[outer.upperBound...].range(of: #"</script\s*>"#, options: options) == nil { return nil }
        var json = html[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        if json.last == ";" { json.removeLast(); json = json.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard json.first == "{", json.last == "}", AcademicSystemProfile.embeddedJSON(from: html) == [json] else { return nil }
        return json
    }

    /// JSONSerialization 会覆盖同一对象里的重复键。当前契约只有一层根对象和扁平课程行，
    /// 因此未落在字符串内的冒号数必须与解码后的总字段数完全相同。
    private static func keyCount(in json: String) -> Int {
        var count = 0, inString = false, escaped = false
        for byte in json.utf8 {
            if escaped { escaped = false }
            else if inString && byte == 92 { escaped = true }
            else if byte == 34 { inString.toggle() }
            else if !inString && byte == 58 { count += 1 }
        }
        return count
    }

    /// 只允许可辨认的固定路由和公开学期参数进入会话。登录中转、带账号或票据的 URL
    /// 仍能用来做本次网页导入。是否能自动改课还须独立检查 HTTPS 和用户选择。
    static func permitsReuse(_ scope: AcademicRefreshScope) -> Bool {
        guard AcademicRefreshScope(entrance: scope.entrance, page: scope.page) == scope else { return false }
        return safeAddress(scope.entrance) && safeAddress(scope.page)
    }

    private static let fixedRoutes: Set<String> = [
        "login", "login_slogin", "loginext", "index", "home", "main", "default", "default2", "portal",
        "cas", "sso", "authserver", "admin", "auth", "lyuapserver", "tpass", "zfca", "xtgl", "new",
        "sys", "system", "user", "users", "sign_in", "page", "mg", "jwapp", "jwxt", "show", "ui", "am",
        "stulogin", "info", "gsapp", "console", "framework", "edu", "caslogin", "zhxy", "pc", "gmis",
        "wui", "center-auth-server", "yjsemaphome", "homeapp", "app", "mobile", "myapp",
        "jw", "jwgl", "jwglxt", "jwc", "jsxsd", "eams", "xs", "xsgl", "jwweb", "web", "my", "me",
        "academic", "student", "common", "security", "kbcx", "xskbcx", "xskb", "xsxk", "kb", "kbxx",
        "xskbcx_cxxskbcxindex", "xskbcx_cxxskbcx", "xskb_list", "course", "courses", "course-table",
        "coursetable", "coursetableforstd", "studentcoursetable", "timetable", "schedule", "table",
        "mytimetable", "myschedule", "personal", "api", "v1", "v2", "list", "view", "query"
    ]

    private static func safeAddress(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.fragment == nil, !parts.percentEncodedPath.contains("//") else { return false }
        for raw in parts.percentEncodedPath.split(separator: "/") {
            let path = raw.lowercased().split(separator: ".", omittingEmptySubsequences: false)
            guard (1...2).contains(path.count), fixedRoutes.contains(String(path[0])) else { return false }
            if path.count == 2, !["html", "htm", "jsp", "action", "do", "aspx", "asp", "php"].contains(String(path[1])) {
                return false
            }
        }
        guard let query = parts.percentEncodedQuery, !query.isEmpty else { return true }
        guard !query.contains("%"), !query.contains("+"), let items = parts.queryItems, items.count <= 8 else { return false }
        var keys: Set<String> = []
        for item in items {
            let key = item.name.lowercased()
            guard keys.insert(key).inserted, let value = item.value else { return false }
            let pattern: String
            switch key {
            case "term", "termid", "semester", "year", "xn", "xnm", "xnxq", "xnxq01id":
                pattern = #"\A(?:19|20)[0-9]{2}(?:-(?:19|20)[0-9]{2})?(?:[-_](?:[1-4]|12|16))?\z"#
            case "xq", "xqm": pattern = #"\A(?:[1-4]|12|16)\z"#
            case "gnmkdm": pattern = #"\AN[0-9]{4,6}\z"#
            case "lang", "language", "locale", "emap_lang": pattern = #"\A(?:zh|en)(?:[-_](?:CN|TW|US|GB))?\z"#
            default: return false
            }
            guard value.range(of: pattern, options: .regularExpression) != nil else { return false }
        }
        return true
    }
}
