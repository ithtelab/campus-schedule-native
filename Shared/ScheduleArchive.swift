import Foundation

/// 版本化的课表备份格式。
///
/// 内部模型会继续演进，但已经导出的文件必须始终能读回来，因此这里使用独立的
/// 传输结构，而不是直接编码 `DemoCourse`。字段一律用原始类型，不引用界面层类型。
///
/// `semesters` 是数组，即使当前只写一个学期：多学期功能上线后，旧文件仍然有效，
/// 新文件也只是多填几个元素，不需要再升版本重新设计。
public struct ScheduleArchive: Codable, Equatable {
    static let maximumSemesters = 40
    /// 当前写出的格式版本。读取时接受 1...currentSchema，超出范围明确报错而不是猜。
    public static let currentSchema = 3

    public var schema: Int
    public var exportedAt: Date
    public var appVersion: String?
    public var semesters: [ArchivedSemester]
    /// 纪念事件跨学期存在，因此挂在根上而不是某个学期里。
    /// 旧备份没有这个键，缺省为空数组即可读回。
    public var milestones: [Milestone]

    var requiredSchema: Int {
        // 旧客户端不能识别授课学期，误读后重新同步会丢失备课记录。
        if semesters.contains(where: { $0.containsTeachingData }) { return 3 }
        return semesters.contains { term in
            !term.courseTasks.isEmpty || term.exams.contains { $0.reminders?.isEnabled == true }
        } ? 2 : 1
    }

    public init(schema: Int = ScheduleArchive.currentSchema, exportedAt: Date = Date(),
                appVersion: String? = nil, semesters: [ArchivedSemester],
                milestones: [Milestone] = []) {
        self.schema = schema
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.semesters = semesters
        self.milestones = milestones
    }

    enum CodingKeys: String, CodingKey {
        case schema, exportedAt, appVersion, semesters, milestones
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schema = try container.decode(Int.self, forKey: .schema)
        exportedAt = try container.decode(Date.self, forKey: .exportedAt)
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion)
        semesters = try container.decode([ArchivedSemester].self, forKey: .semesters)
        milestones = try container.decodeIfPresent([Milestone].self, forKey: .milestones) ?? []
    }
}

public struct ArchivedSemester: Codable, Equatable {
    public var id: String
    public var name: String
    public var startDate: Date
    public var totalWeeks: Int
    public var periods: [ArchivedPeriod]
    public var courses: [ArchivedCourse]
    public var exceptions: [ArchivedException]
    /// 较早的备份没有考试字段；解码时缺省为空数组，旧文件仍然可读。
    public var exams: [Exam]
    public var courseTasks: [CourseTask]
    public var role: ScheduleRole
    public var teachingRecords: [TeachingRecord]

    /// 两份重名学期在恢复预览中也能区分。
    public var displayName: String { "\(name) · \(role.title)" }

    /// 完整导入和单学期恢复使用相同的内容预览。
    public var restoreSummary: String {
        let counts = "\(courses.count) 门课 · \(exams.count) 场考试 · \(courseTasks.count) 条待办"
        return role == .teacher ? counts + " · \(teachingRecords.count) 条备课记录" : counts
    }

    fileprivate var containsTeachingData: Bool {
        role == .teacher || !teachingRecords.isEmpty || courses.contains { $0.teaching != nil }
    }

    public init(id: String, name: String, startDate: Date, totalWeeks: Int,
                periods: [ArchivedPeriod], courses: [ArchivedCourse], exceptions: [ArchivedException],
                exams: [Exam] = [], courseTasks: [CourseTask] = [],
                role: ScheduleRole = .student, teachingRecords: [TeachingRecord] = []) {
        self.id = id
        self.name = name
        self.startDate = startDate
        self.totalWeeks = totalWeeks
        self.periods = periods
        self.courses = courses
        self.exceptions = exceptions
        self.exams = exams
        self.courseTasks = courseTasks
        self.role = role
        self.teachingRecords = teachingRecords
    }

