import Foundation
@preconcurrency import ActivityKit

enum SystemSnapshot {
    static let group = Bundle.main.object(forInfoDictionaryKey: "CampusAppGroup") as? String ?? ""
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("schedule-v1.json")
    }
    typealias Payload = WidgetRolePayload

    static func readPayload(role: ScheduleRole? = nil) -> Payload? {
        guard let url, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        if role == nil {
            // The default widgets only need the active projection.
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
                  payload.version == 1, payload.matchesLessonRole else { return nil }
            return payload
        }
        return (try? JSONDecoder().decode(WidgetRoleSnapshot.self, from: data))?.payload(for: role)
    }
    /// 排程之后仍可能切换形象。实时活动只需要外观，避免每次展开灵动岛都解出一学期的课次。
    private struct AppearanceSnapshot: Decodable {
        let version: Int?
        let appearance: AppearancePreferences?
    }
    static func readAppearance() -> AppearancePreferences? {
        guard let url, let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let snapshot = try? JSONDecoder().decode(AppearanceSnapshot.self, from: data),
              (snapshot.version ?? 1) == 1 else { return nil }
        return snapshot.appearance
    }
    static func read() -> [CourseOccurrence] { readPayload()?.courses ?? [] }
    static func readMilestones() -> [Milestone] { readPayload()?.milestones ?? [] }
    static func write(_ courses: [CourseOccurrence], leadMinutes: Int = 10, termID: String? = nil,
                      milestones: [Milestone] = [], exams: [ExamSession] = [],
                      appearance: AppearancePreferences = .init(), tasks: [AgendaTask] = [], hasSavedCourses: Bool? = nil) throws {
        let payload = Payload(courses: courses, reminderLeadMinutes: leadMinutes, termID: termID,
                              milestones: milestones, exams: exams, appearance: appearance, tasks: tasks,
                              hasSavedCourses: hasSavedCourses)
        try write(activeRole: .student, payloads: [.student: payload])
    }

    static func write(activeRole: ScheduleRole, payloads: [ScheduleRole: Payload]) throws {
        guard let url else { return }
        let snapshot = try WidgetRoleSnapshot(activeRole: activeRole, payloads: payloads)
        try JSONEncoder().encode(snapshot)
            .write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum CampusWidgetInteractionStore {
    // 已安装组件的旧互动记录只属于学生。两份课表即使课次 ID 相同也不共用姿势。
    private static func key(for role: ScheduleRole) -> String {
        role == .student ? "campusWidgetCharacter-v1" : "campusWidgetCharacter-v1.teacher"
    }
    static func read(role: ScheduleRole) -> CampusWidgetInteraction? {
        guard !SystemSnapshot.group.isEmpty,
              let data = UserDefaults(suiteName: SystemSnapshot.group)?.data(forKey: key(for: role)) else { return nil }
        return try? JSONDecoder().decode(CampusWidgetInteraction.self, from: data)
    }
    static func write(_ value: CampusWidgetInteraction, role: ScheduleRole) throws {
        guard !SystemSnapshot.group.isEmpty,
              let defaults = UserDefaults(suiteName: SystemSnapshot.group) else { return }
        defaults.set(try JSONEncoder().encode(value), forKey: key(for: role))
    }
}

struct CourseActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var end: Date
        var nextTitle: String?
        var nextRoom: String?
        // 旧活动没有以下三个字段，保持可解码。旧主题字段由 Codable 自动忽略。
        var originalRoom: String? = nil
        var wasRescheduled: Bool? = nil
        var hasStarted: Bool? = nil
        var decorationDensity: DecorationDensity? = nil
        var persona: CampusPersona? = nil
        var scheduledStart: Date? = nil
    }
    var occurrenceID: String
    var title: String
    var room: String
    var start: Date
    /// 教师只用于展开态与锁屏卡片，紧凑态为门牌或下课时刻保留空间。
    var teacher: String = ""
    var courseID: String? = nil
    var termID: String? = nil
}
