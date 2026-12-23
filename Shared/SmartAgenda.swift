import Foundation

/// 「智能课间」组件要展示的一条安排。
///
/// 只描述**该显示什么**，不含任何 SwiftUI 类型：同一份选择结果要同时供桌面、
/// 锁屏与单元测试使用，渲染层只负责排版。
public struct SmartAgendaItem: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case exam, course, task, milestone
    }

    /// 组件的点击目标。由渲染层翻译成深链。
    public enum Target: Equatable, Sendable {
        case exam(id: String, termID: String)
        case course(courseID: String, termID: String?, occurrenceID: String)
        /// 待办打开所属课程，那段流程里能看到该课程的清单。
        case task(courseID: String, termID: String?)
        case milestone(id: String)
    }

    /// 每种安排当前所处的时段。考试、课程等类别之间的优先级另行决定。
    public enum Urgency: Sendable {
        case happening   // 正在发生
        case imminent    // 一小时内 / 即将开始
        case upcoming    // 稍后
        case distant     // 只是提醒
    }

    public var id: String
    public var kind: Kind
    /// 顶部小字，例如「09:00 开考」「还有 20 分钟」「今天」「2 天后」。
    public var status: String
    public var title: String
    /// 次要信息：考场座位、教室、课程名。
    public var detail: String
    public var examSeat: String?
    /// 确认临时换教室后，可把新地点提到主位。普通前后两节楼栋不同不会设置此值。
    public var changedRoom: String?
    public var milestoneCategory: Milestone.Category?
    /// 右侧主数值：时刻或天数。
    public var value: String
    /// 数值单位。纪念事件的天数与单位一起显示，其他类型为空。
    public var unit: String
    public var urgency: Urgency
    public var target: Target
    /// 这条状态会在什么时候改变。用于提前排好时间线切换点。
    public var changesAt: Date?

    public init(id: String, kind: Kind, status: String, title: String, detail: String,
                value: String, unit: String = "", urgency: Urgency, target: Target,
                changesAt: Date? = nil, examSeat: String? = nil,
                changedRoom: String? = nil, milestoneCategory: Milestone.Category? = nil) {
        self.id = id
        self.kind = kind
        self.status = status
        self.title = title
        self.detail = detail
        self.examSeat = examSeat
        self.changedRoom = changedRoom
        self.milestoneCategory = milestoneCategory
        self.value = value
        self.unit = unit
        self.urgency = urgency
        self.target = target
        self.changesAt = changesAt
    }

    /// 一行无障碍朗读文本，避免把四段文字拆成四个元素。
    public var accessibilityText: String {
        [statusWithQuantity, title, detailWithSeat]
            .filter { !$0.isEmpty }
            .joined(separator: "，")
    }

    var quantity: String { unit.isEmpty ? value : "\(value) \(unit)" }
    var statusWithQuantity: String { unit.isEmpty ? status : "\(status) \(quantity)" }
    var detailWithSeat: String {
        [detail, examSeat ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 用户在长按编辑里对「智能课间」的选择。
///
/// 锁屏默认只允许课程与考试，待办和纪念事件必须显式开启：锁屏空间只够一行，
/// 不该被一条不紧急的作业占住。
public struct SmartAgendaOptions: Codable, Equatable, Sendable {
    public var allowTasks: Bool
    public var allowMilestones: Bool
    /// 用户选中的纪念事件。为空时只看置顶事件，不擅自挑一个。
    public var milestoneID: String?

    public init(allowTasks: Bool = false, allowMilestones: Bool = false, milestoneID: String? = nil) {
        self.allowTasks = allowTasks
        self.allowMilestones = allowMilestones
        self.milestoneID = milestoneID
    }

    /// 桌面默认全部开启，锁屏默认只开课程与考试。
    public static func defaults(forLockScreen: Bool) -> SmartAgendaOptions {
        SmartAgendaOptions(allowTasks: !forLockScreen, allowMilestones: !forLockScreen)
    }
}

/// 待办在组件侧的投影。
///
/// 组件拿不到课程对象，只拿到快照。课程名在写入快照时就解析好，避免组件进程里
/// 再做一次查找。
public struct AgendaTask: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var courseID: String
    public var courseTitle: String
    public var title: String
    public var due: Date
    public var termID: String?

    public init(id: String, courseID: String, courseTitle: String, title: String, due: Date, termID: String? = nil) {
        self.id = id
        self.courseID = courseID
        self.courseTitle = courseTitle
        self.title = title
        self.due = due
        self.termID = termID
    }

    /// 时间线恰好在截止时刻刷新，届时待办应转为逾期。
    static func isOverdue(due: Date, at now: Date) -> Bool { due <= now }
    func isOverdue(at now: Date) -> Bool { Self.isOverdue(due: due, at: now) }
}

/// 一次选择的结果。
public struct SmartAgendaSelection: Equatable, Sendable {
    public var primary: SmartAgendaItem?
    /// 中号组件底部的补充。主信息存在时，两条属于不同类别。
    public var secondary: SmartAgendaItem?
    /// 已逾期但未完成的待办数量。中号组件在底部提示，不占主位。
    public var overdueCount: Int

    public init(primary: SmartAgendaItem?, secondary: SmartAgendaItem?, overdueCount: Int) {
        self.primary = primary
        self.secondary = secondary
        self.overdueCount = overdueCount
    }

    public var isEmpty: Bool { primary == nil }
}

/// 智能课间的选条规则。
///
/// 按事项紧急程度排序，档位内一律取**时间最近**的一条；同一时刻再按类别
/// 固定顺序决定，保证输入相同时结果稳定 —— 组件在多个切换点重复求值时不能
/// 出现来回跳变。
public enum SmartAgenda {
    /// 考试开考前一小时进入「即将开考」。
    public static let examLead: TimeInterval = 60 * 60
    /// 待办两小时内算「紧急」。
    public static let taskLead: TimeInterval = 2 * 60 * 60
    /// 纪念事件剩余三天内进入主位。
    public static let milestoneLeadDays = 3

    /// 这两个入口接收 `CourseOccurrence` / `ExamSession`，它们只在模块内可见，
    /// 因此函数本身也保持 internal。App 与组件各自把 `Shared` 编进同一个模块，
    /// 测试用 `@testable import`，都不需要 public。
    static func select(courses: [CourseOccurrence], exams: [ExamSession],
                       tasks: [AgendaTask], milestones: [Milestone],
                       now: Date, leadMinutes: Int,
                       options: SmartAgendaOptions,
                       calendar: Calendar = ScheduleRules.calendar, courseTermID: String? = nil) -> SmartAgendaSelection {
        let candidates = buildCandidates(courses: courses, exams: exams, tasks: tasks,
                                         milestones: milestones, now: now,
                                         leadMinutes: leadMinutes, options: options,
                                         calendar: calendar, courseTermID: courseTermID)
        let overdue = options.allowTasks ? tasks.count(where: { $0.isOverdue(at: now) }) : 0

        guard let primary = best(in: candidates.filter { !$0.secondaryOnly }) else {
            return SmartAgendaSelection(primary: nil, secondary: best(in: candidates)?.item, overdueCount: overdue)
        }
        // 第二条必须换一个类别：同一类两行只会挤占信息量。
        let secondary = best(in: candidates.filter {
            $0.item.kind != primary.item.kind
        })?.item
        return SmartAgendaSelection(primary: primary.item, secondary: secondary, overdueCount: overdue)
    }

    /// 组件需要重新求值的时间点。
    ///
    /// 覆盖：所有课程与考试的起止、开考前一小时的提醒阈值、待办的截止与
    /// 两小时阈值、纪念事件的日期切换、以及下一个零点。只保留未来且落在观察
    /// 窗口内的点，避免塞给系统几百个无意义的条目。
    static func switchDates(courses: [CourseOccurrence], exams: [ExamSession],
                            tasks: [AgendaTask], milestones: [Milestone],
                            now: Date, leadMinutes: Int,
                            options: SmartAgendaOptions,
                            horizonHours: Int = 48,
                            limit: Int = 20,
                            calendar: Calendar = ScheduleRules.calendar) -> [Date] {
        guard limit > 0 else { return [] }
        let horizon = now.addingTimeInterval(Double(horizonHours) * 3600)
        var dates: Set<Date> = [now]

        for course in courses where course.end > now && course.start < course.end {
            let lead = CourseLivePlan.earliestStart(for: course, lead: leadMinutes)
            for date in [course.start, course.end, lead] where date > now && date < horizon {
                dates.insert(date)
            }
        }
        for exam in exams {
            for date in [exam.start, exam.end, exam.start.addingTimeInterval(-examLead)]
            where date > now && date < horizon {
                dates.insert(date)
            }
        }
        if options.allowTasks {
            for task in tasks {
                for date in [task.due, task.due.addingTimeInterval(-taskLead)]
                where date > now && date < horizon {
                    dates.insert(date)
                }
            }
        }
        // 天数与「今天/明天」都按日历日变化，零点必须重新求值，与开关无关。
        var day = calendar.startOfDay(for: now)
        while let midnight = calendar.date(byAdding: .day, value: 1, to: day), midnight > day, midnight < horizon {
            dates.insert(midnight)
            day = midnight
        }
        return Array(dates.sorted().prefix(limit))
    }

    // MARK: - 候选

    struct Candidate {
        var item: SmartAgendaItem
        /// 档位越小越优先。档位相同时按 `moment` 由近到远。
        var tier: Int
        var moment: Date
        var secondaryOnly = false
    }

    static func buildCandidates(courses: [CourseOccurrence], exams: [ExamSession],
                                tasks: [AgendaTask], milestones: [Milestone],
                                now: Date, leadMinutes: Int, options: SmartAgendaOptions,
                                calendar: Calendar, courseTermID: String?) -> [Candidate] {
        var result: [Candidate] = []

        // 非紧急安排先看今天，再看明天，同一天仍优先显示课程。
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
        func fallbackTier(at date: Date, course: Bool = false) -> Int {
            if date < tomorrow { return course ? 5 : 6 }
            if date < endOfTomorrow { return course ? 7 : 8 }
            return 9
        }

        // 1. 考试进行中或一小时内开考。
        for exam in exams {
            guard exam.end > now else { continue }
            let inProgress = exam.start <= now
            let imminent = inProgress || exam.start.timeIntervalSince(now) <= examLead
            guard imminent || exam.start < endOfTomorrow else { continue }
            result.append(Candidate(
                item: examItem(exam, now: now, inProgress: inProgress, imminent: imminent, calendar: calendar),
                tier: imminent ? 1 : fallbackTier(at: exam.start), moment: exam.start))
        }

        // 2. 课前阈值同时决定优先级与展示状态。
        if let course = ScheduleRules.next(in: courses, now: now) {
            let active = course.start <= now
            let following = active ? courses.lazy.filter {
                $0.start >= course.end && $0.start < $0.end && calendar.isDate($0.start, inSameDayAs: course.start)
            }.min(by: ScheduleRules.chronological) : nil
            let item = courseItem(course, now: now, inProgress: active, next: following,
                                  calendar: calendar, termID: courseTermID, leadMinutes: leadMinutes)
            let tier = item.urgency == .upcoming ? fallbackTier(at: course.start, course: true) : 2
            result.append(Candidate(item: item, tier: tier, moment: course.start))
        }

        // 3. 两小时内有待办截止。已逾期的由底部提示承担，不抢主位。
        if options.allowTasks {
            for task in tasks where !task.isOverdue(at: now) {
                let imminent = task.due.timeIntervalSince(now) <= taskLead
                guard imminent || task.due < endOfTomorrow else { continue }
                result.append(Candidate(item: taskItem(task, now: now, imminent: imminent, calendar: calendar),
                                        tier: imminent ? 3 : fallbackTier(at: task.due), moment: task.due))
            }
        }

        // 4. 关注的事件临近或到日时占主位。普通累计日作为中号补充。
        if options.allowMilestones {
            for milestone in watchedMilestones(milestones, options: options) {
                let reading = MilestoneCounter.read(milestone, now: now, calendar: calendar)
                guard !reading.isHidden(expiry: milestone.expiry) else { continue }
                let secondaryOnly: Bool
                switch reading.state {
                case .today:
                    secondaryOnly = false
                case .upcoming(let days):
                    guard days <= milestoneLeadDays else { continue }
                    secondaryOnly = false
                case .past(let days):
                    guard milestone.direction == .countUp else { continue }
                    let nearAnniversary = reading.anniversary.map { $0.daysUntil <= milestoneLeadDays } ?? false
                    secondaryOnly = !nearAnniversary && !MilestoneFormat.isRelationshipMarker(milestone, elapsed: days)
                }
                let eventDate = reading.anniversary?.date ?? reading.effectiveDate
                let moment = max(calendar.startOfDay(for: now), calendar.startOfDay(for: eventDate))
                result.append(Candidate(
                    item: milestoneItem(milestone, reading: reading, now: now, calendar: calendar),
                     tier: secondaryOnly ? 10 : 4, moment: moment, secondaryOnly: secondaryOnly))
            }
        }

        return result
    }

    static func best(in candidates: [Candidate]) -> Candidate? {
        candidates.min {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.moment != $1.moment { return $0.moment < $1.moment }
            // 同一档位同一时刻时按类别、再按标识固定顺序，保证多次求值结果一致。
            if $0.item.kind.rawValue != $1.item.kind.rawValue {
                return $0.item.kind.rawValue < $1.item.kind.rawValue
            }
            return $0.item.id < $1.item.id
        }
    }

    /// 用户选中的事件优先；没选时只看置顶的，不擅自挑一条没被关注的日子。
    static func watchedMilestones(_ milestones: [Milestone], options: SmartAgendaOptions) -> [Milestone] {
        if let id = options.milestoneID, let match = milestones.first(where: { $0.id == id }) {
            return [match]
        }
        guard options.milestoneID == nil else { return [] }
        return milestones.filter(\.pinned)
    }

    // MARK: - 文案

    static func examItem(_ exam: ExamSession, now: Date, inProgress: Bool, imminent: Bool, calendar: Calendar) -> SmartAgendaItem {
        let start = ScheduleRules.time(exam.start)
        let upcoming = imminent && calendar.isDate(exam.start, inSameDayAs: now) ? "\(start) 开考"
            : "\(dayLabel(exam.start, now: now, calendar: calendar)) \(start) 开考"
        return SmartAgendaItem(
            id: "exam:\(exam.termID.utf8.count):\(exam.termID).\(exam.id)",
            kind: .exam,
            status: inProgress ? "考试中 · \(ScheduleRules.time(exam.end)) 结束"
                               : upcoming,
            title: exam.title,
            detail: exam.room,
            value: ScheduleRules.time(inProgress ? exam.end : exam.start),
            urgency: inProgress ? .happening : imminent ? .imminent : .upcoming,
            target: .exam(id: exam.id, termID: exam.termID),
            changesAt: inProgress ? exam.end : nextChange(at: exam.start, lead: exam.start.addingTimeInterval(-examLead),
                                                           now: now, calendar: calendar),
            examSeat: exam.seat.isEmpty ? nil : "\(exam.seat) 号座")
    }

    static func courseItem(_ course: CourseOccurrence, now: Date, inProgress: Bool,
                            next: CourseOccurrence? = nil, calendar: Calendar, termID: String?,
                            leadMinutes: Int = 0) -> SmartAgendaItem {
        let lead = CourseLivePlan.earliestStart(for: course, lead: leadMinutes)
        let room = CourseLivePlan.knownRoom(course.room).map(NowStatus.shorten) ?? "地点待确认"
        let changedRoom = CourseLivePlan.changedFrom(course) == nil ? nil : room
        var detail = changedRoom == nil ? room : "改到 \(room)"
        if inProgress, let next, let handoff = CourseLivePlan.handoff(room: course.room, nextRoom: next.room, nextTitle: nil) {
            detail += " · \(handoff)"
        }
        return SmartAgendaItem(
            id: "course:" + course.occurrenceKey.resolvingTerm(termID).identifier,
            kind: .course,
            status: inProgress ? "正在上课 · \(ScheduleRules.time(course.end)) 下课"
                               : "\(dayLabel(course.start, now: now, calendar: calendar)) \(ScheduleRules.time(course.start))",
            title: course.title,
            detail: detail,
            value: ScheduleRules.time(inProgress ? course.end : course.start),
            urgency: inProgress ? .happening : now >= lead ? .imminent : .upcoming,
            target: .course(courseID: course.courseID, termID: course.termID ?? termID, occurrenceID: course.id),
            changesAt: inProgress ? course.end : nextChange(at: course.start, lead: lead, now: now, calendar: calendar),
            changedRoom: changedRoom)
    }

    static func taskItem(_ task: AgendaTask, now: Date, imminent: Bool, calendar: Calendar) -> SmartAgendaItem {
        let time = ScheduleRules.time(task.due)
        let status = calendar.isDate(task.due, inSameDayAs: now) && imminent ? "\(time) 截止"
            : "\(dayLabel(task.due, now: now, calendar: calendar)) \(time) 截止"
        return SmartAgendaItem(
            id: task.termID.map { "task:\($0.utf8.count):\($0).\(task.id)" } ?? "task:" + task.id,
            kind: .task,
            status: status,
            title: task.title,
            detail: task.courseTitle,
            value: ScheduleRules.time(task.due),
            urgency: imminent ? .imminent : .upcoming,
            target: .task(courseID: task.courseID, termID: task.termID),
            changesAt: nextChange(at: task.due, lead: task.due.addingTimeInterval(-taskLead), now: now, calendar: calendar))
    }

    static func milestoneItem(_ milestone: Milestone, reading: MilestoneReading,
                              now: Date, calendar: Calendar) -> SmartAgendaItem {
        let title = milestone.title.isEmpty ? "纪念事件" : milestone.title
        let value: String
        let unit: String
        switch reading.state {
        case .today:
            value = "今天"; unit = ""
        case .upcoming(let days), .past(let days):
            value = String(days); unit = "天"
        }
        let status = reading.state == .today ? "就是今天" : (MilestoneFormat.counterCaption(milestone, reading: reading) ?? "")
        let detail = reading.anniversary.map(MilestoneFormat.anniversaryText)
            ?? MilestoneFormat.dateText(reading.effectiveDate, relativeTo: now, calendar: calendar)
        return SmartAgendaItem(
            id: "milestone:" + milestone.id,
            kind: .milestone,
            status: status,
            title: title,
            detail: detail,
            value: value,
            unit: unit,
            urgency: reading.state == .today || reading.anniversary?.daysUntil == 0 ? .happening : .distant,
            target: .milestone(id: milestone.id),
            changesAt: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
            milestoneCategory: milestone.category)
    }

    /// 「明天」到「今天」以及进入提醒时段，都会早于事项本身改变显示。
    private static func nextChange(at date: Date, lead: Date, now: Date, calendar: Calendar) -> Date {
        let boundary = lead > now ? lead : date
        let day = calendar.startOfDay(for: date)
        guard day > now else { return boundary }
        if let previous = calendar.date(byAdding: .day, value: -1, to: day), previous > now {
            return min(previous, boundary)
        }
        return min(day, boundary)
    }

    static func dayLabel(_ date: Date, now: Date, calendar: Calendar) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return "今天" }
        if day == calendar.date(byAdding: .day, value: 1, to: today) { return "明天" }
        return "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }
}
