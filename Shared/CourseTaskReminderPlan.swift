import Foundation

/// 在截止时间前多少分钟提醒。nil 表示关闭，0 表示截止时。
public enum CourseTaskReminder: Int, Codable, CaseIterable, Sendable {
    case atDeadline = 0, tenMinutes = 10, thirtyMinutes = 30, oneHour = 60, twoHours = 120, oneDay = 1440

    var label: String {
        switch self {
        case .atDeadline: "截止时"
        case .tenMinutes, .thirtyMinutes: "提前 \(rawValue) 分钟"
        case .oneHour, .twoHours: "提前 \(rawValue / 60) 小时"
        case .oneDay: "提前 1 天"
        }
    }

    func date(for due: Date) -> Date {
        // 通知触发器精确到秒。导入文件里的小数秒不能让同一条提醒反复重排。
        Date(timeIntervalSinceReferenceDate: due.timeIntervalSinceReferenceDate.rounded(.down) - Double(rawValue * 60))
    }
}

struct CourseTaskReminderPlan {
    static let prefix = "task."

    /// 已送达的提醒只在待办被处理或改动时移除。打开 App 本身不应清掉尚未阅读的提醒。
    private let active: [String: CourseReminder]
    let upcoming: [CourseReminder]

    init(tasksByTerm: [String: [CourseTask]], now: Date) {
        var active: [String: CourseReminder] = [:]
        for (termID, tasks) in tasksByTerm where !termID.isEmpty {
            for task in tasks where !task.isCompleted && task.isValid && !task.courseID.isEmpty {
                guard let due = task.due, let option = task.reminder else { continue }
                let key = CourseOccurrenceKey(termID: termID, occurrenceID: task.id.uuidString)
                let id = Self.prefix + key.identifier
                let destination = CourseDeepLink.tasksURL(courseID: task.courseID, termID: termID)
                let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = ScheduleRules.calendar.dateComponents([.month, .day, .hour, .minute], from: due)
                let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
                let body = "\(parts.month ?? 0) 月 \(parts.day ?? 0) 日 \(time) 截止"
                active[id] = CourseReminder(date: option.date(for: due), id: id,
                    title: option == .atDeadline ? "待办截止 · \(title)" : "待办提醒 · \(title)",
                    body: body, destination: destination)
            }
        }
        self.active = active
        upcoming = active.values.filter { $0.date > now }.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }
    }

    func shouldClearDelivered(_ event: CourseReminder) -> Bool {
        event.id.hasPrefix(Self.prefix) && active[event.id] != event
    }
}
