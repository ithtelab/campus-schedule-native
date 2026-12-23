import Foundation

extension CourseOccurrenceKey {
    /// 110.1 的记录只存原课次 ID（以日期时间戳结尾）。后缀区分新旧记录。
    var dismissalID: String { termID == nil ? occurrenceID : identifier + "|ended" }
}

enum CourseLivePlan {
    enum Phase: Equatable, Sendable {
        case upcoming, inClass, ended, needsUpdate
    }

    enum CompactValue: Equatable, Sendable {
        case room(String), endsAt(String), ended, needsUpdate
    }

    /// 旧版没有学期的收起记录只能迁移到唯一匹配的课次，避免一条记录屏蔽两个学期。
    static func scopedDismissals(_ stored: Set<String>, in items: [CourseOccurrence],
                                 fallbackTermID: String?) -> Set<String> {
        guard !stored.isEmpty else { return [] }
        let legacy = Dictionary(grouping: items.filter { stored.contains($0.id) }, by: \.id)
        var result = stored
        for (id, candidates) in legacy {
            result.remove(id)
            let keys = Set(candidates.map { $0.occurrenceKey.resolvingTerm(fallbackTermID) })
            if keys.count == 1, let key = keys.first { result.insert(key.dismissalID) }
        }
        return result
    }

    /// staleDate 只标记内容过期。遇到时钟回拨或旧版本快照，按实际结束时刻判断是否下课。
    static func phase(start: Date, end: Date, now: Date, isStale: Bool) -> Phase {
        if now >= end { return .ended }
        if isStale || end <= start { return .needsUpdate }
        return now < start ? .upcoming : .inClass
    }

    /// 调整了这一次的教室，和前后两节本来就在不同教室，是两种不同的提醒。
    static func changedFrom(_ course: CourseOccurrence) -> String? {
        guard course.wasRescheduled,
              let original = knownRoom(course.originalRoom), let current = knownRoom(course.room),
              ScheduleRules.needsMove(from: original, to: current) == true else { return nil }
        return original
    }

    static func knownRoom(_ value: String?) -> String? {
        CourseDisplay.room(value)
    }

    /// 刚从学生学期转来的课程仍保留原教师，不能写入授课活动。
    static func instructor(_ course: CourseOccurrence) -> String {
        course.isTeaching == true ? "" : course.teacher
    }

    /// 课前可直接找教室；不截取长地点的末尾，以免丢掉教学楼。
    /// 如果系统稍后才刷新卡片，课前的教室和下课时刻仍然有效。
    static func compactValue(phase: Phase, room: String, end: Date) -> CompactValue {
        switch phase {
        case .upcoming:
            if let known = knownRoom(room) {
                var code = NowStatus.shorten(known).filter { !$0.isWhitespace && $0 != "·" }
                // B 楼 · 508 可以完整写作 B508，第二教学楼北区 1205 则不能只保留 1205。
                let parts = code.split(separator: "楼", omittingEmptySubsequences: false)
                if parts.count == 2, parts[0].count == 1, parts[0].first?.isLetter == true,
                   parts[1].allSatisfy(\.isNumber) {
                    code = String(parts[0]) + String(parts[1])
                }
                if (1...5).contains(code.count), code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                   code.contains(where: \.isNumber) {
                    return .room(code)
                }
            }
            return .endsAt(compactTime(end: end))
        case .inClass: return .endsAt(compactTime(end: end))
        case .ended: return .ended
        case .needsUpdate: return .needsUpdate
        }
    }

    /// 为同一天下一节给出信息，不把普通转场写成临时调课。
    static func handoff(room: String, nextRoom: String?, nextTitle: String?) -> String? {
        let title = nextTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let destination = knownRoom(nextRoom), let current = knownRoom(room),
           ScheduleRules.needsMove(from: current, to: destination) == true {
            return "下节去 \(NowStatus.shorten(destination))"
        }
        guard let title, !title.isEmpty else { return nil }
        return "下节 \(title)"
    }

