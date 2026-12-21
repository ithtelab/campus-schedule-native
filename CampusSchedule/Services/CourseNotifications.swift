import Foundation
import UserNotifications

actor CourseNotifications {
    static let shared = CourseNotifications()
    static let destinationKey = "reminderDestination"
    private static let taskScheduledAtKey = "taskScheduledAt"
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
                     tasksByTerm: [String: [CourseTask]]) async throws {
        try Task.checkCancellation()
        let previous = scheduledWork
        previous?.cancel()
        let work = Task {
            _ = await previous?.result
            try Task.checkCancellation()
            let now = Date()
            let courseEvents = NotificationPlan.make(courses: courses, now: now, enabled: enabled,
                lead: lead, endEnabled: endEnabled, endLead: endLead, limit: .max).map { event in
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
            try await reconcile(events: courseEvents + milestoneEvents + examEvents + tasks.upcoming, tasks: tasks)
        }
        scheduledWork = work
        try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private func reconcile(events: [CourseReminder], tasks: CourseTaskReminderPlan) async throws {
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
        let desired = authorized ? ReminderChanges.prioritized(events, limit: limit) : []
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

        func clearOutdatedTask(_ id: String) {
            // 改期后若替换失败，或在排队时已过新提醒时间，不能在原时间又发一条。
            if pending[id] != nil, id.hasPrefix(CourseTaskReminderPlan.prefix) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
            }
        }
        var firstError: Error?
        for event in changes.additions {
            try Task.checkCancellation()
            guard event.date > Date() else {
                clearOutdatedTask(event.id)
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
            let calendar = event.id.hasPrefix("milestone.") ? MilestoneCounter.calendar : ScheduleRules.calendar
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: event.date)
            components.timeZone = calendar.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: event.id, content: content, trigger: trigger))
            } catch {
                clearOutdatedTask(event.id)
                if firstError == nil { firstError = error }
            }
        }
        try Task.checkCancellation()
        scheduleError = firstError?.localizedDescription
        for observer in observers.values { observer.yield() }
        let now = Date()
        let refill = authorized ? ReminderChanges.refillDate(desired: desired, availableCount: events.count, now: now) : nil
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
