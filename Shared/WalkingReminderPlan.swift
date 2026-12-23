import Foundation

struct WalkingRoute: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var from = ""
    var to = ""
    var minutes = 10

    static let duration = 1...120

    func validationError(in routes: [Self]) -> String? {
        guard WalkingPlace.isName(from), WalkingPlace.isName(to) else {
            return "请填教学楼或校区名，例如「教学楼 A」或「东校区」，不用写教室号。"
        }
        guard endpoints.count == 2 else { return "请选择两个不同的地点。" }
        guard Self.duration.contains(minutes) else { return "步行时间应为 1 至 120 分钟。" }
        guard !routes.contains(where: { $0.id != id && $0.endpoints == endpoints }) else {
            return "已设置这两个地点之间的步行时间，往返共用一条路线。"
        }
        return nil
    }

    fileprivate var endpoints: Set<String> { [WalkingPlace.key(from), WalkingPlace.key(to)] }
}

struct WalkingSettings: Codable, Equatable, Sendable {
    var enabled = false
    var routes: [WalkingRoute] = []
    var isActive: Bool { enabled && !routes.isEmpty }
}

/// 只用课表明示的楼名和校区，去掉末尾的教室号。避免把「一教」匹配到「十一教」。
struct WalkingPlace {
    let room: String
    let building: String?
    let campus: String?

    static func key(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping.lowercased()
            .filter { !$0.isWhitespace && $0 != "·" && $0 != "•" }
    }

    private static func isRemote(_ text: String) -> Bool {
        let value = key(text)
        return ["网课", "线上", "在线授课", "在线教学", "网络课程", "网络授课", "网络教学", "网络课堂",
                "远程授课", "远程教学", "慕课", "网授", "腾讯会议", "钉钉", "直播", "录播", "云课堂",
                "学习通", "雨课堂", "online", "zoom", "teams", "mooc", "://"]
            .contains { value.contains($0) }
    }

    private static func known(_ text: String) -> Bool {
        let value = key(text)
        return CourseDisplay.room(text) != nil && !isRemote(text)
            && !["待定", "待确认", "待通知", "待安排", "待排", "另行通知", "未定", "未安排", "未指定",
                 "未填写", "未设置", "未知", "暂无", "tbd", "tba", "n/a"]
                .contains { value.contains($0) }
            && !["无", "在线", "网络", "教学楼", "校区"].contains(value)
    }

    private static func removingRoomNumber(_ text: String) -> String {
        text.replacingOccurrences(of: #"[0-9０-９]{2,}[A-Za-z]?(教室|室)?$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "·•-/—")))
    }

    static func isName(_ text: String) -> Bool {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...40).contains(name.count) && name.contains(where: \.isLetter)
            && known(name) && name == removingRoomNumber(name)
    }

    init?(room raw: String, campus assigned: String? = nil, title: String = "") {
        guard let room = CourseDisplay.room(raw), Self.known(room), !Self.isRemote(title),
              assigned.map(Self.isRemote) != true,
              room.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        self.room = room
        var local = room
        var campus = assigned?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let end = room.range(of: "校区")?.upperBound {
            campus = String(room[..<end])
            local = String(room[end...])
        }
        self.campus = campus.flatMap { Self.isName($0) ? $0 : nil }
        let name = Self.removingRoomNumber(local)
        building = Self.isName(name) ? name : nil
        if self.campus == nil && building == nil { return nil }
    }

