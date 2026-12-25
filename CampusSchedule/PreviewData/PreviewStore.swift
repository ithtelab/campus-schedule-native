import Foundation
import Observation
import WidgetKit

/// A restore started from an import or first-run sheet must still match
/// the original local data when the user accepts the replacement.
struct LocalRestoreSnapshot: Equatable {
    let activeTermID: String
    let terms: [String: PreviewStore.TermContent]
    let milestones: [Milestone]

    @MainActor init(_ store: PreviewStore) {
        activeTermID = store.activeTermID
        terms = store.termContents
        milestones = store.milestones
    }

    @MainActor static func blockReason(_ store: PreviewStore) -> String? {
        if store.storageReadOnly { return "本机数据已受保护，请到「设置」的「数据与同步」中恢复。" }
        if store.pendingCloudConflict != nil { return "请先到「数据与同步」核对本机和 iCloud 中的课表。" }
        if store.cloudSyncEnabled { return "这台设备正在同步。请到「设置」的「数据与同步」查看或恢复课表。" }
        return nil
    }

    struct Changed: LocalizedError {
        var errorDescription: String? { "本机数据或同步状态已变化，请取消预览，重新核对后再恢复。" }
    }
}

struct DemoCourse: Identifiable, Codable, Equatable {
    let id: String
    var sourceID: String? = nil
    var remindersEnabled = true
    let title: String
    let room: String
    let teacher: String
    let weekday: Int
    let startPeriod: Int
    let endPeriod: Int
    let startTime: String
    let endTime: String
    let color: CourseColor
    var weeks: Set<Int> = Set(1...20)
    var teaching: TeachingAssignment? = nil
    /// 该次安排被调课过（时间或地点与课程原定不同）。
    var wasRescheduled = false
    /// 原定教室，仅在调课换教室时有值。
    var originalRoom: String?
    /// 周次规律，用于课表角标。
    var weekPattern: WeekPattern = .everyWeek
    var shortRoom: String { Self.shorten(room) }

    /// 教室名的缩写规则。与状态条共用 `NowStatus.shorten`，只保留一个实现。
    static func shorten(_ room: String) -> String { NowStatus.shorten(room) }

    func replacingTimes(start: String, end: String) -> DemoCourse {
        var result = DemoCourse(id: id, title: title, room: room, teacher: teacher,
            weekday: weekday, startPeriod: startPeriod, endPeriod: endPeriod,
            startTime: start, endTime: end, color: color, weeks: weeks)
        result.sourceID = sourceID; result.remindersEnabled = remindersEnabled
        result.teaching = teaching
        result.wasRescheduled = wasRescheduled; result.originalRoom = originalRoom; result.weekPattern = weekPattern
        return result
    }
}

struct DemoPeriod: Identifiable, Codable, Equatable {
    let id: Int
    var start: String
    var end: String
}

/// 本机课表及用户设置。模拟器的界面验收使用独立内存数据。
@MainActor @Observable
final class PreviewStore {
    var selectedWeek = 8
    var reminderPreview = true { didSet { save() } }
    var reminderMinutes = 10 { didSet { save() } }
    /// A welcome screen is an installation decision. Do not infer it from a deleted or temporarily unavailable timetable.
    var introduction: FirstRunRoute?
    static let didFinishIntroductionKey = "campus.didFinishIntroduction"

    func finishIntroduction() {
        if !isPreview { UserDefaults.standard.set(true, forKey: Self.didFinishIntroductionKey) }
        introduction = nil
    }

    /// 单个学期的全部内容。多学期共用一个容器，靠 `activeTermID` 切换。
    struct TermContent: Codable, Equatable {
        var name: String
        var startDate: Date
        var totalWeeks: Int
        var periods: [DemoPeriod]
        var courses: [DemoCourse]
        var exceptions: [CourseException] = []
        var exams: [Exam] = []
        var courseTasks: [CourseTask] = []
        /// This distinction matters when the semester is the only change before the first iCloud sync.
        var calendarConfirmed = false
        var role: ScheduleRole = .student
        var teachingRecords: [TeachingRecord] = []
        // Local-only marker. A restored or cloud-replaced school timetable
        // cannot silently reuse a verified session from a different revision.
        var schoolRevision: UUID?

        enum CodingKeys: String, CodingKey { case name, startDate, totalWeeks, periods, courses, exceptions, exams, courseTasks, calendarConfirmed, role, teachingRecords, schoolRevision }

        init(name: String, startDate: Date, totalWeeks: Int, periods: [DemoPeriod],
             courses: [DemoCourse], exceptions: [CourseException] = [], exams: [Exam] = [], courseTasks: [CourseTask] = []) {
            self.name = name
            self.startDate = startDate
            self.totalWeeks = totalWeeks
            self.periods = periods
            self.courses = courses
            self.exceptions = exceptions
            self.exams = exams
            self.courseTasks = courseTasks
        }

