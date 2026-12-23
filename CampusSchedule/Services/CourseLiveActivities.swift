@preconcurrency import ActivityKit
import UIKit
import os

private extension CourseActivityAttributes {
    /// 学期、课程和原课次决定点击目标。调课改了不可更新的属性时应当重新请求活动。
    func represents(_ item: CourseOccurrence, fallbackTermID: String?) -> Bool {
        occurrenceKey == item.occurrenceKey.resolvingTerm(fallbackTermID) && courseID == item.courseID
            && title == item.title && room == item.room && start == item.start && teacher == CourseLivePlan.instructor(item)
    }
}

@MainActor final class CourseLiveActivities {
    static let shared = CourseLiveActivities()
    private typealias CourseActivity = Activity<CourseActivityAttributes>
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "CampusSchedule", category: "CourseLiveActivities")

    private var boundaryTask: Task<Void, Never>?
    private var watchTasks: [String: Task<Void, Never>] = [:]
    private var pending: [String: CourseActivity] = [:]
    private var revision = 0
    private(set) var cleanupDeadline: Date?

    private var defaults: UserDefaults { UserDefaults(suiteName: SystemSnapshot.group) ?? .standard }
    private var suppressed: Set<String> {
        get { Set(defaults.stringArray(forKey: "endedOccurrences") ?? []) }
        set { defaults.set(Array(newValue), forKey: "endedOccurrences") }
    }

    private var activities: [CourseActivity] {
        let current = CourseActivity.activities
        let ids = Set(current.map(\.id))
        return (current + pending.values.filter { !ids.contains($0.id) }).filter {
            $0.activityState != .ended && $0.activityState != .dismissed
        }
    }

    func finish(_ activity: Activity<CourseActivityAttributes>, suppress: Bool) async {
        if suppress { suppressed.insert(activity.attributes.occurrenceKey.dismissalID) }
        watchTasks.removeValue(forKey: activity.id)?.cancel()
        pending.removeValue(forKey: activity.id)
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    enum StartError: LocalizedError {
        case outsideWindow, notAllowed, dismissed
        var errorDescription: String? {
            switch self {
            case .outsideWindow: "实时活动仅在设置的课前提前量内或上课中开启。"
            case .notAllowed: "请在系统设置中允许此 App 使用实时活动。"
            case .dismissed: "本次课程活动已结束，不会自动重新开启。"
            }
        }
    }

    func canOfferManualStart(_ item: CourseOccurrence, termID: String) -> Bool {
        let key = item.occurrenceKey.resolvingTerm(termID)
        return ActivityAuthorizationInfo().areActivitiesEnabled
            && !suppressed.contains(key.dismissalID)
            && !activities.contains { $0.attributes.represents(item, fallbackTermID: termID) }
    }

    func start(_ item: CourseOccurrence, scheduledAt: Date? = nil, lead: Int = 10, termID: String? = nil,
               appearance: AppearancePreferences? = nil) throws {
        let now = Date()
        guard item.start < item.end, item.end > now,
              scheduledAt.map({ $0 < item.end && $0 >= CourseLivePlan.earliestStart(for: item, lead: lead) }) ?? true
        else { throw StartError.outsideWindow }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { throw StartError.notAllowed }
        let key = item.occurrenceKey.resolvingTerm(termID)
        guard !suppressed.contains(key.dismissalID) else { throw StartError.dismissed }
        if activities.contains(where: { $0.attributes.represents(item, fallbackTermID: termID) }) { return }
        let attributes = CourseActivityAttributes(course: item, termID: key.termID)
        let appearance = appearance ?? SystemSnapshot.readAppearance()
        let activity: CourseActivity
        if let scheduledAt, scheduledAt > now, #available(iOS 26.0, *) {
            let content = activityContent(for: item, appearance: appearance, scheduledAt: scheduledAt)
            let alert = item.isTeaching == true
                ? AlertConfiguration(title: "即将授课", body: "请查看授课安排", sound: .default)
                : AlertConfiguration(title: "即将上课", body: "请查看课程安排", sound: .default)
            activity = try CourseActivity.request(attributes: attributes, content: content, pushType: nil, style: .standard,
                alertConfiguration: alert, start: scheduledAt)
            pending[activity.id] = activity
        } else {
            guard scheduledAt.map({ $0 <= now }) ?? true,
                  CourseLivePlan.canStartManually(item, now: now, lead: lead) else { throw StartError.outsideWindow }
            activity = try CourseActivity.request(attributes: attributes, content: activityContent(for: item, appearance: appearance),
                                                   pushType: nil)
        }
        observe(activity)
        updateCleanupSchedule()
    }

    private func activityContent(for item: CourseOccurrence, appearance: AppearancePreferences?,
                                 scheduledAt: Date? = nil) -> ActivityContent<CourseActivityAttributes.ContentState> {
        ActivityContent(state: .init(course: item, appearance: appearance, scheduledAt: scheduledAt), staleDate: item.end)
    }

    private func observe(_ activity: CourseActivity) {
        guard watchTasks[activity.id] == nil else { return }
        watchTasks[activity.id] = Task { @MainActor in
            defer {
                watchTasks[activity.id] = nil
                pending.removeValue(forKey: activity.id)
                updateCleanupSchedule()
            }
            for await state in activity.activityStateUpdates {
                if Task.isCancelled { break }
                if state == .dismissed { suppressed.insert(activity.attributes.occurrenceKey.dismissalID); break }
                if state == .ended { break }
                // staleDate 不能移除系统卡片。进程仍然运行时立即收起，挂起时等下次唤醒。
                if state == .stale, activity.content.state.end <= Date() {
                    await activity.end(nil, dismissalPolicy: .immediate)
                    break
                }
                if state == .active { await refreshPhase(of: activity) }
            }
        }
    }

    /// 预排的活动可能在 App 挂起期间开始。被唤醒后无需等下一次编辑课表。
    private func refreshPhase(of activity: CourseActivity) async {
        var state = activity.content.state
        let now = Date()
        guard activity.activityState == .active, !Task.isCancelled,
              state.hasStarted != true, activity.attributes.start <= now, now < state.end else { return }
        state.hasStarted = true
        await activity.update(ActivityContent(state: state, staleDate: state.end))
    }

    private func updateCleanupSchedule(force: Bool = false) {
        let deadline = activities.map(\.content.state.end).min()
        guard force || deadline != cleanupDeadline else { return }
        cleanupDeadline = deadline
        let refresh = AcademicRefreshService.shared
        refresh.restore()
        refresh.scheduleNext()
    }

    func cleanUpAfterBackgroundWake() async {
        for activity in activities {
            guard !Task.isCancelled else { return }
            if activity.content.state.end <= Date() {
                await finish(activity, suppress: false)
            } else {
                await refreshPhase(of: activity)
            }
        }
        updateCleanupSchedule(force: true)
    }

    func reconcile(items: [CourseOccurrence], enabled: Bool, lead: Int, termID: String? = nil,
                   appearance: AppearancePreferences? = nil) async {
        guard !Task.isCancelled else { return }
        revision += 1
        let currentRevision = revision
        boundaryTask?.cancel()
        let appearance = appearance ?? SystemSnapshot.readAppearance()
        let allowed = enabled && ActivityAuthorizationInfo().areActivitiesEnabled
        let stored = suppressed
        let excluded = CourseLivePlan.scopedDismissals(stored, in: items, fallbackTermID: termID)
        if stored != excluded { suppressed = excluded }
        let planningTime = Date()
        var eligible: [CourseOccurrence] = []
        var dismissedEnds: [Date] = []
        if allowed {
            for item in CourseLivePlan.visible(items: items, now: planningTime) {
                if excluded.contains(item.occurrenceKey.resolvingTerm(termID).dismissalID) {
                    // 手动收起短课后，仍需在它结束时检查同刻开课的另一身份。
                    dismissedEnds.append(item.end)
                } else {
                    eligible.append(item)
                }
            }
        }
        let plan = CourseLivePlan.schedule(items: eligible, now: planningTime, lead: lead)
        var seen: Set<CourseOccurrenceKey> = []
        for activity in activities {
            guard revision == currentRevision, !Task.isCancelled else { return }
            let attributes = activity.attributes
            let state = activity.content.state
            let key = attributes.occurrenceKey
            guard let item = eligible.first(where: { attributes.represents($0, fallbackTermID: termID) }),
                  item.end > Date() else {
                await finish(activity, suppress: false)
                continue
            }
            if #available(iOS 26.0, *), activity.activityState == .pending,
               !plan.contains(where: { entry in
                   // 预排时的提示语不能随内容更新。整学期转为授课后需重排该次提示。
                   guard entry.course.occurrenceKey.resolvingTerm(termID) == key,
                         (state.isTeaching == true) == (item.isTeaching == true),
                         let scheduledStart = state.scheduledStart else { return false }
                   return entry.start == scheduledStart || max(entry.start, scheduledStart) <= planningTime
               }) {
                await finish(activity, suppress: false)
                continue
            }
            // 缩短课前提前量后，旧活动不应继续占着锁屏；让新排程按修改后的时间呈现。
            if activity.activityState == .active,
               CourseLivePlan.earliestStart(for: item, lead: lead) > planningTime {
                await finish(activity, suppress: false)
                continue
            }
            guard seen.insert(key).inserted else {
                await finish(activity, suppress: false)
                continue
            }
            observe(activity)
            let content = activityContent(for: item, appearance: appearance, scheduledAt: state.scheduledStart)
            if content.state != state || activity.content.staleDate != content.staleDate {
                await activity.update(content)
            }
        }
        guard revision == currentRevision, !Task.isCancelled else { return }
        let active = UIApplication.shared.applicationState == .active
        if active {
            for entry in plan where !seen.contains(entry.course.occurrenceKey.resolvingTerm(termID)) {
                do { try start(entry.course, scheduledAt: entry.start, lead: lead, termID: termID, appearance: appearance) }
                catch { logger.notice("ActivityKit declined a course activity: \(error.localizedDescription)") }
            }
        }
        updateCleanupSchedule()
        // 异步更新期间也可能跨过短课的结束点，按本轮排程的时间查找边界，已越过时立即重算。
        let ends = activities.map(\.content.state.end) + dismissedEnds
        let nextBoundary = CourseLivePlan.nextBoundary(plan: plan, activityEnds: ends, now: planningTime)
        guard active, let nextBoundary else { return }
        boundaryTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(max(0, nextBoundary.timeIntervalSinceNow)))
                try Task.checkCancellation()
                boundaryTask = nil
                await reconcile(items: items, enabled: enabled, lead: lead, termID: termID, appearance: appearance)
            } catch {}
        }
    }
}
