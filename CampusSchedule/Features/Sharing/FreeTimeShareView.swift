import SwiftUI

struct FreeTimeShareView: View {
    private enum Scope: Hashable {
        case week(Int)
        case dates
    }

    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scope = Scope.week(1)
    @State private var firstDay = Date()
    @State private var lastDay = Date()
    @State private var startMinute = 8 * 60
    @State private var endMinute = 21 * 60
    @State private var filters = FreeTimePlan.Filters()
    @State private var selection = Set<FreeTimePlan.Slot>()
    @State private var showingPreview = false

    private var request: FreeTimePlan.Request {
        switch scope {
        case .week(let week):
            .init(firstDay: store.date(week: week), lastDay: store.date(week: week, day: 6),
                  startMinute: startMinute, endMinute: endMinute, filters: filters)
        case .dates:
            .init(firstDay: firstDay, lastDay: lastDay, startMinute: startMinute, endMinute: endMinute,
                  filters: filters)
        }
    }

    private var terms: [FreeTimePlan.Term] {
        // 不跟随今日页的身份筛选。学期重叠时，也要扣除另一份课表上的安排。
        store.termContents.map { id, term in
            FreeTimePlan.Term(startDate: term.startDate, scheduledWeeks: Set(term.courses.flatMap(\.weeks)),
                              occurrences: store.occurrences(in: id), exams: term.exams)
        }
    }