        // 考试字段是后加的，旧数据没有它，缺省为空以避免迁移失败。
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            startDate = try container.decode(Date.self, forKey: .startDate)
            totalWeeks = try container.decode(Int.self, forKey: .totalWeeks)
            periods = try container.decode([DemoPeriod].self, forKey: .periods)
            courses = try container.decode([DemoCourse].self, forKey: .courses)
            let savedChanges = try container.decodeIfPresent([CourseException].self, forKey: .exceptions) ?? []
            exceptions = CourseAdjustment.effectiveExceptions(savedChanges)
            exams = try container.decodeIfPresent([Exam].self, forKey: .exams) ?? []
            courseTasks = try container.decodeIfPresent([CourseTask].self, forKey: .courseTasks) ?? []
            // An older saved term may have only a manually chosen start date. Never discard it as a new blank term.
            calendarConfirmed = try container.decodeIfPresent(Bool.self, forKey: .calendarConfirmed) ?? true
            role = try container.decodeIfPresent(ScheduleRole.self, forKey: .role) ?? .student
            teachingRecords = try container.decodeIfPresent([TeachingRecord].self, forKey: .teachingRecords) ?? []
            schoolRevision = try container.decodeIfPresent(UUID.self, forKey: .schoolRevision)
        }
    }

    /// 所有学期的内容，键是学期标识。
    @ObservationIgnored private var occurrenceCache: [String: [CourseOccurrence]] = [:]
    @ObservationIgnored private var agendaCache: [ScheduleRole: (day: Date, courses: [CourseOccurrence])] = [:]
    var termContents: [String: TermContent] = [:] {
        didSet {
            // Read through termContents first so Observation still tracks the dependency on a cache hit.
            occurrenceCache.removeAll(keepingCapacity: true)
            agendaCache.removeAll(keepingCapacity: true)
            save()
        }
    }
    /// 当前正在查看的学期。
    var lastRoleTerms: [String: String] = [:]
    var activeTermID = "" {
        didSet {
            guard activeTermID != oldValue else { return }
            if let role = termContents[activeTermID]?.role { lastRoleTerms[role.rawValue] = activeTermID }
            save()
        }
    }
    var activeRole: ScheduleRole { activeContent?.role ?? .student }
    var hasBothRoles: Bool { Set(termContents.values.map(\.role)).count > 1 }
    var roleNavigationRevision = 0
    var terms: [TermSummary] { terms(for: activeRole) }

    func terms(for role: ScheduleRole) -> [TermSummary] {
        allTerms.filter { termContents[$0.id]?.role == role }
    }

    /// 学期列表，按开学日期从新到旧。
    var allTerms: [TermSummary] {
        TermSelection.sorted(termContents.map { TermSummary(id: $0.key, name: $0.value.name,
                                                            startDate: $0.value.startDate,
                                                            totalWeeks: $0.value.totalWeeks) })
    }

    private var activeContent: TermContent? { termContents[activeTermID] }

    /// 写入活动学期后统一保存，避免每个字段各写一次。
    private func mutateActive(_ change: (inout TermContent) -> Void) {
        guard !storageReadOnly else { errorMessage = storageIssue; return }
        guard var content = termContents[activeTermID] else { return }
        change(&content)
        if !content.courseTasks.isEmpty {
            let courseIDs = Set(content.courses.map(\.id))
            content.courseTasks.removeAll { !courseIDs.contains($0.courseID) }
        }
        if !content.teachingRecords.isEmpty {
            content.teachingRecords.removeAll { record in
                !content.courses.contains { $0.id == record.courseID && $0.weeks.contains(record.week) }
            }
        }
        termContents[activeTermID] = content
    }

    // MARK: 活动学期字段（保持既有调用方式）

    var semesterName: String {
        get { activeContent?.name ?? "" }
        set { mutateActive { $0.name = newValue } }
    }
    var semesterStart: Date {
        get { activeContent?.startDate ?? ScheduleRules.calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))! }
        set { mutateActive { $0.startDate = newValue } }
    }
    var totalWeeks: Int {
        get { activeContent?.totalWeeks ?? 20 }
        set { mutateActive { $0.totalWeeks = newValue } }
    }
    var periods: [DemoPeriod] {
        get { activeContent?.periods ?? PreviewStore.defaultPeriods }
        set { mutateActive { $0.periods = newValue } }
    }
    var courses: [DemoCourse] {
        get { activeContent?.courses ?? [] }
        set { mutateActive { $0.courses = newValue } }
    }

    func courses(in termID: String) -> [DemoCourse] { termContents[termID]?.courses ?? [] }
    func periods(in termID: String) -> [DemoPeriod] { termContents[termID]?.periods ?? [] }
    func exams(in termID: String) -> [Exam] { termContents[termID]?.exams ?? [] }

    func saveCourse(_ course: DemoCourse, replacingExisting: Bool, termID: String? = nil) -> Bool {
        let target = termID ?? activeTermID
        guard !storageReadOnly, var content = termContents[target] else { return false }
        if content.role == .teacher && !replacingExisting && course.teaching?.groups.isEmpty != false {
            errorMessage = "请先填写教学班。"
            return false
        }
        if let assignment = course.teaching, content.role != .teacher || !assignment.isValid {
            errorMessage = "请检查这门课的教学班和校区。"
            return false
        }
        if replacingExisting {
            guard let index = content.courses.firstIndex(where: { $0.id == course.id }) else {
                errorMessage = "这门课程已移除，请返回课表查看。"
                return false
            }
            let previous = content.courses[index]
            if content.teachingRecords.contains(where: { $0.courseID == course.id && !course.weeks.contains($0.week) }) {
                errorMessage = "被移除的周次已有备课记录。请先在课程详情核对或清空这些记录。"
                return false
            }
            if previous.weekday != course.weekday || previous.weeks != course.weeks {
                let losesChange = content.exceptions.contains { change in
                    guard change.courseID == course.id else { return false }
                    let week = ScheduleRules.week(on: change.day, semesterStart: content.startDate)
                    let weekday = (ScheduleRules.calendar.component(.weekday, from: change.day) + 5) % 7
                    return previous.weeks.contains(week) && previous.weekday == weekday
                        && (course.weekday != weekday || !course.weeks.contains(week))
                }
                if losesChange {
                    errorMessage = "这次修改会让已有调课或停课失效，请先在课程详情恢复对应记录。"
                    return false
                }
            }
            var updated = course
            updated.remindersEnabled = content.courses[index].remindersEnabled
            content.courses[index] = updated
        } else {
            content.courses.append(course)
        }
        return commitBatch { termContents[target] = content }
    }

    func setCourseReminders(_ enabled: Bool, courseID: String, termID: String) -> Bool {
        guard !storageReadOnly, var content = termContents[termID],
              let index = content.courses.firstIndex(where: { $0.id == courseID }) else { return false }
        content.courses[index].remindersEnabled = enabled
        return commitBatch { termContents[termID] = content }
    }

    var exceptions: [CourseException] {
        get { activeContent?.exceptions ?? [] }
        set { mutateActive { $0.exceptions = newValue } }
    }

    func updateCourseException(_ exception: CourseException, termID: String, deleting: Bool = false) -> Bool {
        guard !storageReadOnly else { errorMessage = storageIssue; return false }
        guard var content = termContents[termID],
              let course = content.courses.first(where: { $0.id == exception.courseID }) else {
            errorMessage = "原课程已移除，请返回课表查看。"
            return false
        }
        let calendar = ScheduleRules.calendar
        let originalDay = calendar.startOfDay(for: exception.day)
        let week = ScheduleRules.week(on: originalDay, semesterStart: content.startDate)
        let weekday = (calendar.component(.weekday, from: originalDay) + 5) % 7
        guard (1...content.totalWeeks).contains(week), course.weeks.contains(week), weekday == course.weekday else {
            errorMessage = "原课程日期已变化，请重新打开该课程。"
            return false
        }
        let occurrenceID = course.id + ":" + String(Int(originalDay.timeIntervalSince1970))
        let currentChanges = content.exceptions.filter {
            $0.courseID == course.id && calendar.isDate($0.day, inSameDayAs: originalDay)
        }
        if deleting {
            // 恢复时必须核对整条记录。同一个 ID 的教室或时间也可能已在别处改过。
            guard currentChanges.last == exception else {
                errorMessage = "这次调整已变更或移除，请重新打开课程核对。"
                return false
            }
            guard let start = ScheduleRules.date(day: originalDay, time: course.startTime),
                  let end = ScheduleRules.date(day: originalDay, time: course.endTime), end > start else {
                errorMessage = "原上课时间无效，请检查课程设置。"
                return false
            }
            if let conflict = ScheduleRules.newConflict(in: occurrences(in: termID), replacing: occurrenceID,
                                                        start: start, end: end) {
                errorMessage = "恢复后会与「\(conflict.title)」\(time(conflict.start))–\(time(conflict.end)) 重叠，请先调整冲突课程。"
                return false
            }
        } else if !exception.cancelled {
            guard let start = exception.start, let end = exception.end, end > start,
                  calendar.isDate(start, inSameDayAs: end),
                  (1...content.totalWeeks).contains(ScheduleRules.week(on: start, semesterStart: content.startDate)) else {
                errorMessage = "调课须在本学期内，开始和结束时间须在同一天。"
                return false
            }
            if let existing = occurrences(in: termID).first(where: { $0.id == occurrenceID }),
               existing.start == start, existing.end == end,
               (CourseDisplay.room(exception.room) ?? course.room) == existing.room {
                // A harmless repeated request must not create a local override
                // that blocks the next verified classroom change.
                errorMessage = nil
                return true
            }
            if let conflict = ScheduleRules.newConflict(in: occurrences(in: termID), replacing: occurrenceID,
                                                        start: start, end: end) {
                errorMessage = "调课后会与「\(conflict.title)」\(time(conflict.start))–\(time(conflict.end)) 重叠。"
                return false
            }
        }
        content.exceptions.removeAll { $0.courseID == exception.courseID && calendar.isDate($0.day, inSameDayAs: originalDay) }
        if !deleting { content.exceptions.append(exception) }
        let saved = commitBatch { termContents[termID] = content }
        if saved { errorMessage = nil }
        return saved
    }
    var exams: [Exam] {
        get { activeContent?.exams ?? [] }
        set { mutateActive { $0.exams = newValue } }
    }

    var courseTasks: [CourseTask] { activeContent?.courseTasks ?? [] }

    func courseTasks(in termID: String) -> [CourseTask] { termContents[termID]?.courseTasks ?? [] }

    /// 把全部学期里未完成且有截止时间的待办投影成组件用的形状。
    ///
    /// 课程名在这里解析：组件进程拿不到学期容器，只拿得到快照。
    /// 没有截止时间的待办不参与挑选 —— 它们无法判断紧急程度。
    nonisolated static func agendaTasks(from terms: [String: TermContent]) -> [AgendaTask] {
        terms.flatMap { termID, content in
            let titles = Dictionary(uniqueKeysWithValues: content.courses.map { ($0.id, $0.title) })
            return content.courseTasks.compactMap { task -> AgendaTask? in
                guard !task.isCompleted, let due = task.due,
                      let courseTitle = titles[task.courseID] else { return nil }
                let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return nil }
                return AgendaTask(id: task.id.uuidString, courseID: task.courseID,
                                   courseTitle: courseTitle, title: title, due: due, termID: termID)
            }
        }
    }

    func updateCourseTask(_ task: CourseTask, termID: String, deleting: Bool = false) -> Bool {
        guard !storageReadOnly, var content = termContents[termID],
              content.courses.contains(where: { $0.id == task.courseID }), task.isValid else { return false }
        content.courseTasks.removeAll { $0.id == task.id }
        if !deleting { content.courseTasks.append(task) }
        return commitBatch { termContents[termID] = content }
    }

    /// A delayed undo must never resurrect a deleted task or overwrite a later edit.
    @discardableResult
    func setTaskCompletion(_ completed: Bool, matching task: CourseTask, termID: String) -> Bool {
        guard !storageReadOnly, var content = termContents[termID],
              let i = content.courseTasks.firstIndex(of: task) else { return false }
        content.courseTasks[i].isCompleted = completed
        return commitBatch { termContents[termID] = content }
    }

    @discardableResult
    func updateMilestone(_ item: Milestone, deleting: Bool = false) -> Bool {
        guard !storageReadOnly else { errorMessage = storageIssue; return false }
        if !deleting && item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorMessage = "请填写事件名称。"
            return false
        }
        return commitBatch {
            if deleting { milestones.removeAll { $0.id == item.id } }
            else if let index = milestones.firstIndex(where: { $0.id == item.id }) { milestones[index] = item }
            else { milestones.append(item) }
        }
    }

    func updateExam(_ exam: Exam, termID: String, deleting: Bool = false) -> Bool {
        guard !storageReadOnly, termID == activeTermID, var content = activeContent else { return false }
        content.exams.removeAll { $0.id == exam.id }
        if !deleting { content.exams.append(exam) }
        return commitBatch { termContents[termID] = content }
    }

    func examSession(for target: ExamDeepLink.Target) -> ExamSession? {
        let termID = target.termID ?? activeTermID
        guard let exam = termContents[termID]?.exams.first(where: { $0.id == target.examID }) else { return nil }
        return ExamSession(exam: exam, termID: termID)
    }

    /// 当前学期即将到来的考试。
    var upcomingExams: [Exam] { ExamPlan.upcoming(exams.filter { $0.id != "" }, now: now) }

    static let defaultPeriods: [DemoPeriod] = [
        .init(id: 1, start: "08:00", end: "08:45"), .init(id: 2, start: "08:50", end: "09:35"),
        .init(id: 3, start: "10:00", end: "10:45"), .init(id: 4, start: "10:50", end: "11:35"),
        .init(id: 5, start: "14:00", end: "14:45"), .init(id: 6, start: "14:50", end: "15:35"),
        .init(id: 7, start: "16:00", end: "16:45"), .init(id: 8, start: "16:50", end: "17:35"),
        .init(id: 9, start: "19:00", end: "19:45"), .init(id: 10, start: "19:50", end: "20:35")
    ]

    #if targetEnvironment(simulator)
    private static let sampleCourses: [DemoCourse] = [
        .init(id: "math-mon", title: "高等数学", room: "教学楼 A · 302", teacher: "陈老师", weekday: 0, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35", color: .blue),
        .init(id: "english-mon", title: "大学英语", room: "教学楼 B · 205", teacher: "林老师", weekday: 0, startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35", color: .purple),
        .init(id: "design-mon", title: "设计基础", room: "艺术楼 · 401", teacher: "周老师", weekday: 0, startPeriod: 7, endPeriod: 8, startTime: "16:00", endTime: "17:35", color: .orange),
        .init(id: "code-tue", title: "程序设计", room: "实验楼 · 502", teacher: "王老师", weekday: 1, startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35", color: .green),
        .init(id: "math-wed", title: "高等数学", room: "教学楼 A · 302", teacher: "陈老师", weekday: 2, startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35", color: .blue),
        .init(id: "sport-wed", title: "大学体育", room: "东区体育馆", teacher: "刘老师", weekday: 2, startPeriod: 5, endPeriod: 6, startTime: "14:00", endTime: "15:35", color: .green),
        .init(id: "english-thu", title: "大学英语", room: "教学楼 B · 205", teacher: "林老师", weekday: 3, startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35", color: .purple),
        .init(id: "design-fri", title: "设计基础", room: "艺术楼 · 401", teacher: "周老师", weekday: 4, startPeriod: 5, endPeriod: 6, startTime: "14:00", endTime: "15:35", color: .orange)
    ]

    #endif

    private let testingInMemory: Bool
    var isPreview: Bool {
        #if targetEnvironment(simulator)
        testingInMemory || ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_TAB"] != nil
        #else
        false
        #endif
    }
    var clockDate = Date()
    #if targetEnvironment(simulator)
    // In a multi-semester scenario switching timetables must not also change the clock.
    private var previewCalendarAnchor: Date?
    #endif
    var timeText: String { time(now) }
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = ScheduleRules.calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    func time(_ date: Date) -> String { Self.clockFormatter.string(from: date) }
    var now: Date {
        #if targetEnvironment(simulator)
        if isPreview {
            let env = ProcessInfo.processInfo.environment
            let scene = env["CAMPUS_PREVIEW_SCENE"] ?? ""
            let clock = env["CAMPUS_PREVIEW_TIME"] ?? ["tasks":"14:36", "active":"10:42", "done":"19:46"][scene] ?? "09:41"
            let day = Self.date(week: 8, day: ["tasks", "done"].contains(scene) ? 1 : 0,
                                semesterStart: previewCalendarAnchor ?? semesterStart)
            return ScheduleRules.date(day: day, time: clock) ?? day
        }
        #endif
        return clockDate
    }
    var currentWeek: Int { ScheduleRules.week(on: now, semesterStart: semesterStart) }
    private var previewFollowsSelection: Bool {
        #if targetEnvironment(simulator)
        return isPreview && previewCalendarAnchor == nil
        #else
        return false
        #endif
    }

    func agendaTermID(on date: Date) -> String {
        previewFollowsSelection ? activeTermID : systemTermID(at: date)
    }

    var todayTermID: String { agendaTermID(on: now) }
    func inkDay(on day: Date) -> InkDay {
        let current = now
        let lessons: [CourseOccurrence]
        if previewFollowsSelection {
            lessons = occurrences(in: activeTermID)
        } else if ScheduleRules.calendar.isDate(day, inSameDayAs: current) {
            lessons = systemAgendaOccurrences(at: current)
        } else {
            // A selected date has no next-day preview and need not evict today's agenda.
            lessons = occurrences(in: systemTermID(at: day))
        }
        let visibleTerms = termContents.filter { $0.value.role == activeRole }
        let sessions = visibleTerms.flatMap { id, content in
            content.exams.compactMap { ExamSession(exam: $0, termID: id) }
        }
        return InkDay(now: current, day: day, courses: lessons,
                      tasks: Self.agendaTasks(from: visibleTerms), exams: sessions, leadMinutes: reminderMinutes)
    }
    var todayCourses: [DemoCourse] {
        let termID = todayTermID
        return occurrences(in: termID).filter { ScheduleRules.calendar.isDate($0.start, inSameDayAs: now) }
            .compactMap { displayCourse($0, in: termID) }
    }

    func displayCourse(_ item: CourseOccurrence, in termID: String) -> DemoCourse? {
        guard let base = course(withID: item.courseID, in: termID) else { return nil }
        var copy = DemoCourse(id: item.id, title: base.title, room: item.room, teacher: base.teacher,
            weekday: (ScheduleRules.calendar.component(.weekday, from: item.start) + 5) % 7,
            startPeriod: base.startPeriod, endPeriod: base.endPeriod, startTime: time(item.start), endTime: time(item.end),
            color: base.color, weeks: base.weeks)
        copy.teaching = base.teaching
        copy.sourceID = base.id
        copy.remindersEnabled = base.remindersEnabled
        copy.wasRescheduled = item.wasRescheduled
        copy.originalRoom = item.originalRoom
        copy.weekPattern = item.weekPattern
        return copy
    }
    var errorMessage: String?
    private(set) var storageIssue: String?
    var storageReadOnly: Bool { storageIssue != nil }
    @ObservationIgnored private var originalRecoveryData: Data?
    @ObservationIgnored private var batchDepth = 0
    private(set) var academicReceipt: AcademicReceipt?
    private(set) var academicTransactionID: UUID?
    // 换课记录仅写入本机主文件。备份和跨设备同步只包含最终生效的两次调整。
    var teachingSwapUndos: [TeachingSwapUndo] = []
    // 只保留本次启动内最近一次实际写入的学生导入，不进入归档或云端。
    var studentImportUndo: StudentImportUndo?
    var liveEnabled = false { didSet { save() } }
    // Showing both in Today does not grant permission to show both on the lock screen.
    var liveBothRoles = false { didSet { save() } }
    var endReminder = false { didSet { save() } }
    var endLead = 0 { didSet { save() } }

    /// 纪念事件。跨学期保留，不随切换学期消失。
    var milestones: [Milestone] = [] { didSet { save() } }

    /// 外观偏好。人物、主题、装饰密度与互动效果与课程数据分开保存，
    /// 切换身份或学期都不会重置。
    var appearance = AppearancePreferences() { didSet { guard appearance != oldValue else { return }; save() } }

    /// 是否显示人物。关闭装饰后界面必须仍然完整可用。
    var showsCharacter: Bool { appearance.density.showsCharacter }

    /// 按今日页的展示顺序排好的纪念事件，已归档的排在最后。
    var sortedMilestones: [Milestone] { MilestoneCounter.sorted(milestones, now: now) }

    /// 今日页只展示置顶且未归档的事件，最多三条，避免挤占课程信息。
    var pinnedMilestones: [Milestone] {
        sortedMilestones.filter { $0.pinned && !MilestoneCounter.read($0, now: now).isHidden(expiry: $0.expiry) }
            .prefix(3).map { $0 }
    }

    /// 用户是否开启了 iCloud 同步。默认关闭，与产品约定一致。
    var cloudSyncEnabled = false {
        didSet {
            guard cloudSyncEnabled != oldValue, !adjustingCloudToggle else { return }
            if cloudSyncEnabled {
                if !beginCloudSync(explicit: true) { setCloudSyncSilently(false) }
            } else { stopCloudSync() }
            save()
        }
    }
    @ObservationIgnored private var adjustingCloudToggle = false
    /// 同步状态文案，设置在界面展示。
    private(set) var cloudSyncStatus: String?
    /// 云端与本地都改过时挂起，等待用户选择。
    private(set) var pendingCloudConflict: StampedPayload?
    @ObservationIgnored private var cloudSync = CloudSync.shared
    @ObservationIgnored private var cloudPushTask: Task<Void, Never>?
    @ObservationIgnored private var cloudRetryPending = false
    @ObservationIgnored private var restoreCloudSync = false
    @ObservationIgnored private var persistence: LocalPersistence?
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    private struct Saved: Codable {
        var activeTermID: String
        var terms: [String: TermContent]
        var reminders: Bool; var lead: Int; var endReminder: Bool; var endLead: Int
        var liveEnabled: Bool
        var liveBothRoles: Bool?
        var cloudSyncEnabled: Bool?
        /// 纪念事件跨学期保留，因此存在顶层而不是学期容器里。
        var milestones: [Milestone] = []
        /// 外观偏好。旧文件没有这个键，缺省即可。
        var appearance: AppearancePreferences?
        var academicReceipt: AcademicReceipt?
        var academicTransactionID: UUID?
        var teachingSwapUndos: [TeachingSwapUndo]?
        var lastRoleTerms: [String: String]?

        init(activeTermID: String, terms: [String: TermContent], reminders: Bool, lead: Int,
             endReminder: Bool, endLead: Int, liveEnabled: Bool,
             cloudSyncEnabled: Bool?, milestones: [Milestone] = [],
             appearance: AppearancePreferences? = nil) {
            self.activeTermID = activeTermID
            self.terms = terms
            self.reminders = reminders
            self.lead = lead
            self.endReminder = endReminder
            self.endLead = endLead
            self.liveEnabled = liveEnabled
            self.cloudSyncEnabled = cloudSyncEnabled
            self.milestones = milestones
            self.appearance = appearance
        }

        // 纪念事件、外观偏好与备课状态都是后加的字段，旧文件没有它们。
        enum CodingKeys: String, CodingKey {
            case activeTermID, terms, reminders, lead, endReminder, endLead, liveEnabled, liveBothRoles,
                 cloudSyncEnabled, milestones, appearance, academicReceipt, academicTransactionID, lastRoleTerms,
                 teachingSwapUndos
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            activeTermID = try container.decode(String.self, forKey: .activeTermID)
            terms = try container.decode([String: TermContent].self, forKey: .terms)
            reminders = try container.decode(Bool.self, forKey: .reminders)
            lead = try container.decode(Int.self, forKey: .lead)
            endReminder = try container.decode(Bool.self, forKey: .endReminder)
            endLead = try container.decode(Int.self, forKey: .endLead)
            liveEnabled = try container.decode(Bool.self, forKey: .liveEnabled)
            liveBothRoles = try container.decodeIfPresent(Bool.self, forKey: .liveBothRoles)
            cloudSyncEnabled = try container.decodeIfPresent(Bool.self, forKey: .cloudSyncEnabled)
            milestones = try container.decodeIfPresent([Milestone].self, forKey: .milestones) ?? []
            appearance = try container.decodeIfPresent(AppearancePreferences.self, forKey: .appearance)
            academicReceipt = try? container.decode(AcademicReceipt.self, forKey: .academicReceipt)
            teachingSwapUndos = try? container.decode([TeachingSwapUndo].self, forKey: .teachingSwapUndos)
            academicTransactionID = try container.decodeIfPresent(UUID.self, forKey: .academicTransactionID)
            lastRoleTerms = try container.decodeIfPresent([String: String].self, forKey: .lastRoleTerms)
        }
    }

    /// 单学期时代的存储结构。仅用于把旧文件迁移到多学期容器，不参与新写入。
    private struct LegacySaved: Codable {
        var courses: [DemoCourse]; var periods: [DemoPeriod]; var semesterName: String; var semesterStart: Date
        var totalWeeks: Int; var reminders: Bool; var lead: Int; var endReminder: Bool; var endLead: Int
        var liveEnabled: Bool; var exceptions: [CourseException]
        var cloudSyncEnabled: Bool?
    }

    init(testingInMemory: Bool = false, recoveryTestData: Data? = nil) {
        self.testingInMemory = testingInMemory
        // 先建立活动学期，之后的字段读写都落到这个容器里。
        var initialID = "term-" + UUID().uuidString
        let calendar = ScheduleRules.calendar
        let today = calendar.startOfDay(for: clockDate)
        let daysFromMonday = (calendar.component(.weekday, from: today) + 5) % 7
        var initialTerm = TermContent(
            name: "我的学期",
            startDate: calendar.date(byAdding: .day, value: -daysFromMonday, to: today) ?? today,
            totalWeeks: 20,
            periods: Self.defaultPeriods,
            courses: [],
            exceptions: []
        )
        #if targetEnvironment(simulator)
        if isPreview {
            initialID = "preview-term"
            initialTerm.name = "2026 秋季学期"
            initialTerm.startDate = calendar.date(from: DateComponents(year: 2026, month: 9, day: 7))!
            initialTerm.courses = Self.sampleCourses
            let env = ProcessInfo.processInfo.environment
            initialTerm.calendarConfirmed = !testingInMemory && env["CAMPUS_UI_FIRST_RUN"] != "1"
                && env["CAMPUS_PREVIEW_LAYOUT"] != "pending-calendar"
            appearance = .simulatorPreview
        }
        #endif
        termContents[initialID] = initialTerm
        activeTermID = initialID

        #if targetEnvironment(simulator)
        if isPreview && ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_LAYOUT"] == "long" {
            courses[3] = .init(id: "layout-long", title: "大学英语视听说与学术交流", room: "第二教学楼北区 · 1205", teacher: "王老师", weekday: 1,
                startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35", color: .green)
            courses.append(.init(id: "layout-single", title: "学术写作", room: "图书馆 · 201", teacher: "李老师", weekday: 6,
                startPeriod: 9, endPeriod: 9, startTime: "19:00", endTime: "19:45", color: .blue))
        }
        // 今日页与考试页都需要示范考试，才能验证倒计时条的排版。
        if isPreview && (ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] == "exams"
                         || ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_EXAMS"] == "1") {
            // 截图专用示范数据，让考试页展示真实排版而不是空状态。
            let calendar = ScheduleRules.calendar
            let base = calendar.startOfDay(for: clockDate)
            let offsets = [3, 8, 15]
            let samples = [("高等数学", "09:00", "11:00", "A302", "17"),
                           ("大学英语", "14:00", "16:00", "B205", "08"),
                           ("程序设计", "19:00", "21:00", "实验楼502", "")]
            var seeded: [Exam] = []
            for (index, offset) in offsets.enumerated() {
                let sample = samples[index]
                let day = calendar.date(byAdding: .day, value: offset, to: base) ?? base
                seeded.append(Exam(id: "preview-exam-\(index)", courseTitle: sample.0, date: day, startTime: sample.1,
                                   endTime: sample.2, room: sample.3, seatNumber: sample.4))
            }
            exams = seeded
        }
        // 纪念事件页同样需要示范数据：空状态适合首次使用，但不能作为商店截图。
        if isPreview && ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] == "milestones" {
            let calendar = ScheduleRules.calendar
            let base = calendar.startOfDay(for: clockDate)
            func offset(_ days: Int) -> Date {
                calendar.date(byAdding: .day, value: days, to: base) ?? base
            }
            milestones = [
                Milestone(id: "demo-graduation", title: "毕业", date: offset(126),
                          direction: .countdown, category: .graduation,
                          pinned: true, reminderDaysBefore: 7),
                Milestone(id: "demo-exam", title: "期末考试", date: offset(52),
                          direction: .countdown, category: .exam,
                          pinned: true, reminderDaysBefore: 3),
                Milestone(id: "demo-anniversary", title: "相识纪念日", date: offset(-365),
                          direction: .countUp, category: .personal),
                Milestone(id: "demo-birthday", title: "生日", date: offset(18),
                          direction: .countdown, category: .birthday,
                          reminderDaysBefore: 1, repeatsAnnually: true),
            ]
        }
        if isPreview {
            // 截图用：构造单双周课程与一次调课，验证角标与提示。
            if ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_LAYOUT"] == "changes" {
                courses[1].weeks = Set(stride(from: 1, through: 20, by: 2))   // 单周
                courses[5].weeks = Set(stride(from: 2, through: 20, by: 2))   // 双周
                let day = date(week: 8, day: courses[3].weekday)
                exceptions = [CourseException(courseID: courses[3].id, day: day,
                                              cancelled: false, start: nil, end: nil,
                                              room: "实验楼 · 605")]
            }
            switch ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_LAYOUT"] {
            case "sparse":
                courses = courses.filter { $0.id == "english-mon" }
            case "free-week":
                courses = courses.map { course in
                    var updated = course
                    updated.weeks.remove(8)
                    return updated
                }
            case "pending-calendar":
                previewCalendarAnchor = initialTerm.startDate
                courses = []
                var future = initialTerm
                future.name = "下学期"
                future.startDate = date(week: 25)
                future.calendarConfirmed = true
                future.courses = []
                termContents["preview-future-term"] = future
                activeTermID = "preview-future-term"
            case "task-link", "dual-role":
                previewCalendarAnchor = initialTerm.startDate
                if var otherTerm = activeContent {
                    otherTerm.name = "另一个学期"
                    if ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_LAYOUT"] == "dual-role" {
                        otherTerm.role = .teacher
                    }
                    otherTerm.startDate = ScheduleRules.calendar.date(byAdding: .day, value: -7, to: otherTerm.startDate)
                        ?? otherTerm.startDate
                    otherTerm.courseTasks = [CourseTask(courseID: "english-mon", title: "跨学期待办")]
                    termContents["preview-other-term"] = otherTerm
                }
            case "conflict":
                courses.append(.init(id: "layout-conflict", title: "学术写作", room: "图书馆 · 201", teacher: "张老师", weekday: 0,
                    startPeriod: 1, endPeriod: 2, startTime: "08:00", endTime: "09:35", color: .green))
            case "dense":
                courses.append(.init(id: "layout-afternoon", title: "线性代数", room: "教学楼 A · 206", teacher: "李老师", weekday: 0,
                    startPeriod: 5, endPeriod: 6, startTime: "14:00", endTime: "15:35", color: .blue))
                courses.append(.init(id: "layout-evening", title: "学术写作", room: "图书馆 · 201", teacher: "张老师", weekday: 0,
                    startPeriod: 9, endPeriod: 10, startTime: "19:00", endTime: "20:35", color: .blue))
            case "focus-long":
                courses[1] = .init(id: "layout-focus", title: "大学英语视听说与学术交流", room: "第二教学楼北区 · 1205", teacher: "林老师", weekday: 0,
                    startPeriod: 3, endPeriod: 4, startTime: "10:00", endTime: "11:35", color: .purple)
            case "empty": courses = []
            default: break
            }
            if let scene = ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SCENE"] {
                configureInkPreview(scene)
            }
        }
        #endif
        var freshInstall = false
        if !isPreview {
            do {
                let storage = try LocalPersistence()
                persistence = storage
                if let data = try storage.load() {
                    if !loadSaved(data) {
                        originalRecoveryData = data
                        storageIssue = errorMessage ?? "本地数据读取失败，已保护原始数据。"
                        termContents = [:]
                    }
                } else {
                    // 全新安装：保留空学期，等待用户添加课程。
                    courses = []; reminderPreview = false
                    freshInstall = true
                }
                if termContents.isEmpty { courses = [] }
                if activeContent == nil { courses = [] }
            } catch {
                originalRecoveryData = try? persistence?.recoveryData()
                storageIssue = "本地数据无法读取，已保护原始数据：\(error.localizedDescription)"
                errorMessage = storageIssue
                termContents = [:]
            }
        }
        if testingInMemory, let recoveryTestData, !loadSaved(recoveryTestData) {
            originalRecoveryData = recoveryTestData
            storageIssue = errorMessage ?? "原始数据无法读取。"
            termContents = [:]
        }
        selectedWeek = min(totalWeeks, max(1, currentWeek))
        if freshInstall && !storageReadOnly && !UserDefaults.standard.bool(forKey: Self.didFinishIntroductionKey) {
            introduction = .welcome
        }
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["CAMPUS_SMOKE_TEST"] != nil {
            introduction = nil
        } else if isPreview && ProcessInfo.processInfo.environment["CAMPUS_UI_FIRST_RUN"] == "1" {
            introduction = .welcome
            reminderPreview = false
        }
        #endif
        ready = true
        // 存储已就绪，此时再开启同步才能读到本地内容；直接在这里赋值会绕过持久化准备。
        if restoreCloudSync, !isPreview, !storageReadOnly {
            restoreCloudSync = false
            setCloudSyncSilently(true)
            // 已保存的同意状态不随暂时离线而改变。账号变更、远端删除由错误处理单独停用并保存。
            _ = beginCloudSync()
        }
    }

    /// 读取存储内容，优先多学期格式，失败后尝试单学期旧格式迁移。
    private func loadSaved(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        if let saved = try? decoder.decode(Saved.self, from: data) {
            guard !saved.terms.isEmpty else { errorMessage = "本地数据中没有学期。"; return false }
            guard saved.terms.allSatisfy({ _, content in Self.isValid(content) }) else {
                errorMessage = "本地数据校验未通过，未覆盖原有文件。"; return false
            }
            termContents = saved.terms
            lastRoleTerms = saved.lastRoleTerms ?? [:]
            activeTermID = saved.terms[saved.activeTermID] != nil ? saved.activeTermID : (saved.terms.keys.sorted().first ?? "")
            reminderPreview = saved.reminders; reminderMinutes = saved.lead
            endReminder = saved.endReminder; endLead = saved.endLead; liveEnabled = saved.liveEnabled
            liveBothRoles = saved.liveBothRoles ?? false
            milestones = saved.milestones
            appearance = saved.appearance ?? AppearancePreferences()
            academicTransactionID = saved.academicTransactionID
            teachingSwapUndos = (saved.teachingSwapUndos ?? []).filter { $0.matches(saved.terms) }
            if let receipt = saved.academicReceipt, receipt.id == academicTransactionID,
               saved.terms[receipt.termID] == receipt.after, Self.isValid(receipt.before) {
                academicReceipt = receipt
            }
            restoreCloudSync = saved.cloudSyncEnabled == true
            return true
        }
        guard let legacy = try? decoder.decode(LegacySaved.self, from: data) else {
            errorMessage = "本地数据无法读取，未覆盖原有文件。"
            return false
        }
        var content = TermContent(name: legacy.semesterName, startDate: legacy.semesterStart,
                                  totalWeeks: legacy.totalWeeks, periods: legacy.periods,
                                  courses: legacy.courses, exceptions: legacy.exceptions)
        content.calendarConfirmed = true
        guard Self.isValid(content) else {
            errorMessage = "本地数据校验未通过，未覆盖原有文件。"; return false
        }
        let migratedID = "term-migrated"
        termContents = [migratedID: content]
        activeTermID = migratedID
        reminderPreview = legacy.reminders; reminderMinutes = legacy.lead
        endReminder = legacy.endReminder; endLead = legacy.endLead; liveEnabled = legacy.liveEnabled
        restoreCloudSync = legacy.cloudSyncEnabled == true
        return true
    }

    /// 学期内容的完整性检查。
    ///
    /// 节次数允许 1…20：各校作息差异很大（有 8 节、有 14 节），早期版本固定 10 节
    /// 会让非 10 节的学校无法录入。编号必须从 1 连续，网格按下标定位。
    nonisolated static let supportedPeriodRange = 1...20

    nonisolated static func isValid(_ content: TermContent) -> Bool {
        guard (1...53).contains(content.totalWeeks),
              supportedPeriodRange.contains(content.periods.count) else { return false }
        guard content.periods.map(\.id) == Array(1...content.periods.count) else { return false }
        for (index, period) in content.periods.enumerated() {
            guard ScheduleArchive.isClockTime(period.start), ScheduleArchive.isClockTime(period.end),
                  period.start < period.end,
                  index == 0 || content.periods[index - 1].end <= period.start else { return false }
        }
        let indices = Set(content.periods.map(\.id))
        let courseIDs = Set(content.courses.map(\.id))
        guard courseIDs.count == content.courses.count,
              content.courses.allSatisfy({ course in
            (0...6).contains(course.weekday) && indices.contains(course.startPeriod)
                && indices.contains(course.endPeriod) && course.endPeriod >= course.startPeriod
                && !course.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !course.weeks.isEmpty && course.weeks.allSatisfy { (1...content.totalWeeks).contains($0) }
        }) else { return false }
        return content.exceptions.allSatisfy { courseIDs.contains($0.courseID) }
            && Set(content.exams.map(\.id)).count == content.exams.count
            && content.exams.allSatisfy { ExamPlan.validate($0) == .valid }
            && CourseTask.isValid(content.courseTasks, courseIDs: courseIDs)
            && content.courses.allSatisfy { course in
                guard let assignment = course.teaching else { return true }
                return content.role == .teacher && assignment.isValid
            }
            && TeachingRecord.isValid(content.teachingRecords, role: content.role,
                weeksByCourse: Dictionary(uniqueKeysWithValues: content.courses.map { ($0.id, $0.weeks) }))
    }

    static func academicCandidate(_ content: TermContent, name: String, start: Date, weeks: Int,
                                  periods: [DemoPeriod]) -> TermContent? {
        try? validatedAcademicCandidate(content, name: name, start: start, weeks: weeks, periods: periods)
    }

    private enum AcademicEditError: LocalizedError {
        case invalid, movedAcrossBoundary, lostTeachingNotes
        var errorDescription: String? {
            switch self {
            case .lostTeachingNotes: "要移除的周次仍有备课记录。请先在课程详情里核对或清空这些记录。"
            case .invalid: "请检查学期名称、开学周一和作息时间。"
            case .movedAcrossBoundary: "有一次调课跨过了新的学期边界，请先恢复这次调课再缩短学期。"
            }
        }
    }

    private static func validatedAcademicCandidate(_ original: TermContent, name: String, start: Date, weeks: Int,
                                                  periods: [DemoPeriod]) throws -> TermContent {
        var content = original
        let day = ScheduleRules.calendar.startOfDay(for: start)
        guard weeks > 0, ScheduleRules.calendar.component(.weekday, from: day) == 2 else { throw AcademicEditError.invalid }
        let offset = ScheduleRules.calendar.dateComponents([.day],
            from: ScheduleRules.calendar.startOfDay(for: content.startDate), to: day).day ?? 0
        let adjusted = ArchiveMapping.adjustCourses(content.courses, totalWeeks: weeks, periodCount: periods.count,
            periodsOf: { ($0.startPeriod, $0.endPeriod) }, weeksOf: { $0.weeks },
            apply: { course, weeks in var result = course; result.weeks = weeks; return result })
        let times = Dictionary(grouping: periods, by: \.id)
        guard times.values.allSatisfy({ $0.count == 1 }) else { throw AcademicEditError.invalid }
        content.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        content.startDate = day; content.totalWeeks = weeks; content.periods = periods
        content.calendarConfirmed = true
        content.courses = adjusted.kept.map { course in
            course.replacingTimes(start: times[course.startPeriod]?.first?.start ?? course.startTime,
                                  end: times[course.endPeriod]?.first?.end ?? course.endTime)
        }
        let kept = Set(content.courses.map(\.id))
        guard content.teachingRecords.allSatisfy({ record in
            content.courses.contains { $0.id == record.courseID && $0.weeks.contains(record.week) }
        }) else { throw AcademicEditError.lostTeachingNotes }
        let exceptions = content.exceptions.filter { kept.contains($0.courseID) }.map { ArchiveMapping.shifted($0, days: offset) }
        func insideTerm(_ date: Date) -> Bool {
            let week = ScheduleRules.week(on: date, semesterStart: day)
            return week > 0 && week <= weeks
        }
        for change in exceptions where !change.cancelled {
            if let moved = change.start, insideTerm(change.day) != insideTerm(moved) {
                throw AcademicEditError.movedAcrossBoundary
            }
        }
        content.exceptions = exceptions.filter { insideTerm($0.day) }
        content.courseTasks.removeAll { !kept.contains($0.courseID) }
        guard !content.name.isEmpty, Self.isValid(content) else { throw AcademicEditError.invalid }
        return content
    }

    @discardableResult
    func applyAcademicSettings(termID: String, name: String, start: Date, weeks: Int, periods: [DemoPeriod]) -> Bool {
        guard !storageReadOnly, termID == activeTermID, let original = termContents[termID] else {
            errorMessage = storageIssue ?? "当前学期已切换，请重新打开学期设置。"; return false
        }
        let content: TermContent
        do { content = try Self.validatedAcademicCandidate(original, name: name, start: start, weeks: weeks, periods: periods) }
        catch { errorMessage = error.localizedDescription; return false }
        guard original != content else { errorMessage = nil; return true }
        do { try backupBeforeReplacing() }
        catch { errorMessage = "无法保留修改前的副本，未保存：\(error.localizedDescription)"; return false }
        let saved = commitBatch {
            termContents[termID] = content
            selectedWeek = min(weeks, max(1, original.startDate != content.startDate ? currentWeek : selectedWeek))
        }
        if saved { errorMessage = nil }
        return saved
    }
    var occurrences: [CourseOccurrence] { occurrences(in: activeTermID) }

    func occurrences(in termID: String) -> [CourseOccurrence] {
        guard let content = termContents[termID] else { return [] }
        if let cached = occurrenceCache[termID] { return cached }
        let result = Self.occurrences(in: content, termID: termID)
        occurrenceCache[termID] = result
        return result
    }

    /// Build the exact same dated lessons for an unsaved edit as for the calendar and notification engine.
    nonisolated static func occurrences(in content: TermContent, termID: String) -> [CourseOccurrence] {
        var result: [CourseOccurrence] = []
        let calendar = ScheduleRules.calendar
        var adjustments: [String: [Date: CourseException]] = [:]
        for entry in content.exceptions {
            adjustments[entry.courseID, default: [:]][calendar.startOfDay(for: entry.day)] = entry
        }
        for course in content.courses {
            let pattern = WeekPattern.infer(from: course.weeks, totalWeeks: content.totalWeeks)
            for week in course.weeks where (1...content.totalWeeks).contains(week) {
                let day = Self.date(week: week, day: course.weekday, semesterStart: content.startDate)
                let change = adjustments[course.id]?[day]
                // 停课不在课表里占位：学生看到的应当是没有这节课，而不是一条划掉的记录。
                // 需要回顾停课的话，课程详情里仍可查到。
                if change?.cancelled == true { continue }
                guard let start = change?.start ?? ScheduleRules.date(day: day, time: course.startTime),
                      let end = change?.end ?? ScheduleRules.date(day: day, time: course.endTime), end > start else { continue }
                var occurrence = CourseOccurrence(
                    id: course.id + ":" + String(Int(day.timeIntervalSince1970)),
                    courseID: course.id, title: course.title,
                    room: change?.room ?? course.room, teacher: course.teacher,
                    start: start, end: end)
                occurrence.termID = termID
                if content.role == .teacher { occurrence.isTeaching = true; occurrence.teacher = "" }
                occurrence.remindersEnabled = course.remindersEnabled
                occurrence.weekPattern = pattern
                // 与原定时间或地点不同即为调课，界面据此提示。
                if let change {
                    let moved = ScheduleRules.needsMove(from: course.room, to: occurrence.room)
                    let roomChanged = moved ?? (change.room != nil && course.room != occurrence.room)
                    let originalStart = ScheduleRules.date(day: day, time: course.startTime)
                    let originalEnd = ScheduleRules.date(day: day, time: course.endTime)
                    occurrence.wasRescheduled = roomChanged || start != originalStart || end != originalEnd
                    if moved == true { occurrence.originalRoom = course.room }
                }
                result.append(occurrence)
            }
        }
        result = ScheduleRules.mergeContinuous(result)
        let days = Dictionary(grouping: result, by: { ScheduleRules.calendar.startOfDay(for: $0.start) })
        for index in result.indices {
            let item = result[index]
            let day = ScheduleRules.calendar.startOfDay(for: item.start)
            guard let dayItems = days[day], let next = ScheduleRules.nextOnSameDay(after: item, in: dayItems) else { continue }
            result[index].nextTitle = next.title
            result[index].nextRoom = next.room
        }
        return result
    }

    private func localDocument() -> Saved {
        var data = Saved(activeTermID: activeTermID, terms: termContents,
            reminders: reminderPreview, lead: reminderMinutes, endReminder: endReminder,
            endLead: endLead, liveEnabled: liveEnabled, cloudSyncEnabled: cloudSyncEnabled,
            milestones: milestones, appearance: appearance)
        data.academicTransactionID = academicTransactionID
        let swaps = teachingSwapUndos.filter { $0.matches(termContents) }
        data.teachingSwapUndos = swaps.isEmpty ? nil : swaps
        data.liveBothRoles = liveBothRoles
        data.lastRoleTerms = lastRoleTerms.filter { termContents[$0.value]?.role.rawValue == $0.key }
        if let receipt = academicReceipt, receipt.after == termContents[receipt.termID] {
            data.academicReceipt = receipt
        }
        return data
    }

    @discardableResult
    func save() -> Bool {
        guard batchDepth == 0 else { return true }
        guard !storageReadOnly else { errorMessage = storageIssue; return false }
        guard ready else { return true }
        if isPreview { return true }
        guard let persistence else { return false }
        guard !termContents.isEmpty, termContents[activeTermID] != nil,
              termContents.values.allSatisfy({ Self.isValid($0) }) else {
            errorMessage = "课表数据未通过校验，原始存储未改写。"; return false
        }
        do {
            let data = localDocument()
            let encoded = try JSONEncoder().encode(data)
            try persistence.save(encoded)
            academicReceipt = data.academicReceipt
            if teachingSwapUndos != (data.teachingSwapUndos ?? []) {
                teachingSwapUndos = data.teachingSwapUndos ?? []
            }
            synchronize()
            if cloudSyncEnabled { scheduleCloudPush() }
            return true
        } catch { errorMessage = "保存失败：\(error.localizedDescription)"; return false }
    }

    /// 多字段编辑只落盘一次；失败时恢复内存中的原学期与设置。
    @discardableResult
    func commitBatch(_ changes: () -> Void) -> Bool {
        let oldTerms = termContents, oldActive = activeTermID, oldWeek = selectedWeek
        let oldMilestones = milestones, oldAppearance = appearance
        let oldLead = reminderMinutes, oldEndLead = endLead
        let oldReceipt = academicReceipt, oldTransactionID = academicTransactionID
        let oldSwaps = teachingSwapUndos
        let oldRoleTerms = lastRoleTerms
        batchDepth += 1
        changes()
        // Restoring or reclassifying a semester can change its role while
        // retaining the same ID, so activeTermID.didSet may never run.
        var remembered = lastRoleTerms.filter { termContents[$0.value]?.role.rawValue == $0.key }
        if let selected = termContents[activeTermID] { remembered[selected.role.rawValue] = activeTermID }
        if remembered != lastRoleTerms { lastRoleTerms = remembered }
        batchDepth -= 1
        if save() { return true }
        batchDepth += 1
        termContents = oldTerms; activeTermID = oldActive; selectedWeek = oldWeek
        milestones = oldMilestones
        appearance = oldAppearance
        reminderMinutes = oldLead
        endLead = oldEndLead
        academicReceipt = oldReceipt
        teachingSwapUndos = oldSwaps
        academicTransactionID = oldTransactionID
        lastRoleTerms = oldRoleTerms
        batchDepth -= 1
        return false
    }

    func recoveryDataForExport() throws -> Data {
        if let originalRecoveryData { return originalRecoveryData }
        if let data = try persistence?.recoveryData() { return data }
        throw CocoaError(.fileReadNoSuchFile)
    }

    func backupBeforeReplacing() throws {
        guard !isPreview else { return }
        // 正常数据保留为可再次导入的标准备份；损坏数据保留原始载荷。
        let archive: Data? = storageReadOnly ? nil : (try? makeArchive().encoded())
        try persistence?.backupCurrent(archive: archive)
    }

    func previousBackupForExport() throws -> Data {
        guard let persistence else { throw CocoaError(.fileReadNoSuchFile) }
        return try persistence.latestArchiveBackup()
    }

    func recentBackups() throws -> [LocalPersistence.Backup] {
        try persistence?.recentBackups() ?? []
    }

    // MARK: - iCloud 同步

    private(set) var needsCloudRestoreUploadConfirmation = false

    private var restoreUploadStatus: String {
        "本机课表已提交给 iCloud。若随后收到不同的副本，会保留两份等你核对。"
    }

    func refreshCloudSync() {
        guard cloudSyncEnabled else { return }
        _ = beginCloudSync()
    }

    func confirmCloudRestoreUpload() {
        guard needsCloudRestoreUploadConfirmation, cloudSyncEnabled, !storageReadOnly, !isPreview,
              pendingCloudConflict == nil, cloudSync.requiresRestoreComparison else { return }
        cloudPushTask?.cancel()
        // 确认只对当前这次检查有效。若副本刚刚到达，仍按两端内容进行核对。
        do { try reconcileCloud(localData: makeArchive().encoded(), confirmingRestoreUpload: true) }
        catch { handleCloudError(error) }
    }

    func resumeCloudSyncIfNeeded() {
        guard cloudRetryPending, cloudSyncEnabled, pendingCloudConflict == nil,
              !storageReadOnly, !isPreview else { return }
        // 按当前本机数据与最新云端重新判定，不能重放失败时的旧快照。
        _ = beginCloudSync()
    }

    func removeCloudCopy() {
        guard cloudSyncEnabled, !storageReadOnly else { return }
        cloudPushTask?.cancel()
        do {
            try cloudSync.removeCloudCopy()
            cloudSyncEnabled = false
            cloudSyncStatus = "已向 iCloud 请求删除副本，本机课表已保留。"
        } catch {
            if CloudSyncPlan.recovery(after: error) == .requireConsent {
                handleCloudError(error)
            } else {
                // 删除只由用户主动确认，不把删除失败排入普通上传重试。
                cloudSyncStatus = "未能确认删除 iCloud 副本，请稍后重试。"
            }
        }
    }

    /// 初次启用时忽略空白占位学期，用户专门恢复的空学期仍需要核对。
    private var hasCloudContent: Bool {
        cloudSync.requiresRestoreComparison || cloudSync.lastSyncedPayloadForComparison != nil
            || !milestones.isEmpty || termContents.count > 1
            || termContents.values.contains {
                $0.role == .teacher || $0.calendarConfirmed || $0.name != "我的学期" || !$0.courses.isEmpty || !$0.exams.isEmpty || !$0.exceptions.isEmpty
                    || $0.periods != Self.defaultPeriods || $0.totalWeeks != 20
            }
    }

    private func setCloudSyncSilently(_ enabled: Bool) {
        adjustingCloudToggle = true
        cloudSyncEnabled = enabled
        adjustingCloudToggle = false
    }

    private func beginCloudSync(explicit: Bool = false) -> Bool {
        guard !storageReadOnly else { cloudSyncStatus = storageIssue; return false }
        guard !isPreview else { return false }
        cloudPushTask?.cancel()
        do {
            if explicit { try cloudSync.authorizeConnection() }
            cloudSync.startObserving { [weak self] event in self?.handleCloudEvent(event) }
            // 云端只存归档格式：它有版本号与校验，恢复路径也复用它。
            // 比较必须用同一种格式，否则「本地未改动」永远判不出来。
            try reconcileCloud(localData: hasCloudContent ? makeArchive().encoded() : nil)
        } catch {
            handleCloudError(error, enabling: explicit)
            // 同步期间读到了新版本，连接仍有效，保留两份等待用户核对。
            return error is CloudSync.ChangedCopy
        }
        return true
    }

    private func reconcileCloud(localData: Data?, confirmingRestoreUpload: Bool = false) throws {
        guard pendingCloudConflict == nil else { return }
        try cloudSync.requestSync()
        guard !cloudSync.remoteIsCorrupt else { throw CloudSyncError.decodeFailed }
        let remote = cloudSync.remote()
        let decision = cloudSync.decision(local: localData, remote: remote)
        needsCloudRestoreUploadConfirmation = decision == .confirmRestoreUpload
        switch decision {
        case .idle:
            if let localData { cloudSync.markSynced(localData) }
            cloudSyncStatus = localData == nil ? "正在检查 iCloud 中是否有课表。" : "已是最新。"
        case .pushLocal:
            if let localData { try cloudSync.push(localData, replacing: remote) }
            cloudSyncStatus = cloudSync.requiresRestoreComparison ? restoreUploadStatus
                : "已交给 iCloud 同步，其他设备更新可能稍有延迟。"
        case .confirmRestoreUpload:
            if confirmingRestoreUpload, let localData {
                try cloudSync.push(localData, replacing: nil)
                needsCloudRestoreUploadConfirmation = false
                cloudSyncStatus = restoreUploadStatus
            } else {
                cloudSyncStatus = "暂未找到 iCloud 副本，可能还在下载。恢复的课表已保留在本机，可稍后重新检查或确认上传。"
            }
        case .restoreUploadPending:
            cloudSyncStatus = restoreUploadStatus
        case .applyRemote:
            guard let remote else { throw CloudSyncError.decodeFailed }
            try applyRemote(remote)
        case .conflict:
            if let remote { holdCloudConflict(remote) }
        }
        cloudRetryPending = false
    }

    private func stopCloudSync() {
        cloudPushTask?.cancel()
        cloudRetryPending = false
        needsCloudRestoreUploadConfirmation = false
        cloudSync.stopObserving()
        cloudSync.resetSyncState()
        pendingCloudConflict = nil
        cloudSyncStatus = "已关闭同步。"
    }

    private func handleCloudEvent(_ event: CloudSync.Event) {
        switch event {
        case .remote(let payload): handleRemoteChange(payload)
        case .accountChanged: handleCloudError(CloudSyncError.accountChanged)
        case .cloudCopyRemoved: handleCloudError(CloudSyncError.cloudCopyRemoved)
        case .quotaExceeded:
            cloudPushTask?.cancel()
            cloudSyncStatus = "iCloud 同步空间不足，课表已保留在本机。"
        }
    }

    private func handleCloudError(_ error: any Error, enabling: Bool = false) {
        cloudPushTask?.cancel()
        if let change = error as? CloudSync.ChangedCopy {
            holdCloudConflict(change.latest)
            cloudSyncStatus = change.localizedDescription
            return
        }
        switch CloudSyncPlan.recovery(after: error, enabling: enabling) {
        case .requireConsent:
            stopCloudSync()
            // 首次开启失败时由开关的 didSet 统一回退和保存。
            if !enabling {
                setCloudSyncSilently(false)
                save()
            }
        case .retryOnForeground:
            guard pendingCloudConflict == nil else {
                cloudRetryPending = false
                cloudSyncStatus = "iCloud 暂时不可用。同步冲突尚未解决，请稍后重新选择。"
                return
            }
            cloudRetryPending = true
            cloudSyncStatus = "iCloud 暂时不可用。课表已保留在本机，下次回到 App 时重试。"
            return
        case .waitForChange:
            cloudRetryPending = false
        }
        cloudSyncStatus = error.localizedDescription
    }

    /// 远端变化：本地没改过就直接采用，改过则挂起等用户决定。
    private func handleRemoteChange(_ payload: StampedPayload) {
        guard cloudSyncEnabled, !storageReadOnly,
              payload.deviceID != cloudSync.deviceID || cloudSync.requiresRestoreComparison else { return }
        needsCloudRestoreUploadConfirmation = false
        guard !payload.payload.isEmpty else { cloudSyncStatus = "iCloud 同步空间不足，课表已保留在本机。"; return }
        if pendingCloudConflict != nil {
            holdCloudConflict(payload)
            return
        }
        guard let localData = try? makeArchive().encoded() else {
            cloudSyncStatus = "本机课表尚未通过校验，未应用云端内容。"; return
        }
        switch cloudSync.decision(local: hasCloudContent ? localData : nil, remote: payload) {
        case .applyRemote:
            do { try applyRemote(payload) }
            catch { handleCloudError(error) }
        case .conflict: holdCloudConflict(payload)
        case .idle:
            cloudSync.markSynced(payload.payload)
            cloudRetryPending = false
            cloudSyncStatus = "已是最新。"
        case .restoreUploadPending:
            cloudSyncStatus = restoreUploadStatus
        default: break
        }
    }

    private func holdCloudConflict(_ payload: StampedPayload) {
        cloudPushTask?.cancel()
        cloudRetryPending = false
        needsCloudRestoreUploadConfirmation = false
        pendingCloudConflict = payload
        cloudSyncStatus = "本机与 iCloud 课表不同。已保留两份，请核对后再继续同步。"
    }

    private func applyRemote(_ payload: StampedPayload) throws {
        try cloudSync.verifyCurrent(payload)
        let archive = try ScheduleArchive.decoded(from: payload.payload)
        try restore(from: archive)
        cloudPushTask?.cancel()
        cloudSync.markSynced(payload.payload)
        cloudRetryPending = false
        pendingCloudConflict = nil
        cloudSyncStatus = "已使用 iCloud 版本。"
    }

    /// 用户选择采用 iCloud 版本。
    func resolveConflictUsingCloud() {
        guard cloudSyncEnabled, !storageReadOnly, let payload = pendingCloudConflict else { return }
        do { try applyRemote(payload) }
        catch { handleCloudError(error) }
    }

    /// 用户选择保留本机版本，覆盖云端。
    func resolveConflictKeepingLocal() {
        guard cloudSyncEnabled, !storageReadOnly, let payload = pendingCloudConflict else { return }
        do {
            try cloudSync.push(try makeArchive().encoded(), replacing: payload)
            cloudRetryPending = false
            pendingCloudConflict = nil
            cloudSyncStatus = "已保留本机课表并覆盖 iCloud。"
        } catch {
            handleCloudError(error)
        }
    }

    /// 合并连续保存。即使本次保存的是空课表，也要先取消上一份待上传的快照。
    private func scheduleCloudPush() {
        cloudPushTask?.cancel()
        guard !cloudRetryPending, pendingCloudConflict == nil, hasCloudContent else { return }
        cloudPushTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(2))
                try Task.checkCancellation()
                guard cloudSyncEnabled, !storageReadOnly, pendingCloudConflict == nil, hasCloudContent else { return }
                try reconcileCloud(localData: makeArchive().encoded())
            } catch is CancellationError {} catch { handleCloudError(error) }
        }
    }
    /// 新设备的空白占位学期不应盖过已导入的真实学期。它仍可在课表里选择和编辑。
    private func systemTerms(for role: ScheduleRole) -> [TermSummary] {
        let sameRole = terms(for: role)
        guard sameRole.count > 1 else { return sameRole }
        let teachingDays = Set(sameRole.filter { !courses(in: $0.id).isEmpty }.map {
            ScheduleRules.calendar.startOfDay(for: $0.startDate)
        })
        guard !teachingDays.isEmpty else { return sameRole }
        return sameRole.filter { term in
            guard let content = termContents[term.id], content.courses.isEmpty else { return true }
            // A second identity may be created with the same calendar as
            // an existing term. Its empty placeholder must not win by UUID.
            if teachingDays.contains(ScheduleRules.calendar.startOfDay(for: term.startDate)) { return false }
            guard content.exams.isEmpty, content.courseTasks.isEmpty, content.teachingRecords.isEmpty,
                  content.exceptions.isEmpty else { return true }
            if !content.calendarConfirmed { return false }
            // Archives predating calendar confirmation used this default.
            return !(content.name == "我的学期" && content.totalWeeks == 20 && content.periods == Self.defaultPeriods)
        }
    }

    func systemTermID(at date: Date, role: ScheduleRole) -> String? {
        TermSelection.preferred(in: systemTerms(for: role), on: date)?.id
    }

    func systemTermID(at date: Date) -> String {
        systemTermID(at: date, role: activeRole) ?? activeTermID
    }

    /// Only resolve overlaps within each role. A teaching semester never
    /// shadows the same person's student timetable or suppresses its reminders.
    func systemAgendaOccurrences(at date: Date, role: ScheduleRole) -> [CourseOccurrence] {
        guard !termContents.isEmpty else { return [] }
        let day = ScheduleRules.calendar.startOfDay(for: date)
        if let cached = agendaCache[role], cached.day == day { return cached.courses }
        let items = TermSelection.agendaOccurrences(in: systemTerms(for: role), from: day) { occurrences(in: $0) }
        agendaCache[role] = (day, items)
        return items
    }

    func systemAgendaOccurrences(at date: Date) -> [CourseOccurrence] {
        systemAgendaOccurrences(at: date, role: activeRole)
    }

    func liveAgendaOccurrences(at date: Date) -> [CourseOccurrence] {
        let current = systemAgendaOccurrences(at: date)
        guard liveBothRoles && hasBothRoles else { return current }
        let other = systemAgendaOccurrences(at: date, role: activeRole == .teacher ? .student : .teacher)
        return CourseLivePlan.combining(current: current, other: other, now: date)
    }

    func systemReminderOccurrences(at date: Date) -> [CourseOccurrence] {
        ScheduleRole.allCases.flatMap { systemAgendaOccurrences(at: date, role: $0) }
            .filter { $0.end > date }.sorted(by: ScheduleRules.chronological)
    }

    func widgetPayloads(at date: Date) -> [ScheduleRole: SystemSnapshot.Payload] {
        var payloads: [ScheduleRole: SystemSnapshot.Payload] = [:]
        for role in ScheduleRole.allCases {
            guard let id = systemTermID(at: date, role: role) else { continue }
            let content = termContents.filter { $0.value.role == role }
            let exams = content.flatMap { termID, term in
                term.exams.compactMap { ExamSession(exam: $0, termID: termID) }.filter { $0.end > date }
            }
            var tasks = Self.agendaTasks(from: content)
            if role == .teacher {
                tasks = tasks.map { task in
                    AgendaTask(id: task.id, courseID: task.courseID, courseTitle: task.courseTitle,
                               title: "授课待办", due: task.due, termID: task.termID)
                }
            }
            payloads[role] = SystemSnapshot.Payload(courses: systemAgendaOccurrences(at: date, role: role),
                reminderLeadMinutes: reminderMinutes, termID: id, milestones: milestones, exams: exams,
                appearance: appearance, tasks: tasks, hasSavedCourses: content.values.contains { !$0.courses.isEmpty })
        }
        return payloads
    }

    @discardableResult
    func synchronize() -> Task<Void, Never>? {
        guard !isPreview, !storageReadOnly else { return nil }
        syncTask?.cancel()
        let now = Date()
        AcademicRefreshService.shared.updateLocalTerms(terms(for: .student))
        let snapshotTerm = systemTermID(at: now)
        let items = liveAgendaOccurrences(at: now)
        let snapshotRole = activeRole
        let payloads = widgetPayloads(at: now)
        let walking = WalkingReminderPlan(terms: termContents, enabled: reminderPreview)
        // 课间刷新时可能还没到出发时间，需要上一节的位置才能继续计算路线。
        let reminderItems = systemReminderOccurrences(at: walking.settings.isActive
            ? ScheduleRules.calendar.startOfDay(for: now) : now)
        let snapshotLead = reminderMinutes
        let snapshotMilestones = milestones
        let examsByTerm = termContents.mapValues(\.exams)
        let taskSnapshots = termContents.mapValues { term in
            term.courseTasks.map { value in
                var task = value
                if term.role == .teacher { task.title = "授课待办" }
                return task
            }
        }
        let snapshotAppearance = appearance
        let courseRemindersEnabled = reminderPreview
        let endRemindersEnabled = endReminder
        let endReminderLead = endLead
        let activitiesEnabled = liveEnabled
        syncTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(250))
                try Task.checkCancellation()
            } catch { return }
            do {
                try SystemSnapshot.write(activeRole: snapshotRole, payloads: payloads)
                WidgetCenter.shared.reloadAllTimelines()
            } catch { errorMessage = error.localizedDescription }
            async let activities: Void = CourseLiveActivities.shared.reconcile(items: items, enabled: activitiesEnabled,
                lead: snapshotLead, termID: snapshotTerm, appearance: snapshotAppearance)
            do {
                try await CourseNotifications.shared.synchronize(courses: reminderItems, enabled: courseRemindersEnabled,
                    lead: snapshotLead, endEnabled: endRemindersEnabled, endLead: endReminderLead,
                    milestones: snapshotMilestones, examsByTerm: examsByTerm, tasksByTerm: taskSnapshots,
                    walking: walking)
            } catch is CancellationError {} catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            await activities
        }
        return syncTask
    }

    func courses(in week: Int) -> [DemoCourse] {
        occurrences.filter { ScheduleRules.week(on: $0.start, semesterStart: semesterStart) == week }
            .compactMap { displayCourse($0, in: activeTermID) }
    }

    func date(week: Int, day: Int = 0) -> Date {
        Self.date(week: week, day: day, semesterStart: semesterStart)
    }

    nonisolated private static func date(week: Int, day: Int, semesterStart: Date) -> Date {
        let calendar = ScheduleRules.calendar
        let start = calendar.startOfDay(for: semesterStart)
        return calendar.date(byAdding: .day, value: (week - 1) * 7 + day, to: start) ?? start
    }

    func refreshCourseTimes() {
        // 节次编号可能不连续，按编号查找而不是用下标。
        let byIndex = Dictionary(uniqueKeysWithValues: periods.map { ($0.id, $0) })
        courses = courses.map { course in
            guard let start = byIndex[course.startPeriod], let end = byIndex[course.endPeriod] else { return course }
            return course.replacingTimes(start: start.start, end: end.end)
        }
    }

    /// 缩短学期周数后，把课程里超出范围的周次裁掉。
    ///
    /// 不裁剪的话课表显示正常（渲染时按 totalWeeks 过滤），但导出与 iCloud 同步
    /// 会因为 weeksOutsideTerm 校验失败，用户会看到一个莫名其妙的错误。
    func clampCourseWeeksToTerm() {
        let limit = totalWeeks
        mutateActive { term in
            let result = ArchiveMapping.clampWeeks(
                term.courses, totalWeeks: limit,
                weeksOf: { $0.weeks },
                apply: { course, weeks in
                    var fixed = course
                    fixed.weeks = weeks
                    return fixed
                }
            )
            // 裁到没有周次的课程说明整门课都在被删掉的周里，一并移除。
            term.courses = result.kept
        }
    }

    /// 缩短作息表后，清理引用了已删除节次的课程。
    ///
    /// 这些课程在网格上无法定位，留着会导致绘制越界。删除前记录数量以便提示用户。
    @discardableResult
    func dropCoursesBeyondPeriod(_ lastValidPeriod: Int) -> Int {
        guard let content = termContents[activeTermID] else { return 0 }
        let removed = content.courses.filter { $0.startPeriod > lastValidPeriod || $0.endPeriod > lastValidPeriod }
        guard !removed.isEmpty else { return 0 }
        mutateActive { term in
            term.courses.removeAll { $0.startPeriod > lastValidPeriod || $0.endPeriod > lastValidPeriod }
            // 相关调课记录同时清理，避免悬挂引用。
            let kept = Set(term.courses.map(\.id))
            term.exceptions.removeAll { !kept.contains($0.courseID) }
        }
        errorMessage = "已移除 \(removed.count) 门课程，它们使用了被删除的节次。"
        return removed.count
    }

    // MARK: - 导出与恢复

    /// 把全部学期导出为可存档的格式。
    func makeArchive(exportedAt: Date = Date()) throws -> ScheduleArchive {
        guard !isPreview else { throw ArchiveError.emptySemesterList }
        return try assembledArchive(exportedAt: exportedAt)
    }

    #if targetEnvironment(simulator)
    /// Encode with the production schema and load a separate store, never a live container.
    func restartedForTesting() throws -> PreviewStore {
        guard testingInMemory else { throw CocoaError(.fileReadNoPermission) }
        return try PreviewStore(testingInMemory: true, recoveryTestData: JSONEncoder().encode(localDocument()))
    }

    func archiveForTesting() throws -> ScheduleArchive {
        guard isPreview else { throw ArchiveError.emptySemesterList }
        return try assembledArchive(exportedAt: now)
    }
    #endif

    private func assembledArchive(exportedAt: Date) throws -> ScheduleArchive {
        let semesters = allTerms.compactMap { summary -> ArchivedSemester? in
            guard let content = termContents[summary.id] else { return nil }
            return ArchivedSemester(
                id: summary.id,
                name: content.name,
                startDate: content.startDate,
                totalWeeks: content.totalWeeks,
                periods: content.periods.map { ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) },
                courses: content.courses.map { course in
                    ArchivedCourse(id: course.id, sourceID: course.sourceID, title: course.title, room: course.room,
                                   teacher: course.teacher, weekday: course.weekday, startPeriod: course.startPeriod,
                                   endPeriod: course.endPeriod, color: course.color.rawValue,
                                   weeks: course.weeks.sorted(), remindersEnabled: course.remindersEnabled, teaching: course.teaching)
                },
                exceptions: content.exceptions.map { change in
                    ArchivedException(id: change.id.uuidString, courseID: change.courseID, day: change.day,
                                      cancelled: change.cancelled, start: change.start, end: change.end, room: change.room)
                },
                exams: content.exams, courseTasks: content.courseTasks,
                role: content.role, teachingRecords: content.teachingRecords
            )
        }
        var archive = ScheduleArchive(exportedAt: exportedAt, appVersion: Self.appVersion,
                                      semesters: semesters, milestones: milestones)
        archive.schema = archive.requiredSchema
        return try archive.validated()
    }

    static var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// 导入前的预检：只解析和校验，不写入任何状态，便于先向用户确认。
    nonisolated static func inspectArchive(_ data: Data) throws -> ScheduleArchive {
        try ScheduleArchive.decoded(from: data)
    }

    private func commitRestoration(exportedAt: Date?, _ changes: () -> Void) -> Bool {
        if isPreview { return commitBatch(changes) }
        return cloudSync.commitLocalRestore(exportedAt: exportedAt) { commitBatch(changes) }
    }

    /// 用备份替换全部学期。调用方必须已经让用户确认；成功后立即保存并同步系统状态。
    func restore(from archive: ScheduleArchive, now: Date = Date()) throws {
        let validated = try archive.validated()
        guard !validated.semesters.isEmpty else { throw ArchiveError.emptySemesterList }

        let restored = try Dictionary(uniqueKeysWithValues: validated.semesters.map { term in
            (term.id, try decodedRestoration(term))
        })
        if persistence == nil && !isPreview { persistence = try LocalPersistence() }
        // 包括读取失败的原始载荷；副本失败则整个恢复停止。
        try backupBeforeReplacing()
        let oldIssue = storageIssue
        let previousRole = activeRole
        let startedEmpty = termContents.count == 1 && activeContent.map {
            !$0.calendarConfirmed && $0.courses.isEmpty && $0.exams.isEmpty
                && $0.courseTasks.isEmpty && $0.teachingRecords.isEmpty && $0.exceptions.isEmpty
        } == true
        storageIssue = nil
        guard commitRestoration(exportedAt: validated.exportedAt, {
            termContents = restored
            // Use the same selection as Today and widgets. A later, empty
            // first-launch placeholder must not cover an imported semester.
            let role = restored.values.contains(where: { $0.role == previousRole }) ? previousRole
                : (validated.semesters.first?.role ?? .student)
            let preferred = systemTermID(at: now, role: role) ?? validated.semesters[0].id
            if startedEmpty, restored[preferred]?.courses.isEmpty == true {
                // A blank installation's default student role is not a preference.
                // Open the recovered timetable that actually contains lessons.
                let populated = allTerms.filter { restored[$0.id]?.courses.isEmpty == false }
                activeTermID = TermSelection.preferred(in: populated, on: now)?.id ?? preferred
            } else {
                activeTermID = preferred
            }
            if let receipt = academicReceipt, restored[receipt.termID] != receipt.after {
                academicReceipt = nil
                academicTransactionID = nil
            }
            milestones = validated.milestones
            selectedWeek = min(totalWeeks, max(1, ScheduleRules.week(on: now, semesterStart: semesterStart)))
        }) else {
            storageIssue = oldIssue
            throw CocoaError(.fileWriteUnknown)
        }
        originalRecoveryData = nil; errorMessage = nil
        if !isPreview { AcademicRefreshService.shared.localDataReplaced(in: self) }
        if previousRole != activeRole { roleNavigationRevision += 1 }
    }

    func restoreSemester(_ semester: ArchivedSemester, exportedAt: Date? = nil) throws {
        guard !storageReadOnly else { throw CocoaError(.fileWriteNoPermission) }
        if termContents[semester.id] == nil && termContents.count >= ScheduleArchive.maximumSemesters {
            throw ArchiveError.tooManySemesters(termContents.count + 1)
        }
        let content = try decodedRestoration(semester)
        let previousRole = activeRole
        try backupBeforeReplacing()
        guard commitRestoration(exportedAt: exportedAt, {
            termContents[semester.id] = content
            if let receipt = academicReceipt, receipt.termID == semester.id, content != receipt.after {
                academicReceipt = nil
                academicTransactionID = nil
            }
            if activeTermID == semester.id { selectedWeek = min(content.totalWeeks, max(1, selectedWeek)) }
        }) else { throw CocoaError(.fileWriteUnknown) }
        if !isPreview { AcademicRefreshService.shared.localDataReplaced(in: self) }
        if previousRole != activeRole { roleNavigationRevision += 1 }
    }

    private func decodedRestoration(_ semester: ArchivedSemester) throws -> TermContent {
        var result = try Self.decodeTerm(semester)
        guard result.role == .student else { return result }
        if let old = termContents[semester.id], old.role == .student,
           old.startDate == result.startDate, old.totalWeeks == result.totalWeeks, old.periods == result.periods,
           old.exceptions.sorted(by: { $0.id.uuidString < $1.id.uuidString }) == result.exceptions.sorted(by: { $0.id.uuidString < $1.id.uuidString }),
           old.courses.count == result.courses.count {
            let prior = Dictionary(uniqueKeysWithValues: old.courses.map { ($0.id, Self.parsedCourse($0)) })
            if result.courses.allSatisfy({ prior[$0.id] == Self.parsedCourse($0) }) {
                result.schoolRevision = old.schoolRevision
                return result
            }
        }
        result.schoolRevision = UUID()
        return result
    }

    private static func decodeTerm(_ term: ArchivedSemester) throws -> TermContent {
        guard ArchiveMapping.periodsAreContiguous(term.periods, range: supportedPeriodRange) else {
            throw ArchiveError.emptyPeriods(term.name)
        }
        let periods = term.periods.sorted { $0.index < $1.index }
            .map { DemoPeriod(id: $0.index, start: $0.start, end: $0.end) }
        let times = Dictionary(uniqueKeysWithValues: periods.map { ($0.id, $0) })
        let courses = try term.courses.map { archived -> DemoCourse in
            guard let start = times[archived.startPeriod], let end = times[archived.endPeriod] else {
                throw ArchiveError.courseOutsidePeriodRange(archived.title, term.name)
            }
            var course = DemoCourse(id: archived.id, title: archived.title, room: archived.room,
                teacher: archived.teacher, weekday: archived.weekday, startPeriod: archived.startPeriod,
                endPeriod: archived.endPeriod, startTime: start.start, endTime: end.end,
                color: CourseColor(rawValue: archived.color) ?? .blue, weeks: Set(archived.weeks))
            course.teaching = archived.teaching
            course.sourceID = archived.sourceID
            course.remindersEnabled = archived.remindersEnabled
            return course
        }
        let exceptions = CourseAdjustment.effectiveExceptions(term.exceptions).map { change in
            CourseException(id: UUID(uuidString: change.id) ?? UUID(), courseID: change.courseID,
                day: change.day, cancelled: change.cancelled, start: change.start, end: change.end, room: change.room)
        }
        var content = TermContent(name: term.name, startDate: ScheduleRules.calendar.startOfDay(for: term.startDate), totalWeeks: term.totalWeeks,
            periods: periods, courses: courses, exceptions: exceptions, exams: term.exams, courseTasks: term.courseTasks)
        content.calendarConfirmed = true
        content.role = term.role
        content.teachingRecords = term.teachingRecords
        guard isValid(content) else { throw CocoaError(.fileReadCorruptFile) }
        return content
    }

    // MARK: - 学期管理

    /// 切换当前学期。
    func selectTerm(_ id: String, now: Date = Date()) {
        guard !storageReadOnly, termContents[id] != nil, id != activeTermID else { return }
        commitBatch {
            activeTermID = id
            selectedWeek = min(totalWeeks, max(1, ScheduleRules.week(on: now, semesterStart: semesterStart)))
        }
    }

    func resolveCourseLink(_ target: CourseDeepLink.Target) -> (course: DemoCourse, termID: String)? {
        guard !storageReadOnly else { return nil }
        if let term = target.termID {
            guard let course = course(withID: target.courseID, in: term) else { return nil }
            return (course, term)
        }
        // Older Live Activities have only the original occurrence ID. Do not
        // open whichever semester happens to be selected if IDs collide.
        if target.occurrenceID != nil {
            let candidates = termContents.keys.filter { id in
                course(withID: target.courseID, in: id) != nil &&
                CourseDeepLink.occurrence(for: target, in: occurrences(in: id), now: now) != nil
            }
            guard candidates.count == 1, let id = candidates.first,
                  let course = course(withID: target.courseID, in: id) else { return nil }
            return (course, id)
        }
        if !target.opensTasks, let course = course(withID: target.courseID, in: activeTermID) {
            return (course, activeTermID)
        }
        let matches = termContents.keys.compactMap { termID in
            course(withID: target.courseID, in: termID).map { (course: $0, termID: termID) }
        }
        return matches.count == 1 ? matches.first : nil
    }

    func course(withID id: String, in termID: String) -> DemoCourse? {
        termContents[termID]?.courses.first { $0.id == id }
    }

    /// 仅沿用指定同身份学期的作息。未指定来源时保留原有的当前学期行为。
    @discardableResult
    func addTerm(name: String? = nil, start: Date? = nil, totalWeeks weeks: Int = 20,
                 reusePeriods: Bool = true, select: Bool = false, periodSourceID: String? = nil) -> String {
        guard !storageReadOnly else { errorMessage = storageIssue; return activeTermID }
        guard termContents.count < ScheduleArchive.maximumSemesters else {
            errorMessage = "最多可保存 \(ScheduleArchive.maximumSemesters) 个学期。"
            return activeTermID
        }
        let id = "term-" + UUID().uuidString
        let suggested = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? TermSelection.uniqueName("新学期", existing: terms)
        let calendar = ScheduleRules.calendar
        let startDate = calendar.startOfDay(for: start ?? TermSelection.suggestedStart(after: terms))
        guard !suggested.isEmpty, calendar.component(.weekday, from: startDate) == 2 else {
            errorMessage = "请填写学期名称，并选择第一周的周一。"
            return activeTermID
        }
        let newPeriods: [DemoPeriod]
        if reusePeriods, let periodSourceID {
            guard let source = termContents[periodSourceID], source.role == activeRole, !source.periods.isEmpty else {
                errorMessage = "原学期已变化，请重新选择作息来源。"
                return activeTermID
            }
            newPeriods = source.periods
        } else {
            newPeriods = reusePeriods && !periods.isEmpty ? periods : Self.defaultPeriods
        }
        var content = TermContent(
            name: suggested,
            startDate: startDate,
            totalWeeks: weeks,
            periods: newPeriods,
            courses: [],
            exceptions: []
        )
        content.calendarConfirmed = true
        content.role = activeRole
        return commitBatch({
            termContents[id] = content
            if select {
                activeTermID = id
                selectedWeek = min(weeks, max(1, ScheduleRules.week(on: now, semesterStart: startDate)))
            }
        }) ? id : activeTermID
    }

    /// 删除学期。至少保留一个，避免界面进入没有任何学期的状态。
    @discardableResult
    func deleteTerm(_ id: String, now: Date = Date()) -> Bool {
        guard !storageReadOnly, termContents.count > 1, termContents[id] != nil else { return false }
        guard pendingCloudConflict == nil else { errorMessage = "请先核对 iCloud 的课表差异，学期已保留。"; return false }
        do { try backupBeforeReplacing() } catch { errorMessage = "无法备份原学期，未删除。"; return false }
        let role = activeRole
        let alternate: ScheduleRole = role == .student ? .teacher : .student
        let saved = commitBatch {
            termContents.removeValue(forKey: id)
            lastRoleTerms = lastRoleTerms.filter { $0.value != id }
            if activeTermID == id {
                activeTermID = TermSelection.afterRemoving(id, from: terms(for: role), on: now)?.id
                    ?? lastRoleTerms[alternate.rawValue].flatMap { termContents[$0]?.role == alternate ? $0 : nil }
                    ?? systemTermID(at: now, role: alternate)
                    ?? termContents.keys.sorted().first ?? ""
                selectedWeek = min(totalWeeks, max(1, ScheduleRules.week(on: now, semesterStart: semesterStart)))
            }
        }
        guard saved else { return false }
        if !isPreview { AcademicRefreshService.shared.localDataReplaced(in: self) }
        if activeRole != role { roleNavigationRevision += 1 }
        return true
    }

    /// 重命名学期。
    func renameTerm(_ id: String, to name: String) {
        guard !storageReadOnly, var content = termContents[id] else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        content.name = trimmed
        commitBatch { termContents[id] = content }
    }

    @discardableResult
    func deleteCourse(_ id: String, termID: String? = nil) -> Bool {
        let target = termID ?? activeTermID
        guard !storageReadOnly, var content = termContents[target], content.courses.contains(where: { $0.id == id }) else { return false }
        do { try backupBeforeReplacing() } catch { errorMessage = "无法保留课程副本，未删除。"; return false }
        content.courses.removeAll { $0.id == id }
        content.teachingRecords.removeAll { $0.courseID == id }
        content.exceptions.removeAll { $0.courseID == id }
        content.courseTasks.removeAll { $0.courseID == id }
        return commitBatch { termContents[target] = content }
    }

    // MARK: - 导入

    /// 用当前学期的现状为一次解析结果生成导入方案。
    ///
    /// 导入页与网页登录页都要做同一件事：把现有课程转成可比较的形状、带上当前
    /// 节次与周数上限。集中在这里，避免两处入口对同一规则各写一份。
    func makeImportPlan(_ outcome: ParseOutcome) -> ImportPlanner.Plan {
        let existing = courses.map(Self.parsedCourse)
        var plan = ImportPlanner.plan(outcome, existing: existing,
                                      totalWeeks: totalWeeks, periodCount: periods.count)
        plan.targetTermID = activeTermID
        return plan
    }

    nonisolated static func parsedCourse(_ course: DemoCourse) -> ParsedCourse {
        ParsedCourse(title: course.title, teacher: course.teacher, room: course.room, weekday: course.weekday,
                     startPeriod: course.startPeriod, endPeriod: course.endPeriod, weeks: course.weeks)
    }

    /// The transaction marker and the updated term always share a single local save.
    func commitAcademicEdit(_ edit: AcademicEdit) throws {
        guard !storageReadOnly, pendingCloudConflict == nil, edit.previousTransactionID == academicTransactionID,
              termContents[edit.termID] == edit.before,
              Self.isValid(edit.after) else { throw AcademicEditFailure("本机数据发生了变化，请重新核对。") }
        try backupBeforeReplacing()
        guard commitBatch({
            academicReceipt = edit.receipt
            academicTransactionID = edit.receipt.id
            termContents[edit.termID] = edit.after
        }) else { throw AcademicEditFailure(errorMessage ?? "未能保存课表变更。") }
        errorMessage = nil
    }

    func forgetAcademicUndo() -> Bool {
        guard academicReceipt != nil || academicTransactionID != nil else { return true }
        guard !storageReadOnly else { return false }
        return commitBatch {
            academicReceipt = nil
            academicTransactionID = nil
        }
    }

    func canUndoAcademicChanges(termID: String) -> Bool {
        guard let undo = academicReceipt, !storageReadOnly, pendingCloudConflict == nil else { return false }
        return undo.termID == termID && undo.id == academicTransactionID && termContents[termID] == undo.after
    }

    func undoAcademicChanges(termID: String, transactionID: UUID) throws {
        guard canUndoAcademicChanges(termID: termID), let undo = academicReceipt,
              Self.isValid(undo.before) else { throw AcademicEditFailure("本机记录已变化，无法安全撤销。") }
        try backupBeforeReplacing()
        guard commitBatch({
            academicReceipt = nil
            academicTransactionID = transactionID
            termContents[termID] = undo.before
        }) else { throw AcademicEditFailure(errorMessage ?? "未能保存撤销结果。") }
        errorMessage = nil
    }

    func waitForScheduleRefresh() async {
        await syncTask?.value
    }

    @discardableResult
    func applyImport(_ plan: ImportPlanner.Plan) -> Int {
        guard plan.targetTermID == activeTermID else {
            errorMessage = "当前学期已改变，请重新预览导入内容。"; return 0
        }
        let current = makeImportPlan(ParseOutcome(courses: plan.courses))
        // 同一份方案重复提交仍算成功。只要需要写入，就必须与预览时的课程和冲突完全一致。
        guard plan.basis?.totalWeeks == totalWeeks, plan.basis?.periodCount == periods.count,
              current.courses == plan.courses,
              (current.basis == plan.basis && current.conflicts == plan.conflicts)
                || current.unchangedCount == current.courses.count else {
            errorMessage = "预览期间课表或作息发生了变化。请关闭预览并重新解析。"
            return 0
        }
        return applyReviewedImport(current, inputCount: plan.courses.count)
    }

    /// 返回已接受的安排数，含完全相同且无需写入的安排。
    @discardableResult
    func applyImport(_ imported: [ParsedCourse]) -> Int {
        applyReviewedImport(makeImportPlan(ParseOutcome(courses: imported)), inputCount: imported.count)
    }

    private func applyReviewedImport(_ reviewed: ImportPlanner.Plan, inputCount: Int) -> Int {
        guard !storageReadOnly, let before = activeContent, before.role == .student, inputCount > 0 else { return 0 }
        guard pendingCloudConflict == nil else {
            errorMessage = "请先核对本机和 iCloud 中的课表，再导入课程。"; return 0
        }
        guard let after = Self.proposedStudentImport(reviewed, in: before) else {
            errorMessage = "课表或作息已变化，或课程未通过校验。请重新核对，原课表已保留。"; return 0
        }
        let termID = activeTermID
        if after.courses != before.courses {
            do { try backupBeforeReplacing() }
            catch { errorMessage = "无法备份导入前的数据，未导入。"; return 0 }
            guard commitBatch({ termContents[termID] = after }) else { return 0 }
            studentImportUndo = StudentImportUndo(termID: termID, before: before, after: after,
                                                   academicTransactionID: academicTransactionID)
        }
        let accepted = reviewed.courses.count
        let skipped = inputCount - accepted
        errorMessage = skipped > 0
            ? "已接受 \(accepted) 条安排，另有 \(skipped) 条未写入，请检查导入预览和学期作息。"
            : nil
        return accepted
    }

    /// 预览核对与保存走相同的变更规则，调停课仍通过本机课程 ID 关联。
    nonisolated static func proposedStudentImport(_ reviewed: ImportPlanner.Plan, in before: TermContent) -> TermContent? {
        guard before.role == .student, Self.isValid(before), let basis = reviewed.basis,
              before.totalWeeks == basis.totalWeeks, before.periods.count == basis.periodCount,
              before.courses.map(Self.parsedCourse) == basis.existing else { return nil }
        var after = before
        for parsed in reviewed.courses {
            guard parsed.startPeriod >= 1, parsed.endPeriod >= parsed.startPeriod,
                  parsed.endPeriod <= before.periods.count else { return nil }
            if let index = ImportPlanner.replacementIndex(for: parsed, in: basis.existing, totalWeeks: before.totalWeeks) {
                let original = before.courses[index]
                guard original.room != parsed.room || original.teacher != parsed.teacher else { continue }
                // 匹配的安排只更新教师和教室。保留本地 ID、时间、提醒、颜色和标注，
                // 关联的待办及调停课仍然指向原课程。
                after.courses[index] = original.importingDetails(from: parsed)
                continue
            }
            // 已校验作息从 1 连续编号，且本轮规划已排除超出作息范围的行。
            after.courses.append(DemoCourse(id: "import-\(UUID().uuidString)", title: parsed.title,
                room: parsed.room, teacher: parsed.teacher, weekday: parsed.weekday,
                startPeriod: parsed.startPeriod, endPeriod: parsed.endPeriod,
                startTime: before.periods[parsed.startPeriod - 1].start,
                endTime: before.periods[parsed.endPeriod - 1].end,
                color: Self.color(for: parsed.title),
                weeks: parsed.weeks.isEmpty ? Set(1...before.totalWeeks) : parsed.weeks))
        }
        return Self.isValid(after) ? after : nil
    }

    /// 按课程名稳定地分配颜色，使同一门课在多次导入后保持一致。
    nonisolated static func color(for title: String) -> CourseColor {
        let palette = CourseColor.allCases
        var hash = 5381
        for byte in title.utf8 { hash = (hash &* 33) &+ Int(byte) }
        return palette[Int(hash.magnitude % UInt(palette.count))]
    }
}
