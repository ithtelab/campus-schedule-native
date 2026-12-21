import Foundation
import AppIntents
@preconcurrency import ActivityKit

struct RespondToCampusCharacterIntent: AppIntent {
    static var title: LocalizedStringResource { "回应校园人物" }
    static var openAppWhenRun: Bool { false }
    @Parameter(title: "课表身份") var roleID: String?

    init() {}
    init(role: ScheduleRole?) { roleID = role?.rawValue }

    func perform() async throws -> some IntentResult {
        let role = roleID.flatMap(ScheduleRole.init(rawValue:))
        guard roleID == nil || role != nil, let payload = SystemSnapshot.readPayload(role: role),
              payload.appearance.allowsCharacterInteraction else { return .result() }
        let now = Date()
        let context = CampusScheduleContext.make(items: payload.courses, now: now,
                                                leadMinutes: payload.reminderLeadMinutes ?? 10)
        let next = CampusWidgetCharacterPlan.toggled(context: context, now: now,
                                                    previous: CampusWidgetInteractionStore.read(role: payload.role))
        try CampusWidgetInteractionStore.write(next, role: payload.role)
        // Button(intent:) 在 perform 返回后由系统刷新时间线，不使用定时器或逐帧 reload。
        return .result()
    }
}

extension CourseActivityAttributes {
    var occurrenceKey: CourseOccurrenceKey { .init(termID: termID, occurrenceID: occurrenceID) }
}

struct EndCourseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "结束本次课程活动" }
    @Parameter(title: "课程实例") var occurrenceID: String
    @Parameter(title: "所属学期") var termID: String?
    init() {}
    init(id: String, termID: String? = nil) {
        occurrenceID = id
        self.termID = termID
    }
    @MainActor func perform() async throws -> some IntentResult {
        let matching = Activity<CourseActivityAttributes>.activities.filter { $0.attributes.occurrenceID == occurrenceID }
        let key: CourseOccurrenceKey
        if let termID {
            key = CourseOccurrenceKey(termID: termID, occurrenceID: occurrenceID)
        } else {
            // 升级前已渲染的按钮可能只带课次 ID，无法归属时不结束其他学期的活动。
            let candidates = Set(matching.map(\.attributes.occurrenceKey))
            guard candidates.count == 1, let only = candidates.first else { return .result() }
            key = only
        }
        let defaults = UserDefaults(suiteName: SystemSnapshot.group) ?? .standard
        var ended = Set(defaults.stringArray(forKey: "endedOccurrences") ?? [])
        ended.insert(key.dismissalID)
        defaults.set(Array(ended), forKey: "endedOccurrences")
        for activity in matching where activity.attributes.occurrenceKey == key {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