    static func earliestStart(for course: CourseOccurrence, lead: Int) -> Date {
        course.start.addingTimeInterval(-Double(min(120, max(0, lead))) * 60)
    }
    static func canStartManually(_ course: CourseOccurrence, now: Date, lead: Int) -> Bool {
        course.start < course.end && now >= earliestStart(for: course, lead: lead) && now < course.end
    }

    /// 各身份原先记录的下一节在合并后可能失效。输入按开始时刻排序，同刻沿用调用方的优先顺序。
    static func mergedHandoffs(in sorted: [CourseOccurrence], hideMuted: Bool = false) -> [CourseOccurrence] {
        let mixedRoles = sorted.contains { $0.isTeaching == true } && sorted.contains { $0.isTeaching != true }
        guard mixedRoles || (hideMuted && sorted.contains { !$0.remindersEnabled }) else { return sorted }
        let calendar = ScheduleRules.calendar
        let days = Dictionary(grouping: sorted, by: { calendar.startOfDay(for: $0.start) })
        return sorted.map { item in
            let day = days[calendar.startOfDay(for: item.start)] ?? []
            // 先确定真实下一节，再按通知权限隐藏，避免静音课被跳过后指向更晚一节。
            let following = ScheduleRules.nextOnSameDay(after: item, in: day)
            let muted = hideMuted && following?.remindersEnabled == false
            guard mixedRoles || muted else { return item }
            let next = muted ? nil : following
            // 同名同地的连续课无需额外添加重复的「下节」提示。
            if item.nextTitle == nil, item.nextRoom == nil, next?.title == item.title, next?.room == item.room {
                return item
            }
            var updated = item
            updated.nextTitle = next?.title
            updated.nextRoom = next?.room
            return updated
        }
    }

    /// 仅实时活动需要同刻择一。保留另一身份较晚结束的课次，供下一次边界刷新使用。
    static func combining(current: [CourseOccurrence], other: [CourseOccurrence], now: Date) -> [CourseOccurrence] {
        let preferred = current.filter { $0.end > now && $0.start < $0.end }
        let occupiedUntil = Dictionary(preferred.map { ($0.start, $0.end) }, uniquingKeysWith: max)
        let additional = other.filter {
            $0.end > now && $0.start < $0.end && $0.end > (occupiedUntil[$0.start] ?? .distantPast)
        }
        let preferTeaching = preferred.first?.isTeaching == true
        let ordered = (preferred + additional).sorted {
            if $0.start == $1.start, ($0.isTeaching == true) != ($1.isTeaching == true) {
                return ($0.isTeaching == true) == preferTeaching
            }
            return ScheduleRules.chronological($0, $1)
        }
        return mergedHandoffs(in: ordered)
    }

    /// 合并列表把当前身份放在同刻的首位。每次刷新先排除已结束的课，再选择仍在进行的身份。
    static func visible(items: [CourseOccurrence], now: Date) -> [CourseOccurrence] {
        var teachingByStart: [Date: Bool] = [:]
        return items.filter { item in
            guard item.end > now, item.start < item.end else { return false }
            let teaching = item.isTeaching == true
            if let role = teachingByStart[item.start] { return role == teaching }
            teachingByStart[item.start] = teaching
            return true
        }
    }

    static func schedule(items: [CourseOccurrence], now: Date, lead: Int) -> [(course: CourseOccurrence, start: Date)] {
        let upcoming = visible(items: items, now: now).sorted(by: ScheduleRules.chronological)
        guard let first = upcoming.first else { return [] }
        var plan = [(course: first, start: earliestStart(for: first, lead: lead))]
        let calendar = ScheduleRules.calendar
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
        var previousEnd = first.end
        for course in upcoming.dropFirst() where course.start < endOfTomorrow {
            guard plan.count < 4 else { break }
            guard course.start >= previousEnd else { continue }
            plan.append((course, max(previousEnd, earliestStart(for: course, lead: lead))))
            previousEnd = course.end
        }
        return plan
    }
    /// 提前量的边界与真正的上课边界都需要更新，避免整节课保留课前版式。
    static func nextBoundary(plan: [(course: CourseOccurrence, start: Date)], activityEnds: [Date], now: Date) -> Date? {
        (plan.flatMap { [$0.start, $0.course.start, $0.course.end] } + activityEnds).filter { $0 > now }.min()
    }

