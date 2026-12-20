import SwiftUI

struct WeekPickerSheet: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let weeks = teachingWeeks()
        let current = store.currentWeek
        let isCurrentTerm = store.activeTermID == store.todayTermID && (1...weeks.count).contains(current)
        let selected = min(max(1, store.selectedWeek), weeks.count)
        NavigationStack {
            VStack(spacing: 0) {
                termSummary(weeks, current: current, isCurrentTerm: isCurrentTerm)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(weeks) { week in
                                option(week, selected: week.id == selected,
                                       isCurrent: isCurrentTerm && week.id == current)
                                    .id(week.id)
                            }
                        }
                    }
                    .onChange(of: store.activeTermID, initial: true) { _, _ in
                        proxy.scrollTo(selected, anchor: .center)
                    }
                }
            }
            .navigationTitle("选择教学周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isCurrentTerm && current != selected {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("回到本周") { select(current) }
                            .accessibilityIdentifier("schedule.week.current")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tint(DesignSystem.toolbarTint)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func select(_ week: Int) {
        guard week >= 1, week <= store.totalWeeks else { return }
        if store.selectedWeek != week { store.selectedWeek = week }
        dismiss()
    }

    private func termSummary(_ weeks: [Week], current: Int, isCurrentTerm: Bool) -> some View {
        let count = weeks.reduce(0) { $0 + $1.lessons }
        let status = current < 1 ? "尚未开学" : current > weeks.count ? "已结束" : "非当前学期"
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Text(store.semesterName.isEmpty ? "课表" : store.semesterName)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if isCurrentTerm {
                    Text("\(weeks.count) 周 · \(count) 次课")
                } else {
                    Text("\(weeks.count) 周 · \(status)")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .layoutPriority(1)
        }
        .padding(.horizontal, DesignSystem.spacing)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func option(_ week: Week, selected: Bool, isCurrent: Bool) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: 10))
        let lessons = week.lessons == 0 ? "无课" : "\(week.lessons) 次课"
        return Button {
            select(week.id)
        } label: {
            HStack(alignment: stacked ? .top : .center, spacing: 10) {
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        weekHeading(week.id, selected: selected, isCurrent: isCurrent)
                        ViewThatFits(in: .horizontal) {
                            Text(week.dates).fixedSize()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(week.firstDay)
                                Text("至 \(week.lastDay)")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(lessons)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(week.lessons == 0 ? Color.secondary : Color.primary)
                        .layoutPriority(1)
                }
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .opacity(selected ? 1 : 0)
            }
            .monospacedDigit()
            .padding(.vertical, 11)
            .padding(.horizontal, DesignSystem.spacing)
            .background(selected ? DesignSystem.surface : Color.clear)
            .overlay(alignment: .bottom) {
                Divider().padding(.horizontal, DesignSystem.spacing)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCurrent ? "第 \(week.id) 周，本周" : "第 \(week.id) 周")
        .accessibilityValue("\(week.dates)，\(lessons)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("schedule.week.option.\(week.id)")
    }

    private func weekHeading(_ number: Int, selected: Bool, isCurrent: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            Text("第 \(number) 周")
                .font(.body.weight(selected ? .bold : .medium))
            if isCurrent {
                Text("本周").font(.caption.weight(.semibold)).underline()
            }
        }
    }

    private struct Week: Identifiable {
        let id: Int
        let firstDay: String
        let lastDay: String
        let lessons: Int
        var dates: String { "\(firstDay) 至 \(lastDay)" }
    }

    private func teachingWeeks() -> [Week] {
        let calendar = ScheduleRules.calendar
        let year = calendar.component(.year, from: store.now)
        // occurrences 已合并连堂、过滤停课并按实际时间排序。游标只向前移动一次，
        // 调到另一周的课也会落在正确的日期范围内。
        var lessons = store.occurrences[...]
        var start = calendar.startOfDay(for: store.semesterStart)
        return (1...max(1, store.totalWeeks)).map { number in
            let next = calendar.date(byAdding: .day, value: 7, to: start) ?? store.date(week: number + 1)
            let end = calendar.date(byAdding: .day, value: -1, to: next) ?? store.date(week: number, day: 6)
            var count = 0
            while let lesson = lessons.first, lesson.start < next {
                if lesson.start >= start { count += 1 }
                lessons.removeFirst()
            }
            let startYear = calendar.component(.year, from: start)
            let endYear = calendar.component(.year, from: end)
            let first = Self.dateLabel(start, in: calendar, includeYear: startYear != year || startYear != endYear)
            let last = Self.dateLabel(end, in: calendar, includeYear: startYear != endYear)
            start = next
            return Week(id: number, firstDay: first, lastDay: last, lessons: count)
        }
    }

    private static func dateLabel(_ date: Date, in calendar: Calendar, includeYear: Bool) -> String {
        let prefix = includeYear ? "\(calendar.component(.year, from: date))年" : ""
        return "\(prefix)\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日"
    }
}
