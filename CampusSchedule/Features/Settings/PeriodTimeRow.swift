import SwiftUI

/// 首次设置、导入补节和学期设置共用同一套作息校验及学校时区。
struct PeriodTimeRow: View {
    let index: Int
    @Binding var periods: [DemoPeriod]

    static func error(at index: Int, in periods: [DemoPeriod]) -> String? {
        guard periods.indices.contains(index) else { return nil }
        let period = periods[index]
        guard ScheduleArchive.isClockTime(period.start), ScheduleArchive.isClockTime(period.end) else {
            return "请选择有效的上课和下课时间。"
        }
        if period.start >= period.end { return "下课时间需要晚于上课时间。" }
        if index > 0 && periods[index - 1].end > period.start {
            return "与第 \(index) 节重叠，上课时间不能早于 \(periods[index - 1].end)。"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("第 \(index + 1) 节").font(.subheadline.weight(.medium))
            ViewThatFits(in: .horizontal) {
                HStack {
                    picker(start: true).labelsHidden()
                    Text("—").foregroundStyle(.tertiary)
                    picker(start: false).labelsHidden()
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading) {
                    picker(start: true)
                    picker(start: false)
                }
            }
            .font(.subheadline)
            if let error = Self.error(at: index, in: periods) {
                Label(error, systemImage: "exclamationmark.circle").font(.footnote)
            }
        }
        .padding(.vertical, 4)
        .environment(\.calendar, ScheduleRules.calendar)
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
    }

    private func picker(start: Bool) -> some View {
        let label = start ? "上课" : "下课"
        return DatePicker(label, selection: timeBinding(start: start), displayedComponents: .hourAndMinute)
            .accessibilityLabel("第 \(index + 1) 节\(label)")
    }

    private func timeBinding(start: Bool) -> Binding<Date> {
        Binding {
            // 节次被删掉时，正在关闭的 DatePicker 仍可能读写一次。
            guard periods.indices.contains(index) else { return Date() }
            let value = start ? periods[index].start : periods[index].end
            return ScheduleRules.date(day: Date(), time: value) ?? Date()
        } set: { value in
            guard periods.indices.contains(index) else { return }
            if start { periods[index].start = ScheduleRules.time(value) }
            else { periods[index].end = ScheduleRules.time(value) }
        }
    }
}
