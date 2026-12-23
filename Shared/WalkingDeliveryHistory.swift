import Foundation

/// 系统通知列表可能已被用户清空。只保留实际排入过的提前提醒，用开课时间区分同一课次的改期。
struct WalkingDeliveryHistory: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var fireDate: Date
        var lessonStart: Date
    }

    private(set) var entries: [String: Entry] = [:]

    /// 只有真正提前了触发时间才需要额外记录。这里是候选项，系统接收后才写入 entries。
    static func advances(from base: [CourseReminder], to proposed: [CourseReminder],
                         leadSeconds: Double, prefix: String = "") -> [String: Entry] {
        let original = Dictionary(base.map { ($0.id, $0.date) }, uniquingKeysWith: min)
        var result: [String: Entry] = [:]
        for event in proposed where event.id.hasSuffix(".start") {
            guard let date = original[event.id], event.date < date else { continue }
            result[prefix + event.id] = Entry(fireDate: event.date, lessonStart: date.addingTimeInterval(leadSeconds))
        }
        return result
    }

    /// 待发队列中的时间是权威值。已过触发时间的记录保留到上课，未来却已不在队列的记录立即失效。
    mutating func refresh(now: Date, pendingIDs: Set<String>, pending: [String: Entry], delivered: [String: Entry]) {
        entries = entries.filter { id, item in
            item.fireDate <= now && now < item.lessonStart && !pendingIDs.contains(id)
        }
        for (id, item) in pending where item.lessonStart > now { entries[id] = item }
        for (id, item) in delivered where item.fireDate <= now && now < item.lessonStart {
            // 已改期的课程可以沿用相同通知 ID，旧送达记录不能覆盖新一次排程。
            if let next = pending[id], next.lessonStart != item.lessonStart { continue }
            entries[id] = item
        }
    }

    /// 只在系统接受新请求后写入。恢复普通提醒、取消或替换失败时移除旧记录。
    mutating func update(_ id: String, scheduled: Entry?) {
        entries[id] = scheduled
    }

    func alreadyReminded(_ id: String, lessonStart: Date, now: Date) -> Bool {
        guard let item = entries[id], item.lessonStart == lessonStart else { return false }
        return item.fireDate <= now && now < lessonStart
    }

    func remaining(_ events: [CourseReminder], advances: [String: Entry], leadSeconds: Double, now: Date,
                   key: (String) -> String?) -> [CourseReminder] {
        guard entries.values.contains(where: { $0.fireDate <= now && now < $0.lessonStart }) else { return events }
        return events.filter { event in
            guard let id = key(event.id) else { return true }
            let start = advances[event.id]?.lessonStart ?? event.date.addingTimeInterval(leadSeconds)
            return !alreadyReminded(id, lessonStart: start, now: now)
        }
    }
}