    // Compact island displays a stable clock time, never a multi-hour truncated timer.
    static func compactTime(end: Date) -> String { ScheduleRules.time(end) }
}

/// 锁屏、各尺寸的灵动岛以及模拟器预览都读取同一个时间点的内容。
struct CourseLivePresentation: Equatable, Sendable {
    let course: CourseOccurrence
    let phase: CourseLivePlan.Phase

    init(course: CourseOccurrence, now: Date, isStale: Bool = false) {
        self.course = course
        phase = CourseLivePlan.phase(start: course.start, end: course.end, now: now, isStale: isStale)
    }

    var originalRoom: String? { CourseLivePlan.changedFrom(course) }
    var isTeaching: Bool { course.isTeaching == true }
    /// 与系统动态的“几分钟后 / 前”并排，App 挂起时仍可读出时间含义。
    var timeLabel: String {
        switch phase {
        case .upcoming: isTeaching ? "授课" : "上课"
        case .inClass: isTeaching ? "授课结束" : "下课"
        case .ended: isTeaching ? "授课已结束" : "已下课"
        case .needsUpdate: isTeaching ? "授课待更新" : "待更新"
        }
    }
    var room: String { CourseLivePlan.knownRoom(course.room).map(NowStatus.shorten) ?? "地点待确认" }
    var teacher: String? {
        guard phase == .upcoming || phase == .inClass else { return nil }
        return CourseDisplay.teacher(CourseLivePlan.instructor(course))
    }
    var title: String {
        let value = course.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? (isTeaching ? "本次授课" : "本次课程") : value
    }
    var timeRange: String { "\(ScheduleRules.time(course.start))–\(ScheduleRules.time(course.end))" }
    var compactValue: CourseLivePlan.CompactValue {
        CourseLivePlan.compactValue(phase: phase, room: course.room, end: course.end)
    }

    /// 标题顺序随任务变化。调课后赶路先找教室，落座后恢复课名。
    var headline: String {
        phase == .upcoming && originalRoom != nil ? "改到 \(room)" : title
    }

    var detail: String {
        switch phase {
        case .ended: return ScheduleRules.time(course.end) + (isTeaching ? " 结束" : " 下课")
        case .needsUpdate: return isTeaching ? "打开课间册核对授课表" : "打开课间册核对课表"
        case .upcoming: return originalRoom == nil ? room : title
        case .inClass: return originalRoom == nil ? room : "已改到 \(room)"
        }
    }

    var note: String? {
        switch phase {
        case .upcoming:
            if let originalRoom { return "原 \(NowStatus.shorten(originalRoom))" }
            return course.wasRescheduled ? "本次已调整" : nil
        case .inClass:
            return CourseLivePlan.handoff(room: course.room, nextRoom: course.nextRoom, nextTitle: course.nextTitle)
        case .needsUpdate, .ended:
            return nil
        }
    }

    var accessibilitySummary: String {
        var fragments = [headline, detail]
        if isTeaching {
            let role: String = switch phase {
            case .upcoming: "即将授课"
            case .inClass: "授课中"
            case .ended: "授课已结束"
            case .needsUpdate: "授课信息待更新"
            }
            fragments.insert(role, at: 0)
        }
        switch phase {
        case .upcoming, .inClass:
            fragments.append(contentsOf: [teacher ?? "", timeRange, note ?? ""])
        case .ended: if !isTeaching { fragments.append("已下课") }
        case .needsUpdate: if !isTeaching { fragments.append("信息待更新") }
        }
        return fragments.filter { !$0.isEmpty }.joined(separator: "，")
    }
}
