import Foundation

extension TermSelection {
    /// 选中任意一天或反推当前教学周时，都按学校时区回到第一周周一。
    static func firstMonday(containing date: Date, inWeek week: Int = 1) -> Date {
        let calendar = ScheduleRules.calendar
        let day = calendar.startOfDay(for: date)
        let offset = (calendar.component(.weekday, from: day) + 5) % 7
        let weeks = min(53, max(1, week)) - 1
        return calendar.date(byAdding: .day, value: -offset - weeks * 7, to: day) ?? day
    }
}

extension TermSummary {
    func overlappingTerms(in terms: [TermSummary]) -> [TermSummary] {
        let start = ScheduleRules.calendar.startOfDay(for: startDate)
        let end = endDate
        return terms.filter { $0.id != id && $0.startDate <= end && $0.endDate >= start }
    }
}

/// 新建时只快照学期信息与作息，不持有课程、考试、调课、待办或备课记录。
struct NewTermPlan<Period: Equatable>: Identifiable {
    struct Source: Equatable, Identifiable {
        let term: TermSummary
        let role: ScheduleRole
        let periods: [Period]
        var id: String { term.id }
    }

    let originID: String
    var id: String { originID }
    let role: ScheduleRole
    let suggestedDay: Date?
    var name: String
    var start: Date
    var weeks: Int
    private(set) var source: Source?

    init(current: Source, terms: [TermSummary], suggestedDay: Date? = nil) {
        originID = current.id
        role = current.role
        self.suggestedDay = suggestedDay.map { ScheduleRules.calendar.startOfDay(for: $0) }
        name = TermSelection.uniqueName("新学期", existing: terms)
        start = suggestedDay.map { TermSelection.firstMonday(containing: $0) }
            ?? TermSelection.suggestedStart(after: terms)
        weeks = current.term.totalWeeks
        source = current
    }

    var preview: TermSummary {
        TermSummary(id: "", name: name, startDate: start, totalWeeks: weeks)
    }

    func courseDay(in term: TermSummary) -> Date? {
        guard let suggestedDay, term.contains(suggestedDay) else { return nil }
        return suggestedDay
    }

    mutating func use(_ choice: Source?) {
        if let choice, choice.role != role { return }
        source = choice
        weeks = choice?.term.totalWeeks ?? 20
    }

    func issue(currentID: String, currentRole: ScheduleRole, sources: [Source]) -> String? {
        guard currentID == originID, currentRole == role else {
            return "当前学期或身份已切换，请关闭后重新新建。"
        }
        if let source, !sources.contains(source) {
            return "原学期已变化，请重新选择作息来源。"
        }
        return nil
    }
}

/// 缩短作息只把尾部暂存到本次编辑草稿里。保存时仅写入仍可见的节次。
struct PeriodDraft<Period> {
    var periods: [Period]
    private var hidden: [Period] = []
    var canRestore: Bool { !hidden.isEmpty }

    init(_ periods: [Period]) { self.periods = periods }

    @discardableResult
    mutating func resize(to count: Int, extending: ([Period], Int) -> [Period]?) -> Bool {
        guard count > 0 else { return false }
        let available = periods + hidden
        guard let next = extending(available, count), next.count == count else { return false }
        hidden = Array(available.dropFirst(count))
        periods = next
        return true
    }

    /// 导入可能只增加周数，或只补齐了一部分节次。未涉及的尾部仍可恢复。
    mutating func acceptExpansion(_ expanded: [Period]) where Period: Equatable {
        guard expanded.starts(with: periods) else { return }
        hidden = Array(hidden.dropFirst(expanded.count - periods.count))
        periods = expanded
    }
}
