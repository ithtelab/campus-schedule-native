import Foundation

/// A date selection is a preview. It must never advance a timer, mark attendance,
/// or displace an earlier meeting that is still in progress.
struct InkDay {
    enum Row: Identifiable, Equatable {
        case course(CourseOccurrence)
        case task(AgendaTask)
        case exam(ExamSession)

        var id: String {
            switch self {
            case .course(let c): "c:\(c.termID ?? ""):\(c.id)"
            case .task(let t): "t:\(t.termID ?? ""):\(t.id)"
            case .exam(let e): "e:\(e.termID):\(e.id)"
            }
        }
        var time: Date {
            switch self {
            case .course(let c): c.start
            case .task(let t): t.due
            case .exam(let e): e.start
            }
        }
        static func earlier(_ lhs: Self, _ rhs: Self) -> Bool {
            if case .course(let first) = lhs, case .course(let second) = rhs {
                return ScheduleRules.chronological(first, second)
            }
            return lhs.time == rhs.time ? lhs.id < rhs.id : lhs.time < rhs.time
        }
    }

    let date: Date
    let isToday: Bool
    let week: [Date]
    let courses: [CourseOccurrence]
    let focus: Row?
    let remaining: [Row]
    let finished: [CourseOccurrence]
    let upcoming: CourseOccurrence?
    let laterExam: ExamSession?
    let otherTasks: [AgendaTask]
    let taskCount: Int
    let overdueCount: Int

    init(now: Date, day: Date, courses items: [CourseOccurrence], tasks: [AgendaTask],
         exams: [ExamSession], leadMinutes: Int) {
        let calendar = ScheduleRules.calendar
        let selected = calendar.startOfDay(for: day)
        let today = calendar.isDate(now, inSameDayAs: selected)
        date = selected
        isToday = today
        let offset = (calendar.component(.weekday, from: selected) + 5) % 7
        week = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - offset, to: selected) }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: selected) ?? selected.addingTimeInterval(86_400)
        func sameDay(_ date: Date) -> Bool { date >= selected && date < tomorrow }
        let dayCourses = items.filter { sameDay($0.start) && $0.end > $0.start }.sorted(by: ScheduleRules.chronological)
        let available = dayCourses.filter { !today || $0.end > now }
        courses = dayCourses
        finished = today ? dayCourses.filter { $0.end <= now } : []
        upcoming = today && available.isEmpty
            ? items.lazy.filter { $0.start >= tomorrow && $0.end > $0.start }.min(by: ScheduleRules.chronological)
            : nil

        // Today summarizes overdue work once. A past date still shows its own outstanding tasks.
        overdueCount = today ? tasks.count(where: { $0.isOverdue(at: now) }) : 0
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: now) ?? now
        let orderedTasks = tasks.filter {
            today ? (!$0.isOverdue(at: now) && $0.due <= weekEnd) : sameDay($0.due)
        }.sorted { lhs, rhs in
            if lhs.due != rhs.due { return lhs.due < rhs.due }
            if lhs.termID != rhs.termID { return (lhs.termID ?? "") < (rhs.termID ?? "") }
            return lhs.id < rhs.id
        }
        let dayTasks = orderedTasks.filter { sameDay($0.due) }
        taskCount = dayTasks.count
        otherTasks = today ? Array(orderedTasks.dropFirst(taskCount).prefix(3)) : []
        let dayExams = exams.filter { sameDay($0.start) && (!today || $0.end > now) }
        let nearExam = ExamPlan.nextSession(exams, now: now)
        if today, let nearExam, !sameDay(nearExam.start), nearExam.start.timeIntervalSince(now) <= 14 * 86_400 {
            laterExam = nearExam
        } else {
            laterExam = nil
        }
        var rows = available.map(Row.course)
        rows += dayExams.map(Row.exam)
        rows += dayTasks.map(Row.task)
        rows.sort(by: Row.earlier)

        let primary: Row?
        if !today {
            primary = nil
        } else if let exam = ExamPlan.nextSession(dayExams, now: now), exam.start.timeIntervalSince(now) <= 3600 {
            primary = .exam(exam)
        } else if let lesson = available.first, lesson.start.timeIntervalSince(now) <= Double(max(30, min(120, leadMinutes))) * 60 {
            primary = .course(lesson)
        } else if let urgent = dayTasks.first, urgent.due.timeIntervalSince(now) <= 7200 {
            primary = .task(urgent)
        } else {
            primary = rows.first
        }
        focus = primary
        remaining = rows.filter { $0.id != primary?.id }
    }
}

extension TermSelection {
    /// Each term is already chronological. Append its owned intervals in order
    /// so a short overlapping term can end and the longer one resume without a re-sort.
    static func agendaOccurrences(in terms: [TermSummary], from date: Date,
                                  sortedOccurrences: (String) -> [CourseOccurrence]) -> [CourseOccurrence] {
        let calendar = ScheduleRules.calendar
        let day = calendar.startOfDay(for: date)
        let candidates = terms.filter { $0.endDate >= day }
        var boundaries: Set<Date> = [day]
        for term in candidates {
            boundaries.insert(max(day, calendar.startOfDay(for: term.startDate)))
            boundaries.insert(term.endDate.addingTimeInterval(1))
        }
        let points = boundaries.sorted()
        var result: [CourseOccurrence] = []
        for (start, end) in zip(points, points.dropFirst()) {
            guard let owner = current(in: candidates, on: start) else { continue }
            for item in sortedOccurrences(owner.id) {
                if item.start >= end { break }
                if item.start >= start && item.end > item.start { result.append(item) }
            }
        }
        return result
    }
}
