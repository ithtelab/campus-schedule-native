import Foundation

/// 只解析本地课程日历。按活动发生地展开重复规则，再按学校的日期和作息排课。
enum CalendarScheduleImport {
    static let maximumBytes = 2 * 1024 * 1024
    typealias Period = (start: String, end: String)

    static func recognizes(_ text: String) -> Bool {
        let marker = "BEGIN:VCALENDAR"
        let source = text.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
        guard source.prefix(marker.count).uppercased() == marker else { return false }
        let rest = source.dropFirst(marker.count).drop { $0 == " " || $0 == "\t" }
        return rest.first?.isNewline ?? true
    }

    static func parse(_ text: String, semesterStart: Date, totalWeeks: Int, periods: [Period],
                      calendar: Calendar = ScheduleRules.calendar) -> ParseOutcome {
        let start = calendar.startOfDay(for: semesterStart)
        guard calendar.identifier == .gregorian, calendar.component(.weekday, from: start) == 2,
              (1...53).contains(totalWeeks),
              let end = calendar.date(byAdding: .day, value: totalWeeks * 7, to: start),
              (1...20).contains(periods.count), periods.indices.allSatisfy({ index in
                  let period = periods[index]
                  return ScheduleArchive.isClockTime(period.start) && ScheduleArchive.isClockTime(period.end)
                      && period.start < period.end && (index == 0 || periods[index - 1].end <= period.start)
              }) else {
            return ParseOutcome(courses: [], warnings: ["请先在「学期与作息」核对第一周的周一、学期周数和各节上下课时间。"])
        }
        do {
            let file = try File(text)
            let term = Term(calendar: calendar, range: start..<end)
            var result = ParseOutcome.empty
            var indices: [ParsedCourse: Int] = [:]
            var skipped: [Issue: Int] = [:]
            var example: String?
            var clipped = WeekClippingNotice()
            var budget = 20_000
            for event in file.events {
                do {
                    let lesson = try Lesson(event, file: file, timeZone: calendar.timeZone)
                    let instances = try lesson.instances(in: term.range, budget: &budget)
                    // 一项重复活动须全部匹配，防止时区变化造成一部分周次悄悄消失。
                    var rows: [(ParsedCourse, Int)] = []
                    for date in instances.dates {
                        let finish = date.addingTimeInterval(lesson.duration)
                        let from = term.clock(date), to = term.clock(finish)
                        guard calendar.isDate(date, inSameDayAs: finish),
                              let first = periods.firstIndex(where: { $0.start == from }),
                              let last = periods.firstIndex(where: { $0.end == to }), first <= last,
                              let days = calendar.dateComponents([.day], from: start,
                                  to: calendar.startOfDay(for: date)).day, (0..<(totalWeeks * 7)).contains(days) else {
                            if example == nil { example = "「\(lesson.title.prefix(24))」\(from)–\(to)" }
                            throw Issue.mismatch
                        }
                        let course = ParsedCourse(title: lesson.title, room: lesson.room, weekday: days % 7,
                                                  startPeriod: first + 1, endPeriod: last + 1)
                        rows.append((course, days / 7 + 1))
                    }
                    guard !rows.isEmpty else { throw Issue.outside }
                    if instances.clipped { clipped.record(lesson.title) }
                    for (key, week) in rows {
                        if let index = indices[key] {
                            result.courses[index].weeks.insert(week)
                        } else {
                            // ImportPlanner 会做两两冲突检查，限制最终组合数及展开前的活动数。
                            guard result.courses.count < 256 else { throw Issue.limit }
                            indices[key] = result.courses.count
                            var course = key
                            course.weeks = [week]
                            result.courses.append(course)
                        }
                    }
                } catch let issue as Issue where issue != .limit {
                    skipped[issue, default: 0] += 1
                }
            }
            for issue in Issue.allCases {
                guard let count = skipped[issue] else { continue }
                let detail = issue == .mismatch ? "，例如\(example ?? "")" : ""
                result.warnings.append("已跳过 \(count) 项日历活动\(detail)。\(issue.rawValue)")
            }
            clipped.appendWarning(to: &result.warnings, totalWeeks: totalWeeks)
            return result
        } catch let issue as Issue {
            return ParseOutcome(courses: [], warnings: [issue.rawValue])
        } catch {
            return ParseOutcome(courses: [], warnings: [Issue.format.rawValue])
        }
    }

