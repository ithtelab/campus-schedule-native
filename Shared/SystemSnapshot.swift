import Foundation
@preconcurrency import ActivityKit

enum SystemSnapshot {
    static let group = Bundle.main.object(forInfoDictionaryKey: "CampusAppGroup") as? String ?? ""
    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("schedule-v1.json")
    }
    struct Payload: Codable {
        var version = 1
        var generatedAt = Date()
        var courses: [CourseOccurrence]
        /// The timeline only contains today's and future sessions. A finished
        /// semester can have a fully populated timetable and no future sessions.
        var hasSavedCourses: Bool
        var reminderLeadMinutes: Int? = nil
        var termID: String? = nil
        /// 组件要独立展示纪念事件，因此一并写入快照。
        /// 旧版本写出的快照没有这个键，解码时缺省为空数组。
        var milestones: [Milestone] = []
        var exams: [ExamSession] = []
        var appearance = AppearancePreferences()
        /// 智能课间组件要按截止时间挑待办，因此课程名在写入时就解析好。
        var tasks: [AgendaTask] = []

        enum CodingKeys: String, CodingKey {
            case version, generatedAt, courses, hasSavedCourses, reminderLeadMinutes, termID, milestones, exams, appearance, tasks
        }

        init(courses: [CourseOccurrence], reminderLeadMinutes: Int? = nil,
             termID: String? = nil, milestones: [Milestone] = [], exams: [ExamSession] = [],
             appearance: AppearancePreferences = .init(), tasks: [AgendaTask] = [], hasSavedCourses: Bool? = nil) {
            self.courses = courses
            self.hasSavedCourses = hasSavedCourses ?? !courses.isEmpty
            self.reminderLeadMinutes = reminderLeadMinutes
            self.termID = termID
            self.milestones = milestones
            self.exams = exams
            self.appearance = appearance
            self.tasks = tasks
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
            generatedAt = try container.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
            let decodedCourses = try container.decode([CourseOccurrence].self, forKey: .courses)
            courses = decodedCourses
            let saved = try container.decodeIfPresent(Bool.self, forKey: .hasSavedCourses)
            hasSavedCourses = saved ?? !decodedCourses.isEmpty
            reminderLeadMinutes = try container.decodeIfPresent(Int.self, forKey: .reminderLeadMinutes)
            termID = try container.decodeIfPresent(String.self, forKey: .termID)
            milestones = try container.decodeIfPresent([Milestone].self, forKey: .milestones) ?? []
            exams = try container.decodeIfPresent([ExamSession].self, forKey: .exams) ?? []
            appearance = (try? container.decode(AppearancePreferences.self, forKey: .appearance)) ?? .init()
            tasks = try container.decodeIfPresent([AgendaTask].self, forKey: .tasks) ?? []
        }
    }
    static func readPayload() -> Payload? {
        guard let url, let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data), payload.version == 1 else { return nil }
        return payload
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
        guard let url else { return }
        try JSONEncoder().encode(Payload(courses: courses, reminderLeadMinutes: leadMinutes, termID: termID,
                                        milestones: milestones, exams: exams, appearance: appearance, tasks: tasks,
                                        hasSavedCourses: hasSavedCourses))
            .write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum CampusWidgetInteractionStore {
    private static let key = "campusWidgetCharacter-v1"
    static func read() -> CampusWidgetInteraction? {
        guard !SystemSnapshot.group.isEmpty,
              let data = UserDefaults(suiteName: SystemSnapshot.group)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(CampusWidgetInteraction.self, from: data)
    }
    static func write(_ value: CampusWidgetInteraction) throws {
        guard !SystemSnapshot.group.isEmpty,
              let defaults = UserDefaults(suiteName: SystemSnapshot.group) else { return }
        defaults.set(try JSONEncoder().encode(value), forKey: key)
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
