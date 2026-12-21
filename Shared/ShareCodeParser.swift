import Foundation
import CoreFoundation

/// 第三方课表 App 导出的分享码。
///
/// 支持超星分享课表与 WakeUp 的备份片段。分享码是 JSON，字段名固定，
/// 因此这里按结构解析而不是靠文本启发式 —— 比抓网页稳定得多。
public enum ShareCodeParser {

    /// 尝试解析分享码。不是分享码时返回 nil，让调用方回退到文本解析。
    public static func parse(_ raw: String, totalWeeks: Int = 20) -> ParseOutcome? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // 不要剥去根数组的方括号，否则两条以上的课程会变成无效 JSON。
        let json: String
        if trimmed.first == "[", trimmed.last == "]" {
            json = trimmed
        } else if let start = trimmed.firstIndex(of: "{"),
                  let end = trimmed.lastIndex(of: "}"), start < end {
            json = String(trimmed[start...end])
        } else { return nil }
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let objects = collectObjects(root)
        let chaoxing = parseChaoxing(objects, totalWeeks: totalWeeks)
        if let chaoxing, !chaoxing.courses.isEmpty { return chaoxing }
        return parseWakeUp(objects, totalWeeks: totalWeeks) ?? chaoxing
    }

    // MARK: 超星

    /// 超星分享课表：每门课是 `{name, teacherName, location, dayOfWeek, beginNumber, length, weeks}`。
    private static func parseChaoxing(_ objects: [[String: Any]], totalWeeks: Int) -> ParseOutcome? {
        // 先按「看起来像课程」筛选出候选，再逐条校验：这样缺字段的行能被计入警告，
        // 而不是在过滤阶段悄悄消失。
        let candidates = objects.filter { $0["name"] != nil && $0["dayOfWeek"] != nil }
        guard !candidates.isEmpty else { return nil }

        var courses: [ParsedCourse] = []
        var skipped = 0
        var clippedWeeks = WeekClippingNotice()
        for row in candidates {
            var clipped = false
            // 先限制各项输入，再计算从 0 开始的星期和最后一节，避免加减溢出。
            guard let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let day = intValue(row["dayOfWeek"]), (1...7).contains(day),
                  let begin = intValue(row["beginNumber"]), (1...20).contains(begin),
                  let length = intValue(row["length"]), (1...(21 - begin)).contains(length),
                  let weeks = parseShareWeeks(row["weeks"], totalWeeks: totalWeeks, clipped: &clipped) else {
                skipped += 1
                continue
            }
            if clipped { clippedWeeks.record(name) }
            // 超星里星期是 1…7（周一 = 1），内部用 0 起。
            let weekday = day - 1

            let teacher = (row["teacherName"] as? String) ?? ""
            let room = ((row["location"] as? String) ?? "")
                + ((row["onlineLocation"] as? String) ?? "")

            courses.append(ParsedCourse(
                title: name, teacher: teacher, room: room,
                weekday: weekday, startPeriod: begin, endPeriod: begin + length - 1,
                weeks: weeks
            ))
        }
        return outcome(courses, skipped: skipped, clippedWeeks: clippedWeeks, totalWeeks: totalWeeks)
    }

    /// 分享码和内嵌教务 JSON 的周次可以是数字、数组、裸范围或带单双周的文本。
    /// 仅字段缺失时返回代表整学期的空集合。显式周次全部无效时返回 nil，跳过这门课。
    static func parseShareWeeks(_ value: Any?, totalWeeks: Int, clipped: inout Bool) -> Set<Int>? {
        guard let value else { return [] }
        let weeks: Set<Int>
        if let numbers = value as? [Any] {
            weeks = Set(numbers.compactMap(intValue))
        } else if let text = value as? String {
            if let parsed = TimetableTextParser.parseWeeks(text, totalWeeks: totalWeeks, clipped: &clipped) {
                weeks = parsed
            } else {
                weeks = Set(parseBareWeekList(text, clipped: &clipped))
            }
        } else if let number = intValue(value) {
            weeks = [number]
        } else { return nil }
        let valid = weeks.filter { $0 >= 1 && $0 <= totalWeeks }
        if valid.count != weeks.count { clipped = true }
        return valid.isEmpty ? nil : valid
    }

    /// 解析「1-16」「1,3,5」「1-8,10-16」这类不含「周」字的周次列表。
    static func parseBareWeekList(_ text: String) -> [Int] {
        var clipped = false
        return parseBareWeekList(text, clipped: &clipped)
    }

    private static func parseBareWeekList(_ text: String, clipped: inout Bool) -> [Int] {
        let normalized = text
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "～", with: "-")
            .replacingOccurrences(of: "~", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "周", with: "")
        var result: [Int] = []
        for piece in normalized.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "、" }) {
            let parts = piece.split(separator: "-", omittingEmptySubsequences: false)
            if parts.count == 2, let lower = Int(parts[0]), let upper = Int(parts[1]), lower <= upper {
                let boundedLower = max(1, lower), boundedUpper = min(53, upper)
                if lower != boundedLower || upper != boundedUpper { clipped = true }
                if boundedLower <= boundedUpper { result.append(contentsOf: boundedLower...boundedUpper) }
            } else if parts.count == 1, let single = Int(piece), single > 0 {
                result.append(single)
            }
        }
        return result
    }

    // MARK: WakeUp

    /// WakeUp 备份片段：课程含 `courseName`、`day`（1=周一）、
    /// `startNode`（0 起）与 `step`。
    private static func parseWakeUp(_ objects: [[String: Any]], totalWeeks: Int) -> ParseOutcome? {
        let rows = objects.filter { $0["courseName"] != nil && $0["day"] != nil && $0["startNode"] != nil }
        guard !rows.isEmpty else { return nil }
        var courses: [ParsedCourse] = []
        var skipped = 0
        var clippedWeeks = WeekClippingNotice()
        for row in rows {
            var clipped = false
            guard let name = (row["courseName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  let day = intValue(row["day"]), (1...7).contains(day),
                  let startNode = intValue(row["startNode"]), (0..<20).contains(startNode),
                  let step = intValue(row["step"] ?? 2), (1...(20 - startNode)).contains(step),
                  let weeks = parseShareWeeks(row["week"] ?? row["weeks"], totalWeeks: totalWeeks, clipped: &clipped) else {
                skipped += 1; continue
            }
            if clipped { clippedWeeks.record(name) }
            // WakeUp 的 day 是 1…7 且周一为 1，与内部 0 起不同。
            let weekday = day - 1

            courses.append(ParsedCourse(
                title: name,
                teacher: (row["teacher"] as? String) ?? "",
                room: (row["room"] as? String) ?? "",
                weekday: weekday,
                startPeriod: startNode + 1,   // 内部节次从 1 开始
                endPeriod: startNode + step,
                weeks: weeks
            ))
        }
        return outcome(courses, skipped: skipped, clippedWeeks: clippedWeeks, totalWeeks: totalWeeks)
    }

    private static func outcome(_ courses: [ParsedCourse], skipped: Int,
                                clippedWeeks: WeekClippingNotice, totalWeeks: Int) -> ParseOutcome {
        var warnings: [String] = []
        if skipped > 0 { warnings.append("有 \(skipped) 条课程信息不完整或超出范围，已跳过。请核对课程名、星期、节次和周次。") }
        clippedWeeks.appendWarning(to: &warnings, totalWeeks: totalWeeks)
        return ParseOutcome(courses: TimetableTextParser.deduplicate(courses), warnings: warnings)
    }

    // MARK: 工具

    /// 递归收集所有 JSON 对象，兼容课程数组套在任意层级的包装里。
    static func collectObjects(_ value: Any) -> [[String: Any]] {
        var result: [[String: Any]] = []
        if let dictionary = value as? [String: Any] {
            result.append(dictionary)
            for nested in dictionary.values { result.append(contentsOf: collectObjects(nested)) }
        } else if let array = value as? [Any] {
            for nested in array { result.append(contentsOf: collectObjects(nested)) }
        }
        return result
    }

    /// JSON 的布尔值也会桥接成 NSNumber。小数和越界值不能截断后当作有效节次。
    static func intValue(_ value: Any?) -> Int? {
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number)
    }
}
