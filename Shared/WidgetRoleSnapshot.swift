import Foundation

/// Widget-only projections. Teaching assignments and lesson notes are never part
/// of these values. Legacy snapshots were written before teaching was supported.
struct WidgetRolePayload: Codable, Sendable, Equatable {
    var version = 1
    fileprivate(set) var role: ScheduleRole = .student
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
        case version, role, generatedAt, courses, hasSavedCourses, reminderLeadMinutes, termID, milestones, exams, appearance, tasks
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
        role = try container.decodeIfPresent(ScheduleRole.self, forKey: .role) ?? .student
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

extension WidgetRolePayload {
    // A stale cache must not make a teacher's lesson look like a student's.
    // Student snapshots written before roles shipped carry no isTeaching flag.
    var matchesLessonRole: Bool {
        courses.allSatisfy { ($0.isTeaching == true) == (role == .teacher) }
    }

    func agendaSelection(at date: Date, options: SmartAgendaOptions) -> SmartAgendaSelection {
        var selection = SmartAgenda.select(courses: courses, exams: exams, tasks: tasks, milestones: milestones,
                                           now: date, leadMinutes: reminderLeadMinutes ?? 10, options: options,
                                           courseTermID: termID)
        guard role == .teacher else { return selection }
        func labeled(_ item: SmartAgendaItem?) -> SmartAgendaItem? {
            guard var item, item.kind == .course else { return item }
            item.status = item.urgency == .happening ? "正在授课 · \(item.value) 下课" : item.status + " 授课"
            return item
        }
        selection.primary = labeled(selection.primary)
        selection.secondary = labeled(selection.secondary)
        return selection
    }

    fileprivate var termIDs: Set<String> {
        var result = Set(courses.compactMap(\.termID))
        result.formUnion(tasks.compactMap(\.termID))
        result.formUnion(exams.map(\.termID))
        if let termID { result.insert(termID) }
        return result
    }
}

/// Keep the active payload at the root of the v1 file. The old schedule,
/// appearance and milestone readers can keep decoding it without knowing
/// anything about roles. Replacing one file also removes a deleted role.
struct WidgetRoleSnapshot: Codable, Sendable {
    enum Failure: Error {
        case missingActiveRole, invalidRole, unexpectedVersion, overlappingTerms
    }

    private let active: WidgetRolePayload
    private let alternate: WidgetRolePayload?
    private enum Keys: String, CodingKey { case alternate, role }

    init(activeRole: ScheduleRole, payloads: [ScheduleRole: WidgetRolePayload]) throws {
        guard var main = payloads[activeRole] else { throw Failure.missingActiveRole }
        main.role = activeRole
        let otherRole: ScheduleRole = activeRole == .student ? .teacher : .student
        var other = payloads[otherRole]
        other?.role = otherRole
        try self.init(active: main, alternate: other)
    }

    private init(active: WidgetRolePayload, alternate: WidgetRolePayload?) throws {
        guard active.version == 1 else { throw Failure.unexpectedVersion }
        guard active.matchesLessonRole else { throw Failure.invalidRole }
        if let alternate {
            guard alternate.version == 1 else { throw Failure.unexpectedVersion }
            guard alternate.role != active.role, alternate.matchesLessonRole else { throw Failure.invalidRole }
            guard active.termIDs.isDisjoint(with: alternate.termIDs) else { throw Failure.overlappingTerms }
        }
        self.active = active
        self.alternate = alternate
    }

    init(from decoder: any Decoder) throws {
        let keys = try decoder.container(keyedBy: Keys.self)
        let primary = try WidgetRolePayload(from: decoder)
        let other = try keys.decodeIfPresent(WidgetRolePayload.self, forKey: .alternate)
        if other != nil {
            // Only pre-role snapshots are allowed to omit role identifiers.
            let alt = try keys.nestedContainer(keyedBy: Keys.self, forKey: .alternate)
            guard try keys.decodeIfPresent(ScheduleRole.self, forKey: .role) != nil,
                  try alt.decodeIfPresent(ScheduleRole.self, forKey: .role) != nil else {
                throw Failure.invalidRole
            }
        }
        try self.init(active: primary, alternate: other)
    }

    func encode(to encoder: any Encoder) throws {
        try active.encode(to: encoder)
        var keys = encoder.container(keyedBy: Keys.self)
        try keys.encodeIfPresent(alternate, forKey: .alternate)
    }

    /// nil follows the app. An unavailable fixed role deliberately returns
    /// nil so the widget cannot fall through to a different timetable.
    func payload(for role: ScheduleRole? = nil) -> WidgetRolePayload? {
        guard let role, role != active.role else { return active }
        guard alternate?.role == role else { return nil }
        return alternate
    }

    static func timetableURL(for role: ScheduleRole) -> URL? {
        var components = URLComponents()
        components.scheme = "campusschedule"
        components.host = "timetable"
        components.queryItems = [URLQueryItem(name: "role", value: role.rawValue)]
        return components.url
    }
}