    var body: some View {
        let range = request
        let plan = FreeTimePlan(request: range, terms: terms)
        let share = plan.share(for: selection)
        Form {
            options(range)
            if !range.validHours {
                Text("结束时间须晚于开始时间，请选择同一天内的时段。")
            } else if !filters.validLunch {
                Text("午休结束时间须晚于开始时间。")
            } else if plan.days.isEmpty {
                ContentUnavailableView("没有可参考的安排", systemImage: "calendar",
                    description: Text("请选择有排课的教学周，或有考试、调入课程的日期。"))
            } else {
                if plan.unknownDayCount > 0 {
                    Text("有 \(plan.unknownDayCount) 天缺少排课信息，已跳过。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(plan.days) { day in daySection(day) }
            }
        }
        .navigationTitle("分享空闲时间")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.calendar, ScheduleRules.calendar)
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
        .tint(DesignSystem.accent)
        .safeAreaInset(edge: .bottom) {
            if let share {
                Button { showingPreview = true } label: {
                    FreeTimeAction(title: "预览已选的 \(share.count) 个时段", icon: "doc.plaintext")
                }
                .accessibilityIdentifier("freeTime.preview")
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .sheet(isPresented: $showingPreview) {
            if let share { FreeTimePreview(share: share) }
        }
        .onChange(of: store.activeTermID, initial: true) { _, _ in
            scope = .week(min(max(1, store.selectedWeek), store.totalWeeks))
            firstDay = ScheduleRules.calendar.startOfDay(for: store.now)
            lastDay = firstDay
            selection.removeAll()
            showingPreview = false
        }
        .onChange(of: store.totalWeeks) { _, count in
            if case .week(let week) = scope, week > count { scope = .week(count) }
        }
        .onChange(of: range) { _, _ in selection.removeAll() }
        .onChange(of: plan) { _, current in
            selection.formIntersection(current.days.flatMap(\.slots))
            showingPreview = false
        }
    }

    private func options(_ range: FreeTimePlan.Request) -> some View {
        Section {
            Picker("日期范围", selection: $scope) {
                Text("自选日期").tag(Scope.dates)
                ForEach(1...store.totalWeeks, id: \.self) { week in
                    Text("第 \(week) 周").tag(Scope.week(week))
                }
            }
            .accessibilityIdentifier("freeTime.range")
            if scope == .dates {
                DatePicker("开始日期", selection: $firstDay, displayedComponents: .date)
                    .onChange(of: firstDay) { old, new in
                        if lastDay == old || lastDay < new { lastDay = new }
                    }
                DatePicker("结束日期", selection: $lastDay, in: firstDay..., displayedComponents: .date)
            } else {
                let from = ScheduleRules.lessonDay(range.firstDay, includeYear: true, includeWeekday: false)
                let to = ScheduleRules.lessonDay(range.lastDay, includeYear: true, includeWeekday: false)
                Text("\(from) 至 \(to)").font(.subheadline).foregroundStyle(.secondary)
            }
            DatePicker("每天开始", selection: clock($startMinute), displayedComponents: .hourAndMinute)
            DatePicker("每天结束", selection: clock($endMinute), displayedComponents: .hourAndMinute)
            DisclosureGroup("更多筛选") {
                Picker("最短时长", selection: $filters.minimumMinutes) {
                    Text("不限").tag(1)
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) 分钟").tag($0) }
                }
                Picker("前后各留通勤时间", selection: $filters.commuteMinutes) {
                    Text("不预留").tag(0)
                    ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { Text("\($0) 分钟").tag($0) }
                }
                Toggle("留出午休", isOn: $filters.reserveLunch).tint(DesignSystem.switchTint)
                if filters.reserveLunch {
                    DatePicker("午休开始", selection: clock($filters.lunchStart), displayedComponents: .hourAndMinute)
                    DatePicker("午休结束", selection: clock($filters.lunchEnd), displayedComponents: .hourAndMinute)
                }
            }
        } header: {
            Text("北京时间")
        } footer: {
            Text("按本机已录入的上课、授课和考试计算，已考虑调停课。请自行核对待办和私人安排。只分享勾选的日期和时段，后续变更不会同步。")
        }
    }

    private func clock(_ minute: Binding<Int>) -> Binding<Date> {
        let calendar = ScheduleRules.calendar
        let day = calendar.startOfDay(for: firstDay)
        return Binding(get: { day.addingTimeInterval(Double(minute.wrappedValue * 60)) },
                       set: { date in
            minute.wrappedValue = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        })
    }

    private func daySection(_ day: FreeTimePlan.Day) -> some View {
        let date = ScheduleRules.lessonDay(day.id, includeYear: true)
        let allSelected = selection.isSuperset(of: day.slots)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        return Section {
            if day.slots.isEmpty {
                Text("没有符合条件的空档").foregroundStyle(.secondary)
            }
            ForEach(day.slots, id: \.self) { slot in
                let checked = selection.contains(slot)
                Button {
                    if checked { selection.remove(slot) } else { selection.insert(slot) }
                } label: {
                    HStack {
                        Text(slot.timeRange).monospacedDigit()
                        Spacer()
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(checked ? Color.primary : .secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(date)，\(slot.timeRange)")
                .accessibilityAddTraits(checked ? .isSelected : [])
                .accessibilityIdentifier("freeTime.slot")
            }
        } header: {
            layout {
                Text(date).frame(maxWidth: .infinity, alignment: .leading)
                if day.slots.count > 1 {
                    Button {
                        if allSelected { selection.subtract(day.slots) } else { selection.formUnion(day.slots) }
                    } label: {
                        Text(allSelected ? "取消全选" : "全选")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(allSelected ? "取消选择\(date)的全部时段" : "选择\(date)的全部时段")
                }
            }
        }
    }
}

private struct FreeTimePreview: View {
    private enum Format: Hashable { case text, poster }

    let share: FreeTimePlan.Share
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var format = Format.text
    @State private var poster: Image?
    @State private var renderFailed = false

    var body: some View {
        let text = share.text
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("分享预览").font(.headline)
                Spacer()
                Button("返回修改") { dismiss() }
            }
            if share.allowsPoster {
                let picker = Picker("分享格式", selection: $format) {
                    Text("文字").tag(Format.text)
                    Text("黑白海报").tag(Format.poster)
                }
                .accessibilityIdentifier("freeTime.format")
                if typeSize.isAccessibilitySize {
                    picker.pickerStyle(.menu)
                } else {
                    picker.pickerStyle(.segmented)
                }
            } else {
                Text("海报最多放 \(FreeTimePlan.Share.posterLimit) 个时段。可直接分享完整文字，或返回减少时段。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if format == .poster, let poster {
                ScrollView {
                    poster.resizable().scaledToFit()
                        .accessibilityLabel(text)
                        .accessibilityIdentifier("freeTime.poster")
                }
                ShareLink(item: poster, preview: SharePreview("我的空闲时间", image: poster)) {
                    FreeTimeAction(title: "分享海报", icon: "square.and.arrow.up")
                }
                .accessibilityIdentifier("freeTime.sharePoster")
            } else if format == .text {
                ScrollView {
                    Text(verbatim: text)
                        .monospacedDigit()
                        .lineSpacing(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("freeTime.text")
                }
                ShareLink(item: text, preview: SharePreview("我的空闲时间")) {
                    FreeTimeAction(title: "分享文字", icon: "square.and.arrow.up")
                }
                .accessibilityIdentifier("freeTime.share")
            } else if renderFailed {
                ContentUnavailableView("无法生成海报", systemImage: "photo",
                                       description: Text("请选择文字分享，或返回减少时段后再试。"))
            } else {
                ProgressView("正在生成海报").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding()
        .tint(DesignSystem.accent)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: format) { _, value in
            guard value == .poster, share.allowsPoster, poster == nil else { return }
            let renderer = ImageRenderer(content: FreeTimePoster(share: share))
            renderer.scale = 3
            renderer.isOpaque = true
            if let result = renderer.uiImage {
                poster = Image(uiImage: result)
            } else {
                renderFailed = true
            }
        }
    }
}

/// 固定导出字号和纸张宽度，最多 20 个时段。预览直接使用交给系统分享的同一张图。
private struct FreeTimePoster: View {
    let share: FreeTimePlan.Share

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("我的空闲时间").font(.system(size: 26, weight: .bold))
                Spacer()
                Label("北京时间", systemImage: "clock").font(.system(size: 13, weight: .medium))
            }
            .padding(22)
            .foregroundStyle(.white)
            .background(.black)
            VStack(spacing: 0) {
                ForEach(share.days) { day in
                    let weekday = ScheduleRules.calendar.component(.weekday, from: day.id)
                    if day.id != share.days.first?.id {
                        Rectangle().fill(.black.opacity(0.2)).frame(height: 1)
                    }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(["周日", "周一", "周二", "周三", "周四", "周五", "周六"][weekday - 1])
                                .font(.system(size: 18, weight: .semibold))
                            Text(ScheduleRules.lessonDay(day.id, includeYear: true, includeWeekday: false))
                                .font(.system(size: 13))
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 8) {
                            ForEach(day.slots, id: \.self) { slot in
                                Text(slot.timeRange)
                                    .font(.system(size: 21, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                            }
                        }
                    }
                    .padding(.vertical, 15)
                }
            }
            .padding(.horizontal, 22)
        }
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.black)
        .background(.white)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }
}

private struct FreeTimeAction: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(DesignSystem.inkCanvas)
            .padding(.horizontal)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(DesignSystem.inkTitle, in: .capsule)
    }
}
