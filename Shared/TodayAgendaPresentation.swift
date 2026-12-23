import Foundation

/// 今日页按课次分组，保留 InkDay 选出的考试、待办和课程顺序。相接的两节课不重叠。
struct TodayAgendaPresentation {
    let focusCourses: [CourseOccurrence]
    let groupTitle: String?
    let ongoing: [InkDay.Row]
    let remaining: [InkDay.Row]

    init(day: InkDay, now: Date, role: ScheduleRole, preferred: CourseOccurrenceKey? = nil) {
        var courses: [CourseOccurrence] = []
        if case .course(let first) = day.focus {
            var end = first.end
            for lesson in day.courses where lesson.end > now {
                guard lesson.start < end else { break }
                courses.append(lesson)
                end = max(end, lesson.end)
            }
        }
        focusCourses = Self.ordered(courses, role: role, preferred: preferred)
        if courses.count > 1, let first = courses.first {
            let count = courses.count == 2 ? "两项" : "\(courses.count) 项"
            if first.start == courses.last?.start {
                let status = first.start <= now ? "同时进行" : "同时开始"
                groupTitle = "\(ScheduleRules.time(first.start)) · \(count)\(status)"
            } else {
                groupTitle = courses.count == 2 ? "两门课时间重叠" : "\(courses.count) 门课时间重叠"
            }
        } else {
            groupTitle = nil
        }

        // 临近考试可能先占用主卡。已经开始的课不能因此出现在「接下来」里。
        let shown = Set(courses.map(\.occurrenceKey))
        var active: [InkDay.Row] = []
        var rest: [InkDay.Row] = []
        for row in day.remaining {
            if case .course(let lesson) = row, shown.contains(lesson.occurrenceKey) { continue }
            if day.isToday && row.time <= now { active.append(row) }
            else { rest.append(row) }
        }
        ongoing = active
        remaining = rest
    }

    /// 课已上完时，次日首课也可能有两个身份同时开课。
    static func upcoming(_ first: CourseOccurrence, in day: [CourseOccurrence], role: ScheduleRole) -> [CourseOccurrence] {
        let others = day.filter {
            $0.start == first.start && $0.end > $0.start && $0.occurrenceKey != first.occurrenceKey
        }
        return ordered([first] + others, role: role)
    }

    /// 只调整同刻课程的显示顺序，不改变原课表、提醒或实时活动。
    private static func ordered(_ courses: [CourseOccurrence], role: ScheduleRole,
                                preferred: CourseOccurrenceKey? = nil) -> [CourseOccurrence] {
        courses.sorted { lhs, rhs in
            guard lhs.start == rhs.start else { return lhs.start < rhs.start }
            if let preferred, (lhs.occurrenceKey == preferred) != (rhs.occurrenceKey == preferred) {
                return lhs.occurrenceKey == preferred
            }
            if (lhs.isTeaching == true) != (rhs.isTeaching == true) {
                return (lhs.isTeaching == true) == (role == .teacher)
            }
            return ScheduleRules.chronological(lhs, rhs)
        }
    }
}

/// 点按「+」时固定学校日期和学期。假期可浏览的相邻学期不能直接用作新增目标。
struct CourseDayTarget: Identifiable {
    let term: TermSummary
    let role: ScheduleRole
    let day: Date
    let weekday: Int
    let week: Int
    var id: String { term.id }

    init?(day: Date, term: TermSummary, role: ScheduleRole) {
        let calendar = ScheduleRules.calendar
        let date = calendar.startOfDay(for: day)
        guard term.contains(date) else { return nil }
        self.term = term
        self.role = role
        self.day = date
        weekday = (calendar.component(.weekday, from: date) + 5) % 7
        week = ScheduleRules.week(on: date, semesterStart: term.startDate)
    }

    func matches(term current: TermSummary?, role currentRole: ScheduleRole?) -> Bool {
        currentRole == role && current?.id == term.id && current?.startDate == term.startDate
            && current?.totalWeeks == term.totalWeeks
    }
}

extension TermSummary {
    var courseDateRange: String {
        let start = ScheduleRules.lessonDay(startDate, includeYear: true, includeWeekday: false)
        let end = ScheduleRules.lessonDay(endDate, includeYear: true, includeWeekday: false)
        return "\(start) – \(end)"
    }

    func courseDay(week: Int, weekday: Int) -> Date? {
        guard week > 0, week <= totalWeeks, (0..<7).contains(weekday) else { return nil }
        let calendar = ScheduleRules.calendar
        return calendar.date(byAdding: .day, value: (week - 1) * 7 + weekday,
                             to: calendar.startOfDay(for: startDate))
    }
}

enum CourseRepetition: String, CaseIterable {
    case once = "只加这一次"
    case everyWeek = "每周重复"
    case odd = "单周"
    case even = "双周"
    case custom = "指定周次"

    func weeks(total: Int, singleWeek: Int, customWeeks: Set<Int>) -> Set<Int> {
        guard total > 0 else { return [] }
        let all = 1...total
        switch self {
        case .once: return all.contains(singleWeek) ? [singleWeek] : []
        case .everyWeek: return Set(all)
        case .odd: return Set(all.filter { $0 % 2 == 1 })
        case .even: return Set(all.filter { $0 % 2 == 0 })
        case .custom: return customWeeks.intersection(all)
        }
    }
}
