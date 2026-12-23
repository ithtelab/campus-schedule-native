import Foundation
import UserNotifications
import CryptoKit

actor CourseNotifications {
    static let shared = CourseNotifications()
    static let destinationKey = "reminderDestination"
    private static let taskScheduledAtKey = "taskScheduledAt"
    private static let walkFireKey = "walkFireDate"
    private static let walkStartKey = "walkLessonStart"
    private var walkingHistory = (try? JSONDecoder().decode(WalkingDeliveryHistory.self,
        from: Data(contentsOf: WalkingLocalFiles.history))) ?? WalkingDeliveryHistory()
    private var retryHistoryWrite = false
    @MainActor private(set) static var refillDeadline: Date?
    private var scheduledWork: Task<Void, Error>?
    private var scheduleError: String?
    private var clearedLegacyTestReminder = false
    private var observers: [UUID: AsyncStream<Void>.Continuation] = [:]

    struct Status: Sendable {
        enum Permission: Equatable, Sendable {
            case needsRequest, denied, quiet, allowed
        }
        var permission: Permission
        var nextCourseReminder: Date?
        var nextTaskReminder: Date?
        var scheduleError: String?
    }

    func authorize() async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return try await center.requestAuthorization(options: [.alert, .sound])
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        @unknown default: return false
        }
    }

    /// 设置写入已有统一排程。页面等排程结束再读取系统队列，避免再次取消、重排。
    func statusChanges() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, observer) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observer.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        observers[id] = observer
        observer.yield()
        return stream
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    func permission() async -> Status.Permission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .needsRequest
        case .denied: return .denied
        case .provisional: return .quiet
        case .authorized, .ephemeral:
            return settings.alertSetting == .enabled ? .allowed : .quiet
        @unknown default: return .denied
        }
    }

    func status() async -> Status {
        let access = await permission()
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        let now = Date()
        func next(_ prefix: String) -> Date? {
            requests.lazy.filter { $0.identifier.hasPrefix(prefix) }
                .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
                .filter { $0 > now }.min()
        }
        return Status(permission: access, nextCourseReminder: next("course."),
                      nextTaskReminder: next(CourseTaskReminderPlan.prefix), scheduleError: scheduleError)
    }

    func synchronize(courses: [CourseOccurrence], enabled: Bool, lead: Int, endEnabled: Bool, endLead: Int,
                     milestones: [Milestone], examsByTerm: [String: [Exam]],
                     tasksByTerm: [String: [CourseTask]], walking: WalkingReminderPlan = .init()) async throws {
        try Task.checkCancellation()
        let previous = scheduledWork
        previous?.cancel()
        let work = Task {
            _ = await previous?.result
            try Task.checkCancellation()
            let now = Date()
            let base = NotificationPlan.make(courses: courses, now: now, enabled: enabled,
                lead: lead, endEnabled: endEnabled, endLead: endLead, limit: .max)
            let leadSeconds = Double(max(0, lead)) * 60
            let proposed = walking.applying(to: base, courses: courses, now: now)
            let advances = walking.settings.isActive
                ? WalkingDeliveryHistory.advances(from: base, to: proposed, leadSeconds: leadSeconds, prefix: "course.") : [:]
            let courseEvents = proposed.map { event in
                var qualified = event
                qualified.id = "course." + event.id
                return qualified
            }
            let milestoneEvents = MilestoneReminderPlan.make(milestones, now: now, limit: .max).map { event in
                CourseReminder(date: event.date, id: event.id, title: event.title, body: event.body,
                               destination: MilestoneDeepLink.url(milestoneID: event.milestoneID))
            }
            let examEvents = examsByTerm.flatMap { termID, exams in
                exams.flatMap { ExamPlan.reminders(for: $0, termID: termID, now: now) }
            }
            let tasks = CourseTaskReminderPlan(tasksByTerm: tasksByTerm, now: now)
            try await reconcile(events: courseEvents + milestoneEvents + examEvents + tasks.upcoming,
                                tasks: tasks, advances: advances, leadSeconds: leadSeconds)
        }
        scheduledWork = work
        try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// 即便外部课表自带的标识中包含课名，本机排程记录也只有摘要和时间。
    private static func walkingKey(_ id: String) -> String {
        Data(SHA256.hash(data: Data(id.utf8))).base64EncodedString()
    }

    private static func walkingEntry(_ request: UNNotificationRequest) -> (String, WalkingDeliveryHistory.Entry)? {
        guard let fire = request.content.userInfo[walkFireKey] as? NSNumber,
              let start = request.content.userInfo[walkStartKey] as? NSNumber else { return nil }
        return (walkingKey(request.identifier), .init(fireDate: Date(timeIntervalSinceReferenceDate: fire.doubleValue),
                                                     lessonStart: Date(timeIntervalSinceReferenceDate: start.doubleValue)))
    }

    private func reconcile(events: [CourseReminder], tasks: CourseTaskReminderPlan,
                           advances: [String: WalkingDeliveryHistory.Entry], leadSeconds: Double) async throws {
        let center = UNUserNotificationCenter.current()
        let pendingRequests = await center.pendingNotificationRequests()
        let settings = await center.notificationSettings()
        let delivered = await center.deliveredNotifications()
        try Task.checkCancellation()
        let legacyID = "reminder.test"
        if !clearedLegacyTestReminder {
            center.removeDeliveredNotifications(withIdentifiers: [legacyID])
            clearedLegacyTestReminder = true
        }
        let requests = pendingRequests.filter { $0.identifier != legacyID }
        if requests.count != pendingRequests.count {
            center.removePendingNotificationRequests(withIdentifiers: [legacyID])
        }
        let authorization = settings.authorizationStatus
        let authorized = authorization == .authorized || authorization == .provisional || authorization == .ephemeral
        let managed = requests.filter {
            $0.identifier.hasPrefix("course.") || $0.identifier.hasPrefix("milestone.") || $0.identifier.hasPrefix("exam.")
                || $0.identifier.hasPrefix(CourseTaskReminderPlan.prefix)
        }
        let limit = max(0, 64 - (requests.count - managed.count))
        let checkedAt = Date()
        var history = walkingHistory
        defer {
            if retryHistoryWrite || history != walkingHistory {
                walkingHistory = history
                do {
                    try WalkingLocalFiles.write(history, to: WalkingLocalFiles.history)
                    retryHistoryWrite = false
                } catch {
                    retryHistoryWrite = true
                    if scheduleError == nil { scheduleError = "换楼提醒的发送记录未能保存，重新打开后可能重复提醒。" }
                    for observer in observers.values { observer.yield() }
                }
            }
        }
        func isStart(_ id: String) -> Bool { id.hasPrefix("course.") && id.hasSuffix(".start") }
        let pendingIDs = Set(managed.filter { isStart($0.identifier) }.map { Self.walkingKey($0.identifier) })
        let queued = Dictionary(managed.compactMap(Self.walkingEntry), uniquingKeysWith: { _, last in last })
        let sent = Dictionary(delivered.compactMap { Self.walkingEntry($0.request) }, uniquingKeysWith: { _, last in last })
        history.refresh(now: checkedAt, pendingIDs: pendingIDs, pending: queued, delivered: sent)
        // 即使用户已关闭换楼提醒或删除了路线，也不要为已提前提醒的同一课次再排一条。
        let remaining = history.remaining(events, advances: advances, leadSeconds: leadSeconds, now: checkedAt) { id in
            isStart(id) ? Self.walkingKey(id) : nil
        }
        let desired = authorized ? ReminderChanges.prioritized(remaining, limit: limit) : []
        func reminder(_ request: UNNotificationRequest, date: Date) -> CourseReminder {
            let destination = (request.content.userInfo[Self.destinationKey] as? String).flatMap { URL(string: $0) }
            return CourseReminder(date: date, id: request.identifier, title: request.content.title,
                                  body: request.content.body, destination: destination)
        }
        let stale = delivered.compactMap { notification -> String? in
            let request = notification.request
            guard request.identifier.hasPrefix(CourseTaskReminderPlan.prefix) else { return nil }
            // 送达可能延迟，比较原定触发时间而不是实际送达时间。
            let timestamp = request.content.userInfo[Self.taskScheduledAtKey] as? NSNumber
            let planned = timestamp.map { Date(timeIntervalSinceReferenceDate: $0.doubleValue) } ?? .distantPast
            return tasks.shouldClearDelivered(reminder(request, date: planned)) ? request.identifier : nil
        }
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
        let pending = Dictionary(uniqueKeysWithValues: managed.map { request in
            let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantPast
            return (request.identifier, reminder(request, date: date))
        })
        let changes = ReminderChanges(pending: pending, desired: desired)
        center.removePendingNotificationRequests(withIdentifiers: changes.obsolete)
        for id in changes.obsolete where isStart(id) {
            let token = Self.walkingKey(id)
            if let item = history.entries[token], item.fireDate > checkedAt {
                history.update(token, scheduled: nil)
            }
        }
        for event in desired where pending[event.id] == event {
            if let entry = advances[event.id] { history.update(Self.walkingKey(event.id), scheduled: entry) }
        }

        func clearOutdatedRequest(_ id: String) {
            // 替换失败也不能继续发送旧的待办时间或已停用的换楼路线。
            if pending[id] != nil, id.hasPrefix(CourseTaskReminderPlan.prefix) || isStart(id) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                if isStart(id) { history.update(Self.walkingKey(id), scheduled: nil) }
            }
        }
        var firstError: Error?
        for event in changes.additions {
            try Task.checkCancellation()
            guard event.date > Date() else {
                clearOutdatedRequest(event.id)
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.sound = .default
            if let destination = event.destination {
                content.userInfo = [Self.destinationKey: destination.absoluteString]
            }
            if event.id.hasPrefix(CourseTaskReminderPlan.prefix) {
                content.userInfo[Self.taskScheduledAtKey] = event.date.timeIntervalSinceReferenceDate
            }
            if let advance = advances[event.id] {
                content.userInfo[Self.walkFireKey] = advance.fireDate.timeIntervalSinceReferenceDate
                content.userInfo[Self.walkStartKey] = advance.lessonStart.timeIntervalSinceReferenceDate
            }
            let calendar = event.id.hasPrefix("milestone.") ? MilestoneCounter.calendar : ScheduleRules.calendar
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: event.date)
            components.timeZone = calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: event.id, content: content, trigger: trigger))
                if isStart(event.id) {
                    history.update(Self.walkingKey(event.id), scheduled: advances[event.id])
                }
            } catch {
                clearOutdatedRequest(event.id)
                if firstError == nil { firstError = error }
            }
        }
        try Task.checkCancellation()
        scheduleError = firstError?.localizedDescription
        for observer in observers.values { observer.yield() }
        let now = Date()
        let refill = authorized ? ReminderChanges.refillDate(desired: desired, availableCount: remaining.count, now: now) : nil
        await Self.scheduleRefill(at: firstError == nil ? refill : now.addingTimeInterval(30 * 60))
        if let firstError { throw firstError }
    }

    @MainActor private static func scheduleRefill(at date: Date?) {
        guard date != refillDeadline else { return }
        refillDeadline = date
        let refresh = AcademicRefreshService.shared
        refresh.restore()
        refresh.scheduleNext()
    }
}