    /// 已知校区时优先用跨校区时间，再按楼名匹配。两个地点都包含的名称不能当成换楼依据。
    func trip(to other: Self, times: [Set<String>: Int]) -> (from: String, to: String, minutes: Int)? {
        func duration(_ a: String?, _ b: String?) -> Int? {
            guard let a, let b, Self.key(a) != Self.key(b) else { return nil }
            return times[[Self.key(a), Self.key(b)]]
        }
        let target: String
        if let campus = other.campus, !Self.key(other.room).hasPrefix(Self.key(campus)) {
            target = campus + " " + other.room
        } else {
            target = other.room
        }
        if let campus, let time = duration(campus, other.campus) { return (campus, target, time) }
        guard ScheduleRules.needsMove(from: room, to: other.room) == true else { return nil }
        if let time = duration(building, other.building) { return (room, target, time) }
        guard campus.map(Self.key) != other.campus.map(Self.key),
              building.map(Self.key) != other.building.map(Self.key) else { return nil }
        let fromCampus = duration(campus, other.building)
        let toCampus = duration(building, other.campus)
        if let campus, let fromCampus, toCampus == nil { return (campus, target, fromCampus) }
        if let toCampus, fromCampus == nil { return (room, target, toCampus) }
        return nil
    }
}

struct WalkingReminderPlan: Sendable {
    /// 授课校区只供本机排程，按学期、课程分别查找，不写进课次快照。
    var campuses: [String: [String: String]] = [:]
    var settings = WalkingSettings()
    static let margin = 5

    /// 使用原上课提醒的标识和落点。时间充裕时、关闭开关时，原排程完全不变。
    func applying(to events: [CourseReminder], courses: [CourseOccurrence], now: Date) -> [CourseReminder] {
        guard settings.isActive, !events.isEmpty else { return events }
        var minutes: [Set<String>: Int] = [:]
        for route in settings.routes where route.validationError(in: []) == nil {
            minutes[route.endpoints] = route.minutes
        }
        let ordered = courses.filter { $0.start < $0.end }.sorted(by: ScheduleRules.chronological)
        var result = events
        let indices = Dictionary(events.indices.map { (events[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        var previousEnd = Date.distantPast
        for i in ordered.indices.dropLast() {
            let current = ordered[i], next = ordered[i + 1]
            defer { previousEnd = max(previousEnd, current.end) }
            // 与 mergedHandoffs 一样只看当天的下一节。两侧有重叠课时，无法确定人在哪一间教室。
            guard current.start >= previousEnd, current.end <= next.start,
                  i + 2 >= ordered.count || next.end <= ordered[i + 2].start,
                  current.remindersEnabled, next.remindersEnabled,
                  let index = indices[next.occurrenceKey.identifier + ".start"],
                  ScheduleRules.calendar.isDate(current.start, inSameDayAs: next.start) else { continue }
            let gap = next.start.timeIntervalSince(current.end)
            guard gap <= Double(WalkingRoute.duration.upperBound + Self.margin) * 60,
                  let origin = place(current), let destination = place(next),
                  let trip = origin.trip(to: destination, times: minutes),
                  gap <= Double(trip.minutes + Self.margin) * 60 else { continue }
            let latest = next.start.addingTimeInterval(-Double(trip.minutes) * 60)
            let shortfall = Int(ceil(current.end.timeIntervalSince(latest) / 60))
            // 如果出发时间早于上一节课，不能要求用户从还没到的教室出发。
            let impossible = latest <= current.start
            let departure = impossible ? current.end : latest
            // 初次授权或刚启用路线时，错过出发时间仍可收普通提醒。已提前提醒过的课次由排程记录去重。
            guard departure > now else { continue }
            let end = current.isTeaching == true ? "授课结束" : "下课"
            let extra = impossible ? " \(end)后" : shortfall > 0 ? "（\(end)前 \(shortfall) 分钟）" : ""
            let delay = impossible ? "，预计晚 \(shortfall) 分钟到" : ""
            result[index].date = min(result[index].date, departure)
            result[index].body = "\(ScheduleRules.time(departure))\(extra) 从\(trip.from)出发去\(trip.to)，步行约 \(trip.minutes) 分钟\(delay)。"
        }
        return ReminderChanges.prioritized(result, limit: .max)
    }

    private func place(_ course: CourseOccurrence) -> WalkingPlace? {
        // 单次改教室后，原课程上的校区可能已经过期。
        let campus = course.originalRoom == nil ? course.termID.flatMap { campuses[$0]?[course.courseID] } : nil
        return WalkingPlace(room: course.room, campus: campus, title: course.title)
    }
}