    enum CodingKeys: String, CodingKey {
        case id, name, startDate, totalWeeks, periods, courses, exceptions, exams, courseTasks, role, teachingRecords
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        startDate = try container.decode(Date.self, forKey: .startDate)
        totalWeeks = try container.decode(Int.self, forKey: .totalWeeks)
        periods = try container.decode([ArchivedPeriod].self, forKey: .periods)
        courses = try container.decode([ArchivedCourse].self, forKey: .courses)
        exceptions = try container.decode([ArchivedException].self, forKey: .exceptions)
        exams = try container.decodeIfPresent([Exam].self, forKey: .exams) ?? []
        courseTasks = try container.decodeIfPresent([CourseTask].self, forKey: .courseTasks) ?? []
        role = try container.decodeIfPresent(ScheduleRole.self, forKey: .role) ?? .student
        teachingRecords = try container.decodeIfPresent([TeachingRecord].self, forKey: .teachingRecords) ?? []
    }
}

public struct ArchivedPeriod: Codable, Equatable {
    public var index: Int
    public var start: String
    public var end: String

    public init(index: Int, start: String, end: String) {
        self.index = index
        self.start = start
        self.end = end
    }
}

public struct ArchivedCourse: Codable, Equatable {
    public var id: String
    public var sourceID: String?
    public var title: String
    public var room: String
    public var teacher: String
    /// 0 表示周一，与内部模型一致。
    public var weekday: Int
    public var startPeriod: Int
    public var endPeriod: Int
    /// 内部 `CourseColor` 的原始值，例如 "blue"。未知值导入时回退到默认色。
    public var color: String
    public var weeks: [Int]
    public var remindersEnabled: Bool
    public var teaching: TeachingAssignment?

    public init(id: String, sourceID: String? = nil, title: String, room: String, teacher: String,
                weekday: Int, startPeriod: Int, endPeriod: Int, color: String, weeks: [Int],
                remindersEnabled: Bool = true, teaching: TeachingAssignment? = nil) {
        self.id = id
        self.sourceID = sourceID
        self.title = title
        self.room = room
        self.teacher = teacher
        self.weekday = weekday
        self.startPeriod = startPeriod
        self.endPeriod = endPeriod
        self.color = color
        self.weeks = weeks
        self.remindersEnabled = remindersEnabled
        self.teaching = teaching
    }
}

public struct ArchivedException: Codable, Equatable {
    public var id: String
    public var courseID: String
    public var day: Date
    public var cancelled: Bool
    public var start: Date?
    public var end: Date?
    public var room: String?

    public init(id: String, courseID: String, day: Date, cancelled: Bool = false,
                start: Date? = nil, end: Date? = nil, room: String? = nil) {
        self.id = id
        self.courseID = courseID
        self.day = day
        self.cancelled = cancelled
        self.start = start
        self.end = end
        self.room = room
    }
}

// MARK: - 校验

public enum ArchiveError: LocalizedError, Equatable {
    case unsupportedSchema(Int)
    case emptySemesterList
    case tooManySemesters(Int)
    case invalidTotalWeeks(Int)
    case emptyPeriods(String)
    case nonPositivePeriod(String, Int)
    case malformedTime(String, String)
    case duplicatePeriodIndex(String, Int)
    case courseOutsidePeriodRange(String, String)
    case invalidWeekday(String, Int)
    case invalidPeriodRange(String, String)
    case weeksOutsideTerm(String, String)
    case duplicateCourseID(String)
    case duplicateSemesterID(String)
    case duplicateExceptionID(String)
    case exceptionWithoutCourse(String)
    case duplicateExamID(String)
    case invalidExam(String, String)
    case invalidCourseTasks(String)
    case invalidTeachingData(String)
    case duplicateMilestoneID(String)
    case invalidMilestone(String, String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            "备份格式版本 \(version) 不受支持，请升级 App 后再试。"
        case .emptySemesterList:
            "备份里没有任何学期数据。"
        case .tooManySemesters(let count):
            "备份包含 \(count) 个学期，超出当前版本可处理的数量。"
        case .invalidTotalWeeks(let weeks):
            "学期总周数 \(weeks) 不在 1…53 范围内。"
        case .emptyPeriods(let semester):
            "「\(semester)」没有任何节次时间。"
        case .nonPositivePeriod(let semester, let index):
            "「\(semester)」的节次编号 \(index) 必须为正数。"
        case .malformedTime(let semester, let value):
            "「\(semester)」的时间「\(value)」不是 HH:mm 格式。"
        case .duplicatePeriodIndex(let semester, let index):
            "「\(semester)」的节次 \(index) 重复出现。"
        case .courseOutsidePeriodRange(let title, let semester):
            "课程「\(title)」引用了「\(semester)」不存在的节次。"
        case .invalidWeekday(let title, let weekday):
            "课程「\(title)」的星期 \(weekday) 不在 0…6 范围内。"
        case .invalidPeriodRange(let title, let semester):
            "「\(semester)」中课程「\(title)」的开始节次不在有效范围内，或结束节次早于开始节次。"
        case .weeksOutsideTerm(let title, let semester):
            "课程「\(title)」的周次超出「\(semester)」的学期范围。"
        case .duplicateCourseID(let id):
            "课程标识 \(id) 重复出现。"
        case .duplicateSemesterID(let id):
            "学期标识 \(id) 重复出现。"
        case .duplicateExceptionID(let id):
            "调课记录标识 \(id) 重复出现。"
        case .exceptionWithoutCourse(let id):
            "调课记录指向了不存在的课程 \(id)。"
        case .duplicateExamID(let id):
            "考试标识 \(id) 重复出现。"
        case .invalidExam(let id, let reason):
            "考试 \(id) 数据无效：\(reason)。"
        case .invalidCourseTasks(let semester):
            "「\(semester)」包含无效、重复或未关联课程的待办。"
        case .invalidTeachingData(let semester):
            "「\(semester)」的授课身份、教学班或备课记录与原课次不符，请核对备份。"
        case .duplicateMilestoneID(let id):
            "纪念事件标识 \(id) 重复出现。"
        case .invalidMilestone(let id, let reason):
            "纪念事件 \(id) 数据无效：\(reason)。"
        }
    }
}