    private enum Issue: String, Error, CaseIterable {
        case mismatch = "起止时间与节次不完全一致或跨天。请到「学期与作息」核对上下课时间，再重新导入。"
        case timeZone = "无法确认时区，请改用 UTC 或标准时区（如 Asia/Shanghai）重新导出。"
        case date = "起止时间缺失或无效。请导出带有明确开始和结束时间的课程。"
        case rule = "仅支持单次或每周重复的课程。请将复杂重复规则、调课或重复标识的活动展开为单次活动后再导入。"
        case fields = "课程名称为空、过长或字段格式有误，请核对日历文件。"
        case outside = "本学期内没有有效课次。请核对第一周的周一、学期周数和排除日期。"
        case ignored = "全天、未确认、已取消、考试或其他明显非课程的活动不会排入课表。"
        case empty = "日历里没有活动。请确认导出范围包含课程和上课日期。"
        case format = "日历文件不完整或格式不受支持，请重新导出 .ics 课程日历。"
        case limit = "日历内容过多，请仅导出本学期的课程或按日期分批导入。"
    }

    private struct Term {
        let calendar: Calendar
        let range: Range<Date>

        func clock(_ date: Date) -> String {
            let time = calendar.dateComponents([.hour, .minute, .second], from: date)
            let value = String(format: "%02d:%02d", time.hour ?? -1, time.minute ?? -1)
            let seconds = time.second ?? -1
            return seconds == 0 ? value : value + String(format: ":%02d", seconds)
        }
    }

    // MARK: - 日历结构

    private struct Property {
        let name: String
        let value: String
        var parameters: [String: String] = [:]

        init(_ line: String) throws {
            // ALTREP 等带引号的参数里也可能含有冒号和分号。
            var quoted = false
            var parts: [Substring] = []
            var start = line.startIndex
            for i in line.indices {
                let c = line[i]
                if c == "\"" { quoted.toggle() }
                if !quoted && (c == ":" || c == ";") {
                    parts.append(line[start..<i])
                    start = line.index(after: i)
                    if c == ":" { break }
                }
            }
            guard let first = parts.first, Self.isToken(first), start > line.startIndex,
                  line[line.index(before: start)] == ":" else { throw Issue.format }
            name = first.uppercased()
            value = String(line[start...])
            for part in parts.dropFirst() {
                let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, Self.isToken(pair[0]), !pair[1].isEmpty else { throw Issue.format }
                let key = pair[0].uppercased()
                let raw = pair[1]
                guard parameters[key] == nil else { throw Issue.format }
                parameters[key] = raw.first == "\"" && raw.last == "\""
                    ? String(raw.dropFirst().dropLast()) : String(raw)
            }
        }

        // 损坏的 RRULE、EXDATE 等字段不能被当成未知备注而漏掉。
        private static func isToken(_ key: Substring) -> Bool {
            !key.isEmpty && key.utf8.allSatisfy {
                $0 == 45 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
            }
        }

