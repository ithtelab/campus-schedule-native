import Foundation

extension AcademicRefreshDiff {
    /// 只排列待核对列表，不修改教务原始行。改时、停课也需留意原定的较早时段。
    func reviewQueue(totalWeeks: Int, firstMonday: Date, periods: [ArchivedPeriod], now: Date) -> [AcademicRefreshChange] {
        let rows = changes(totalWeeks: totalWeeks)
        guard rows.count > 1, (1...53).contains(totalWeeks) else { return rows }
        let calendar = ScheduleRules.calendar
        let today = calendar.startOfDay(for: now)
        let week = max(1, ScheduleRules.week(on: today, semesterStart: firstMonday))
        let start = calendar.startOfDay(for: firstMonday)
        func next(_ course: ParsedCourse) -> Date? {
            guard week <= totalWeeks, (0...6).contains(course.weekday) else { return nil }
            let begins = periods.first { $0.index == course.startPeriod }?.start
            let ends = periods.first { $0.index == course.endPeriod }?.end
            for target in week...totalWeeks where course.weeks.isEmpty || course.weeks.contains(target) {
                guard let date = calendar.date(byAdding: .day, value: (target - 1) * 7 + course.weekday, to: start),
                      date >= today else { continue }
                if let ends, let finish = ScheduleRules.date(day: date, time: ends), finish <= now { continue }
                return begins.flatMap { ScheduleRules.date(day: date, time: $0) } ?? date
            }
            return nil
        }
        let dated = rows.enumerated().map { index, row -> (Int, Date) in
            let first = [row.before, row.after].compactMap { $0.flatMap(next) }.min() ?? .distantFuture
            return (index, first)
        }
        return dated.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 < $1.1 }.map { rows[$0.0] }
    }
}

extension AcademicRefreshChange {
    func shortDescription(periods: [ArchivedPeriod]) -> String? {
        guard let course = after ?? before, (0...6).contains(course.weekday) else { return nil }
        let day = CourseSearch.weekdayName(course.weekday)
        let time = periods.first { $0.index == course.startPeriod }?.start ?? "第 \(course.startPeriod) 节"
        let label = "\(day) \(time) \(course.title)"
        guard let old = before else { return "新增 · " + label }
        guard let new = after else { return "教务页未列出 · " + label }
        if old.title == new.title, old.teacher == new.teacher, old.weekday == new.weekday,
           old.startPeriod == new.startPeriod, old.endPeriod == new.endPeriod, old.weeks == new.weeks,
           ScheduleRules.needsMove(from: old.room, to: new.room) == true {
            return label + " · " + old.room + " → " + new.room
        }
        if old.weekday != new.weekday || old.startPeriod != new.startPeriod || old.endPeriod != new.endPeriod {
            return "时间有调整 · " + label
        }
        if old.weeks != new.weeks { return "周次有调整 · " + label }
        return "安排有变化 · " + label
    }
}
