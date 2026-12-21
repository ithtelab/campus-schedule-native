extension DemoPeriod {
    /// 仅补齐末尾，保留用户编辑过的节次。不能容纳完整新课时时不返回部分结果。
    @MainActor
    static func extending(_ periods: [DemoPeriod], to count: Int) -> [DemoPeriod]? {
        guard PreviewStore.supportedPeriodRange.contains(count) else { return nil }
        var result = Array(periods.prefix(count))
        for index in result.count..<count {
            guard let times = PeriodSuggestion.next(after: result.last?.end) else { return nil }
            result.append(DemoPeriod(id: index + 1, start: times.start, end: times.end))
        }
        return result
    }
}