public extension ScheduleArchive {
    /// 先校验原始记录，再按旧版课表的生效顺序合并同一课次的历次调整。
    func validated() throws -> ScheduleArchive {
        guard schema >= 1, schema <= ScheduleArchive.currentSchema else {
            throw ArchiveError.unsupportedSchema(schema)
        }
        guard !semesters.isEmpty else { throw ArchiveError.emptySemesterList }
        // 上限按「一个人在校期间可能保留的学期数」放宽，同时避免恶意文件撑爆内存。
        guard semesters.count <= Self.maximumSemesters else { throw ArchiveError.tooManySemesters(semesters.count) }

        var result = self
        var semesterIDs = Set<String>()
        for (index, semester) in semesters.enumerated() {
            guard semesterIDs.insert(semester.id).inserted else {
                throw ArchiveError.duplicateSemesterID(semester.id)
            }
            guard (1...53).contains(semester.totalWeeks) else {
                throw ArchiveError.invalidTotalWeeks(semester.totalWeeks)
            }
            guard !semester.periods.isEmpty else { throw ArchiveError.emptyPeriods(semester.name) }

            var indices = Set<Int>()
            for period in semester.periods {
                guard period.index > 0 else { throw ArchiveError.nonPositivePeriod(semester.name, period.index) }
                guard indices.insert(period.index).inserted else {
                    throw ArchiveError.duplicatePeriodIndex(semester.name, period.index)
                }
                guard Self.isClockTime(period.start), Self.isClockTime(period.end) else {
                    throw ArchiveError.malformedTime(
                        semester.name,
                        Self.isClockTime(period.start) ? period.end : period.start
                    )
                }
            }
            let highest = indices.max() ?? 0

            var courseIDs = Set<String>()
            for course in semester.courses {
                guard courseIDs.insert(course.id).inserted else {
                    throw ArchiveError.duplicateCourseID(course.id)
                }
                guard (0...6).contains(course.weekday) else {
                    throw ArchiveError.invalidWeekday(course.title, course.weekday)
                }
                guard course.startPeriod > 0, course.endPeriod >= course.startPeriod,
                      indices.contains(course.startPeriod), indices.contains(course.endPeriod),
                      course.endPeriod <= highest else {
                    throw ArchiveError.invalidPeriodRange(course.title, semester.name)
                }
                guard course.weeks.allSatisfy({ $0 >= 1 && $0 <= semester.totalWeeks }), !course.weeks.isEmpty else {
                    throw ArchiveError.weeksOutsideTerm(course.title, semester.name)
                }
            }

            var exceptionIDs = Set<String>()
            for exception in semester.exceptions {
                guard exceptionIDs.insert(exception.id).inserted else {
                    throw ArchiveError.duplicateExceptionID(exception.id)
                }
                guard courseIDs.contains(exception.courseID) else {
                    throw ArchiveError.exceptionWithoutCourse(exception.courseID)
                }
            }
            // 重复 ID 和孤立记录须先报错，不能被后写入的记录掩盖。
            let effective = CourseAdjustment.effectiveExceptions(semester.exceptions)
            if effective.count != semester.exceptions.count {
                result.semesters[index].exceptions = effective
            }

            var examIDs = Set<String>()
            for exam in semester.exams {
                guard examIDs.insert(exam.id).inserted else {
                    throw ArchiveError.duplicateExamID(exam.id)
                }
                switch ExamPlan.validate(exam) {
                case .valid: break
                case .missingTitle: throw ArchiveError.invalidExam(exam.id, "缺少考试科目")
                case .malformedTime(let value): throw ArchiveError.invalidExam(exam.id, "时间「\(value)」格式不正确")
                case .endBeforeStart: throw ArchiveError.invalidExam(exam.id, "结束时间早于开始时间")
                }
            }
            guard CourseTask.isValid(semester.courseTasks, courseIDs: courseIDs) else {
                throw ArchiveError.invalidCourseTasks(semester.name)
            }
            if semester.containsTeachingData {
                // 课程 ID 的唯一性已在上方校验，记录还须指向课程原排的实际教学周。
                guard schema >= 3, semester.role == .teacher,
                      semester.courses.allSatisfy({ $0.teaching?.isValid != false }),
                      TeachingRecord.isValid(semester.teachingRecords, role: semester.role,
                          weeksByCourse: Dictionary(uniqueKeysWithValues: semester.courses.map { ($0.id, Set($0.weeks)) }))
                else { throw ArchiveError.invalidTeachingData(semester.name) }
            }
        }

        // 纪念事件挂在根上，跨学期共用一个列表。
        var milestoneIDs = Set<String>()
        for milestone in milestones {
            guard milestoneIDs.insert(milestone.id).inserted else {
                throw ArchiveError.duplicateMilestoneID(milestone.id)
            }
            guard !milestone.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ArchiveError.invalidMilestone(milestone.id, "缺少名称")
            }
            guard (0...365).contains(milestone.reminderDaysBefore) else {
                throw ArchiveError.invalidMilestone(milestone.id, "提前提醒天数超出范围")
            }
        }
        // 空课表和只有考试的学期也必须能备份、同步和恢复。
        return result
    }

    /// 只接受 00:00…23:59 的定点时间，拒绝 "8:00"、"24:00" 这类会静默偏移的写法。
    static func isClockTime(_ value: String) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]) else { return false }
        return (0...23).contains(hour) && (0...59).contains(minute)
    }

    var courseCount: Int { semesters.reduce(0) { $0 + $1.courses.count } }
    var teachingRecordCount: Int { semesters.reduce(0) { $0 + $1.teachingRecords.count } }

    /// 人类可读的摘要，用于导入前的确认提示。
    var summary: String {
        let names = semesters.map(\.displayName).joined(separator: "、")
        let span = semesters.count == 1 ? "\(semesters[0].totalWeeks) 周" : "\(semesters.count) 个学期"
        let adjustments = semesters.reduce(0) { $0 + $1.exceptions.count }
        var base = "\(names) · \(span) · \(courseCount) 门课程 · \(adjustments) 条调课"
        if teachingRecordCount > 0 { base += " · \(teachingRecordCount) 条备课记录" }
        return milestones.isEmpty ? base : base + " · \(milestones.count) 个纪念事件"
    }
}

// MARK: - 编解码

public extension ScheduleArchive {
    /// 导出的字节应当可读、可 diff，便于用户自己检查，也便于排查问题。
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(iso8601Formatter(fractional: true).string(from: date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = iso8601Formatter(fractional: true).date(from: text) { return date }
            if let date = iso8601Formatter(fractional: false).date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法解析时间 \(text)")
        }
        return decoder
    }

    /// ISO8601DateFormatter 不是 Sendable，不能在并发域共享实例，因此按需构造。
    static func iso8601Formatter(fractional: Bool) -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractional
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter
    }

    func encoded() throws -> Data { try Self.encoder().encode(self) }

    /// 解码并立即校验，导入路径应优先使用这个入口。
    static func decoded(from data: Data) throws -> ScheduleArchive {
        try decodedUnvalidated(from: data).validated()
    }

    /// 只解码不校验：仅在需要展示原始内容做诊断时使用。
    static func decodedUnvalidated(from data: Data) throws -> ScheduleArchive {
        try decoder().decode(ScheduleArchive.self, from: data)
    }
}