        func decoded() throws -> String {
            guard parameters["ENCODING"] == nil, (parameters["VALUE"] ?? "TEXT").uppercased() == "TEXT",
                  value.utf8.count <= 1024 else { throw Issue.fields }
            var result = ""
            var escaped = false
            for c in value {
                if escaped {
                    switch c {
                    case "n", "N": result.append("\n")
                    case "\\", ";", ",": result.append(c)
                    default: throw Issue.fields
                    }
                    escaped = false
                } else if c == "\\" { escaped = true }
                else { result.append(c) }
            }
            guard !escaped else { throw Issue.fields }
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private typealias Event = [String: [Property]]

    private struct File {
        var events: [Event] = []
        var duplicateIDs: Set<String> = []
        var defaultZone: String?

        init(_ text: String) throws {
            guard text.utf8.count <= maximumBytes else { throw Issue.limit }
            guard recognizes(text), !text.utf8.contains(0) else { throw Issue.format }
            let source = text.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
            let physical = source.split(maxSplits: 32_000, omittingEmptySubsequences: false,
                                        whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" })
            guard physical.count <= 32_000 else { throw Issue.limit }
            var lines: [String] = []
            for line in physical {
                if line.first == " " || line.first == "\t" {
                    guard let last = lines.indices.last, !lines[last].isEmpty else { throw Issue.format }
                    lines[last].append(contentsOf: line.dropFirst())
                } else { lines.append(String(line)) }
                guard (lines.last?.utf8.count ?? 0) <= 16_384 else { throw Issue.limit }
            }
            var stack: [String] = []
            var opened = false
            var ids = Set<String>()
            for line in lines where !line.isEmpty {
                let property = try Property(line)
                let name = property.name
                if name == "BEGIN" {
                    let component = property.value.trimmingCharacters(in: .whitespaces).uppercased()
                    guard property.parameters.isEmpty, !component.isEmpty, stack.count < 6 else { throw Issue.format }
                    if stack.isEmpty {
                        guard !opened, component == "VCALENDAR" else { throw Issue.format }
                        opened = true
                    } else if component == "VEVENT" {
                        guard stack == ["VCALENDAR"] else { throw Issue.format }
                        guard events.count < 2_000 else { throw Issue.limit }
                        events.append([:])
                    } else if component == "VCALENDAR" || (stack.last == "VEVENT" && component != "VALARM") {
                        throw Issue.format
                    }
                    stack.append(component)
                } else if name == "END" {
                    guard property.parameters.isEmpty,
                          stack.popLast() == property.value.trimmingCharacters(in: .whitespaces).uppercased()
                        else { throw Issue.format }
                } else if stack.last == "VEVENT" {
                    events[events.count - 1][name, default: []].append(property)
                    if name == "UID", !ids.insert(property.value).inserted { duplicateIDs.insert(property.value) }
                } else if stack.last == "VCALENDAR" {
                    switch name {
                    case "METHOD" where property.value.uppercased() != "PUBLISH",
                         "CALSCALE" where property.value.uppercased() != "GREGORIAN",
                         "VERSION" where property.value != "2.0": throw Issue.format
                    case "X-WR-TIMEZONE":
                        guard defaultZone == nil else { throw Issue.timeZone }
                        defaultZone = property.value
                    default: break
                    }
                } else if stack.isEmpty { throw Issue.format }
            }
            guard stack.isEmpty else { throw Issue.format }
            guard !events.isEmpty else { throw Issue.empty }
            // 单次改动和主活动共用 UID。遇到无标识的改动，无法安全确定要撤掉哪一节。
            for event in events where event["RECURRENCE-ID"] != nil {
                guard let id = event["UID"]?.first?.value, !id.isEmpty else { throw Issue.rule }
            }
        }
    }

    // MARK: - 活动、时区与排除日期

    private struct Stamp {
        let date: Date
        let calendar: Calendar

        init(_ raw: String, zone: String? = nil, fallback: TimeZone) throws {
            let utc = raw.hasSuffix("Z") || raw.hasSuffix("z")
            let value = utc ? String(raw.dropLast()) : raw
            var source = Calendar(identifier: .gregorian)
            if utc {
                guard zone == nil, let gmt = TimeZone(secondsFromGMT: 0) else { throw Issue.timeZone }
                source.timeZone = gmt
            } else if let zone {
                guard let timeZone = TimeZone(identifier: zone) else { throw Issue.timeZone }
                source.timeZone = timeZone
            } else { source.timeZone = fallback }
            let parts = value.uppercased().split(separator: "T", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 8, parts[1].count == 6,
                  parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let day = Int(parts[0]), let time = Int(parts[1]), day >= 10_000 else { throw Issue.date }
            let components = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100,
                                            hour: time / 10_000, minute: time / 100 % 100, second: time % 100)
            // Foundation 会把 2 月 30 日等无效日期顺延，必须先验证。
            guard components.isValidDate(in: source), let instant = source.date(from: components) else { throw Issue.date }
            date = instant
            calendar = source
        }

        init(_ field: Property, fallback: TimeZone) throws {
            if field.parameters["VALUE"]?.uppercased() == "DATE" || field.value.count == 8 { throw Issue.ignored }
            guard (field.parameters["VALUE"] ?? "DATE-TIME").uppercased() == "DATE-TIME" else { throw Issue.date }
            try self.init(field.value, zone: field.parameters["TZID"], fallback: fallback)
        }
    }

    private struct Lesson {
        let title: String
        let room: String
        let start: Stamp
        let duration: TimeInterval
        let rule: Rule
        var excluded: Set<Date> = []
        var excludedDays: Set<Date> = []

        init(_ event: Event, file: File, timeZone: TimeZone) throws {
            let uid = event["UID"]?.first?.value
            guard event["RECURRENCE-ID"] == nil, event["RDATE"] == nil, event["EXRULE"] == nil,
                  uid.map({ !file.duplicateIDs.contains($0) && !$0.isEmpty }) ?? true else { throw Issue.rule }
            for name in ["UID", "STATUS", "SUMMARY", "LOCATION", "DTSTART", "DTEND", "RRULE"] {
                if (event[name]?.count ?? 0) > 1 { throw Issue.fields }
            }
            guard (event["STATUS"]?.first?.value.uppercased() ?? "CONFIRMED") == "CONFIRMED",
                  event["DTSTART"]?.first?.parameters["VALUE"]?.uppercased() != "DATE" else { throw Issue.ignored }
            guard let name = try event["SUMMARY"]?.first?.decoded(), !name.isEmpty else { throw Issue.fields }
            let categories = event["CATEGORIES"]?.map(\.value).joined(separator: ",") ?? ""
            guard categories.utf8.count <= 4096 else { throw Issue.fields }
            guard !Self.nonCourse(name), !categories.split(separator: ",").contains(where: { Self.nonCourse(String($0)) })
                else { throw Issue.ignored }
            if let uid, uid.hasSuffix("@campusschedule"),
               let bytes = Data(base64Encoded: String(uid.dropLast("@campusschedule".count))),
               bytes.starts(with: "exam:".utf8) { throw Issue.ignored }
            title = name
            room = try event["LOCATION"]?.first?.decoded() ?? ""
            guard let from = event["DTSTART"]?.first, let to = event["DTEND"]?.first,
                  event["DURATION"] == nil else { throw Issue.date }
            let fallback: TimeZone
            if let zone = file.defaultZone, from.parameters["TZID"] == nil, from.value.last?.uppercased() != "Z" {
                guard let known = TimeZone(identifier: zone) else { throw Issue.timeZone }
                fallback = known
            } else { fallback = timeZone }
            let first = try Stamp(from, fallback: fallback)
            let finish = try Stamp(to, fallback: first.calendar.timeZone)
            let seconds = finish.date.timeIntervalSince(first.date)
            guard seconds > 0, seconds < 86_400 else { throw Issue.date }
            start = first
            duration = seconds
            rule = try Rule(event["RRULE"]?.first, start: first)
            var exclusionCount = 0
            for property in event["EXDATE"] ?? [] {
                let zone = property.parameters["TZID"]
                let kind = (property.parameters["VALUE"] ?? "DATE-TIME").uppercased()
                for value in property.value.split(separator: ",", omittingEmptySubsequences: false) {
                    exclusionCount += 1
                    guard exclusionCount <= 512 else { throw Issue.limit }
                    if kind == "DATE" {
                        guard zone == nil else { throw Issue.timeZone }
                        let day = try Stamp(String(value) + "T000000", fallback: first.calendar.timeZone)
                        excludedDays.insert(day.date)
                    } else if kind == "DATE-TIME" {
                        let instant = try Stamp(String(value), zone: zone, fallback: first.calendar.timeZone)
                        excluded.insert(instant.date)
                    } else { throw Issue.rule }
                }
            }
        }

        private static func nonCourse(_ name: String) -> Bool {
            let pattern = #"(?:考试|补考|放假|会议|生日|面试|答辩)$|^(?:考试|补考|放假|会议|生日|面试|答辩|提醒)[\s·:：]|(?:^|\b)(?:exams?|midterm|meeting|birthday|holiday|appointment)\b"#
            return name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }

        func instances(in term: Range<Date>, budget: inout Int) throws -> (dates: [Date], clipped: Bool) {
            var dates: [Date] = []
            var clipped = false
            var emitted = 0
            var offset = 0
            let source = start.calendar
            let time = source.dateComponents([.hour, .minute, .second], from: start.date)
            while true {
                for day in rule.offsets where offset + day >= 0 {
                    if emitted == rule.count { return (dates, clipped) }
                    guard budget > 0 else { throw Issue.limit }
                    budget -= 1
                    guard let date = source.date(byAdding: .day, value: offset + day, to: start.date)
                        else { throw Issue.date }
                    if let until = rule.until, date > until { return (dates, clipped) }
                    // COUNT 从原 DTSTART 算起，先计数，再做 EXDATE 和学期裁剪。
                    emitted += 1
                    if excluded.contains(date) || excludedDays.contains(source.startOfDay(for: date)) { continue }
                    if date >= term.upperBound { return (dates, true) }
                    guard source.dateComponents([.hour, .minute, .second], from: date) == time else { throw Issue.timeZone }
                    if date < term.lowerBound { clipped = true }
                    else { dates.append(date) }
                }
                offset += rule.step
            }
        }
    }

    private struct Rule {
        var count: Int? = 1
        var until: Date?
        var step = 7
        var offsets = [0]

        init(_ field: Property?, start: Stamp) throws {
            guard let field else { return }
            guard field.parameters.isEmpty else { throw Issue.rule }
            var values: [String: String] = [:]
            for part in field.value.uppercased().split(separator: ";", omittingEmptySubsequences: false) {
                let pair = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, !pair[1].isEmpty else { throw Issue.rule }
                let key = String(pair[0])
                guard ["FREQ", "INTERVAL", "BYDAY", "WKST", "COUNT", "UNTIL"].contains(key),
                      values[key] == nil else { throw Issue.rule }
                values[key] = String(pair[1])
            }
            guard values["FREQ"] == "WEEKLY", values["COUNT"] == nil || values["UNTIL"] == nil,
                  let interval = Int(values["INTERVAL"] ?? "1"), (1...53).contains(interval) else { throw Issue.rule }
            step = 7 * interval
            if let value = values["COUNT"] {
                guard let limit = Int(value), limit > 0 else { throw Issue.rule }
                count = limit
            } else { count = nil }
            if let value = values["UNTIL"] {
                let end = value.count == 8 ? value + "T235959" : value
                let stamp = try Stamp(end, fallback: start.calendar.timeZone)
                guard stamp.date >= start.date else { throw Issue.rule }
                until = stamp.date
            }
            let weekdays = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
            let first = start.calendar.component(.weekday, from: start.date) - 1
            guard let weekStart = weekdays.firstIndex(of: values["WKST"] ?? "MO") else { throw Issue.rule }
            let selected = (values["BYDAY"] ?? weekdays[first]).split(separator: ",", omittingEmptySubsequences: false)
            guard selected.count <= 7, Set(selected).count == selected.count,
                  selected.contains(Substring(weekdays[first])) else { throw Issue.rule }
            // 首周从 DTSTART 截起，之后每隔 INTERVAL 周从 WKST 开始。
            let position = (first - weekStart + 7) % 7
            offsets = try selected.map { value in
                guard let day = weekdays.firstIndex(of: String(value)) else { throw Issue.rule }
                return (day - weekStart + 7) % 7 - position
            }.sorted()
        }
    }
}
