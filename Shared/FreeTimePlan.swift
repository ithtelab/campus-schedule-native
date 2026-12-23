import Foundation

/// 选择范围用校历日期和每天的分钟数表示。生成的结果只保留日期和时间。
struct FreeTimePlan: Equatable, Sendable {
    struct Filters: Equatable, Sendable {
        var minimumMinutes = 1
        var commuteMinutes = 0
        var reserveLunch = false
        var lunchStart = 12 * 60
        var lunchEnd = 13 * 60 + 30

        var validLunch: Bool {
            !reserveLunch || (lunchStart >= 0 && lunchStart < lunchEnd && lunchEnd < 24 * 60)
        }
    }

    struct Request: Equatable, Sendable {
        let firstDay: Date
        let lastDay: Date
        let startMinute: Int
        let endMinute: Int
        var filters = Filters()

        var validHours: Bool {
            0 <= startMinute && startMinute < endMinute && endMinute < 24 * 60
        }
    }

    struct Term {
        let startDate: Date
        /// 调停课前有排课的教学周。即使整周只排的一节课停了，也能识别原日期。
        let scheduledWeeks: Set<Int>
        /// 由课表展开并应用调停课后的真实课次。
        let occurrences: [CourseOccurrence]
        let exams: [Exam]
    }

    struct Slot: Hashable, Sendable {
        let day: Date
        let startMinute: Int
        let endMinute: Int

        var timeRange: String {
            String(format: "%02d:%02d–%02d:%02d", startMinute / 60, startMinute % 60,
                   endMinute / 60, endMinute % 60)
        }
    }

    struct Day: Identifiable, Equatable, Sendable {
        let id: Date
        let slots: [Slot]
    }

    /// 文字和海报只读取这份已勾选的清单，不接触任何原始事件。
    struct Share: Equatable, Sendable {
        static let posterLimit = 20
        let days: [Day]
        var count: Int { days.reduce(0) { $0 + $1.slots.count } }
        var allowsPoster: Bool { (1...Self.posterLimit).contains(count) }

        var text: String {
            let lines = days.map { day in
                let times = day.slots.map(\.timeRange).joined(separator: "、")
                return ScheduleRules.lessonDay(day.id, includeYear: true) + "  " + times
            }
            return (["我的空闲时间（北京时间）"] + lines).joined(separator: "\n")
        }
    }

    let days: [Day]
    let unknownDayCount: Int

    init(request: Request, terms: [Term]) {
        let calendar = ScheduleRules.calendar
        let first = calendar.startOfDay(for: request.firstDay)
        let last = calendar.startOfDay(for: request.lastDay)
        let filters = request.filters
        guard request.validHours, first <= last, filters.validLunch, filters.minimumMinutes > 0,
              (0..<24 * 60).contains(filters.commuteMinutes),
              let limit = calendar.date(byAdding: .day, value: 1, to: last) else {
            days = []
            unknownDayCount = 0
            return
        }

        let range = first..<limit
        var covered = Set<Date>()
        var uncertain = Set<Date>()
        var busy = [Range<Date>]()
        let commute = TimeInterval(filters.commuteMinutes * 60)
        func record(start: Date, end: Date) {
            guard start < end else {
                uncertain.insert(calendar.startOfDay(for: start))
                return
            }
            let padded = start.addingTimeInterval(-commute)..<end.addingTimeInterval(commute)
            guard padded.overlaps(range) else { return }
            busy.append(padded)
            if range.contains(start) { covered.insert(calendar.startOfDay(for: start)) }
        }

        // 学期边界和空白学期都不能证明有空。只有考试或调入课的周只补入实际日期。
        for term in terms {
            let anchor = calendar.startOfDay(for: term.startDate)
            for week in term.scheduledWeeks where (1...53).contains(week) {
                guard let monday = calendar.date(byAdding: .day, value: (week - 1) * 7, to: anchor),
                      monday < limit, let next = calendar.date(byAdding: .day, value: 7, to: monday),
                      next > first else { continue }
                for offset in 0..<7 {
                    if let day = calendar.date(byAdding: .day, value: offset, to: monday), range.contains(day) {
                        covered.insert(day)
                    }
                }
            }
            for lesson in term.occurrences {
                record(start: lesson.start, end: lesson.end)
            }
            for exam in term.exams {
                guard let start = ExamPlan.startDate(exam), let end = ExamPlan.endDate(exam) else {
                    uncertain.insert(calendar.startOfDay(for: exam.date))
                    continue
                }
                record(start: start, end: end)
            }
        }

        covered.subtract(uncertain)
        let dayCount = calendar.dateComponents([.day], from: first, to: limit).day ?? 0
        unknownDayCount = max(0, dayCount - covered.count)
        if filters.reserveLunch {
            for day in covered {
                let start = day.addingTimeInterval(Double(filters.lunchStart * 60))
                let end = day.addingTimeInterval(Double(filters.lunchEnd * 60))
                busy.append(start..<end)
            }
        }
        busy.sort { $0.lowerBound < $1.lowerBound }
        var index = 0
        days = covered.sorted().map { day in
            let start = day.addingTimeInterval(Double(request.startMinute * 60))
            let end = day.addingTimeInterval(Double(request.endMinute * 60))
            while index < busy.count && busy[index].upperBound <= start { index += 1 }
            var slots = [Slot]()
            var cursor = start
            func addGap(until stop: Date) {
                // 调课时间可能含秒。只保留完整空闲分钟，避免把上课的部分分钟分享出去。
                let a = Int(ceil(cursor.timeIntervalSince(day) / 60))
                let b = Int(floor(stop.timeIntervalSince(day) / 60))
                if b - a >= filters.minimumMinutes {
                    slots.append(Slot(day: day, startMinute: a, endMinute: b))
                }
            }
            for interval in busy[index...] {
                if interval.lowerBound >= end || cursor >= end { break }
                if interval.lowerBound > cursor { addGap(until: interval.lowerBound) }
                cursor = max(cursor, interval.upperBound)
            }
            if cursor < end { addGap(until: end) }
            return Day(id: day, slots: slots)
        }
    }

    /// 按当前结果重新核对选择。同步、调课或切换日期后，旧时段不会混入分享文字。
    func share(for selection: Set<Slot>) -> Share? {
        guard !selection.isEmpty else { return nil }
        let selected = days.compactMap { day -> Day? in
            let slots = day.slots.filter { selection.contains($0) }
            return slots.isEmpty ? nil : Day(id: day.id, slots: slots)
        }
        return selected.isEmpty ? nil : Share(days: selected)
    }
}
