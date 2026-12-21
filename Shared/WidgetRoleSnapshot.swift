import Foundation

/// Widget-only projections. Teaching assignments and lesson notes are never part
/// of these values. Legacy snapshots were written before teaching was supported.
struct WidgetRolePayload: Codable, Sendable, Equatable {
    var version = 1
    private(set) var role: ScheduleRole = .student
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
        let decodedRole = try container.decodeIfPresent(ScheduleRole.self, forKey: .role) ?? .student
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
        assignRole(decodedRole)
    }

    /// 共享容器是最后一道边界。即使旧写入端忘记脱敏，也不转交授课备注或教师字段。
    fileprivate mutating func assignRole(_ newRole: ScheduleRole) {
        role = newRole
        guard role == .teacher else { return }
        for index in courses.indices where !courses[index].teacher.isEmpty {
            courses[index].teacher = ""
        }
        for index in tasks.indices where tasks[index].title != "授课待办" {
            tasks[index].title = "授课待办"
        }
    }
}

extension WidgetRolePayload {
    // A stale cache must not make a teacher's lesson look like a student's.
    // Student snapshots written before roles shipped carry no isTeaching flag.
    var matchesLessonRole: Bool {
        courses.allSatisfy { ($0.isTeaching == true) == (role == .teacher) }
    }

    func agendaSelection(at date: Date, options: SmartAgendaOptions) -> SmartAgendaSelection {
        agendaPresentation(at: date, options: options).selection
    }

    func agendaPresentation(at date: Date, options: SmartAgendaOptions)
        -> (selection: SmartAgendaSelection, clock: WidgetTeachingClock?) {
        var selection = SmartAgenda.select(courses: courses, exams: exams, tasks: tasks, milestones: milestones,
                                           now: date, leadMinutes: reminderLeadMinutes ?? 10, options: options,
                                           courseTermID: termID)
        guard role == .teacher else { return (selection, nil) }
        func clock(_ item: SmartAgendaItem?) -> WidgetTeachingClock? {
            guard let item else { return nil }
            switch item.target {
            case .course(_, let term, let id):
                guard let course = courses.first(where: { $0.id == id && ($0.termID ?? termID) == term }) else { return nil }
                return WidgetTeachingClock(course: course, now: date)
            case .exam(let id, let term):
                guard let exam = exams.first(where: { $0.id == id && $0.termID == term }) else { return nil }
                return WidgetTeachingClock(exam: exam, now: date)
            case .task, .milestone:
                // 授课待办只展示通用标题，纪念事件在两种身份间共享。
                return nil
            }
        }
        let primary = clock(selection.primary)
        if let primary { selection.primary?.status = primary.status }
        if let secondary = clock(selection.secondary) { selection.secondary?.status = secondary.compact }
        return (selection, primary)
    }

    fileprivate var termIDs: Set<String> {
        var result = Set(courses.compactMap(\.termID))
        result.formUnion(tasks.compactMap(\.termID))
        result.formUnion(exams.map(\.termID))
        if let termID { result.insert(termID) }
        return result
    }
}

/// 授课身份来自快照，不从课程名、班级或本地化后的状态文案推断。
/// 只保留锁屏需要的时刻、相对日期和阶段，普通组件与智能组件共用。
struct WidgetTeachingClock: Equatable, Sendable {
    let isExam: Bool
    let active: Bool
    let changedRoom: Bool
    let day: String
    let time: String

    init(course: CourseOccurrence, now: Date) {
        isExam = false
        active = course.start <= now
        changedRoom = CourseLivePlan.changedFrom(course) != nil
        day = SmartAgenda.dayLabel(course.start, now: now, calendar: ScheduleRules.calendar)
        time = ScheduleRules.time(active ? course.end : course.start)
    }

    init(exam: ExamSession, now: Date) {
        isExam = true
        active = exam.start <= now
        changedRoom = false
        day = exam.dateLabel(relativeTo: now)
        time = ScheduleRules.time(active ? exam.end : exam.start)
    }

    var when: String { active || day == "今天" ? time : "\(day) \(time)" }

    var status: String {
        if isExam { return active ? "授课考试 · \(time) 结束" : "授课 · \(when) 开考" }
        return active ? "正在授课 · \(time) 下课" : "授课 · \(when)"
    }

    var compact: String {
        if isExam { return active ? "授课考试至 \(time)" : "授课考试 \(when)" }
        return active ? "授课至 \(time)" : "授课 \(when)"
    }

    var changedRoomTitle: String { "授课换教室" }

    var dialAction: String {
        if active { return isExam ? "结束" : "下课" }
        if day != "今天" { return day.replacingOccurrences(of: "月", with: "/").replacingOccurrences(of: "日", with: "") }
        if changedRoom { return "换教室" }
        return isExam ? "开考" : "上课"
    }

    var dialRole: String { isExam ? "授课考试" : "授课" }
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
        main.assignRole(activeRole)
        let otherRole: ScheduleRole = activeRole == .student ? .teacher : .student
        var other = payloads[otherRole]
        other?.assignRole(otherRole)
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
