import SwiftUI

/// 纪念事件跨学期保存。分组后仍沿用今日页与组件的日期和排序规则。
struct MilestoneListView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: Milestone?
    @State private var pendingDeletion: Milestone?
    @State private var actionError: String?

    // 置顶后事件会移到另一个分区。详情页只绑定稳定 ID，不依赖原来的行仍在列表中。
    private struct Detail: Hashable { let id: String }

    var body: some View {
        let ordered = store.sortedMilestones
        let active = ordered.filter { !isArchived($0) }
        let archived = ordered.filter { isArchived($0) }
        List {
            if ordered.isEmpty {
                ContentUnavailableView {
                    if store.showsCharacter {
                        CampusPaperScene(kind: .countdown, appearance: store.appearance)
                            .frame(maxWidth: 320).frame(height: 100)
                    }
                    Text("还没有纪念事件")
                } description: {
                    Text("从生日到毕业，记下想期待或回望的日子。")
                } actions: {
                    Button("添加纪念事件") { newEvent() }.buttonStyle(.bordered)
                        .disabled(store.storageReadOnly)
                }
                .listRowBackground(Color.clear)
            } else {
                milestoneSection("已置顶", items: active.filter(\.pinned))
                milestoneSection("纪念日与倒数日", items: active.filter { !$0.pinned })
                milestoneSection("已归档", items: archived)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .navigationTitle("纪念事件")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Detail.self) { target in
            MilestoneDetailView(id: target.id)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("自定义事件", systemImage: "calendar.badge.plus") { newEvent() }
                    Button("恋爱日", systemImage: "heart.circle") {
                        editing = Milestone(title: "我们的恋爱日", date: store.now,
                                            direction: .countUp, category: .relationship)
                    }
                    .accessibilityIdentifier("milestone.template.relationship")
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .accessibilityIdentifier("milestone.add")
                .disabled(store.storageReadOnly)
            }
        }
        .sheet(item: $editing) { item in
            MilestoneEditorView(milestone: item, isNew: true) { editing = nil }
                .id(item.id)
                .environment(store)
        }
        .alert("删除这个纪念事件？", isPresented: .init(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { item in
            Button("删除", role: .destructive) {
                if !store.milestones.contains(item) {
                    actionError = "这条纪念事件已更新，请重新确认。"
                } else if !store.updateMilestone(item, deleting: true) {
                    actionError = store.errorMessage ?? "无法删除这个纪念事件。"
                }
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("「\(item.title)」及其提醒会一起移除。")
        }
        .alert("未能删除", isPresented: .init(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) { Button("好") { actionError = nil } } message: { Text(actionError ?? "") }
        .task {
            if store.isPreview && ProcessInfo.processInfo.environment["CAMPUS_PREVIEW_SHEET"] == "milestone-editor" {
                editing = Milestone(title: "", date: store.now, category: .graduation, reminderDaysBefore: 7)
            }
        }
    }

    private func newEvent() {
        editing = Milestone(title: "", date: store.now)
    }

    private func isArchived(_ item: Milestone) -> Bool {
        MilestoneCounter.read(item, now: store.now).isHidden(expiry: item.expiry)
    }

    @ViewBuilder private func milestoneSection(_ title: String, items: [Milestone]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    NavigationLink(value: Detail(id: item.id)) { row(item) }
                    .listRowBackground(DesignSystem.inkCard)
                    .swipeActions(allowsFullSwipe: false) {
                        if !store.storageReadOnly {
                            Button("删除", systemImage: "trash", role: .destructive) { pendingDeletion = item }
                        }
                    }
                }
            } header: {
                Text(title)
            } footer: {
                if items.count > 3, let first = items.first, first.pinned && !isArchived(first) {
                    Text("今日页显示最接近今天的 3 个置顶事件。")
                }
            }
        }
    }

    private func row(_ item: Milestone) -> some View {
        let reading = MilestoneCounter.read(item, now: store.now)
        let hidden = reading.isHidden(expiry: item.expiry)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                InkBadge(symbol: .milestone(item), size: 32)
                    .opacity(hidden ? 0.5 : 1).accessibilityHidden(true)
            }
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title.isEmpty ? "未命名" : item.title)
                        .font(.headline)
                        .foregroundStyle(hidden ? .secondary : .primary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    HStack(spacing: 5) {
                        Text(MilestoneFormat.dateText(reading.effectiveDate, relativeTo: store.now))
                        if item.repeatsAnnually {
                            Image(systemName: "repeat").accessibilityLabel("每年重复")
                        }
                        if !hidden && item.reminderDaysBefore > 0 {
                            Image(systemName: "bell").accessibilityLabel("提前 \(item.reminderDaysBefore) 天提醒")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(MilestoneFormat.primary(item, reading: reading))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(hidden ? .secondary : .primary)
                    .layoutPriority(1)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct MilestoneDetailView: View {
    let id: String
    @Environment(PreviewStore.self) private var store
    @State private var editing: Milestone?
    @State private var actionError: String?

    var body: some View {
        Group {
            if let item = store.milestones.first(where: { $0.id == id }) {
                ScrollView {
                    VStack(spacing: 16) {
                        MilestoneDateCard(item: item, now: store.now, interactive: true)
                        details(item)
                    }
                    .frame(maxWidth: 600)
                    .padding(18)
                    .frame(maxWidth: .infinity)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑") { editing = item }.disabled(store.storageReadOnly)
                    }
                }
            } else {
                ContentUnavailableView("事件已移除", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .background(DesignSystem.inkCanvas)
        .navigationTitle("纪念事件")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { item in
            MilestoneEditorView(milestone: item, isNew: false) { editing = nil }
                .environment(store)
        }
        .alert("未能保存", isPresented: .init(
            get: { actionError != nil }, set: { if !$0 { actionError = nil } }
        )) { Button("好") { actionError = nil } } message: { Text(actionError ?? "") }
    }

    private func details(_ item: Milestone) -> some View {
        let hidden = MilestoneCounter.read(item, now: store.now).isHidden(expiry: item.expiry)
        return VStack(alignment: .leading, spacing: 16) {
            if !hidden {
                Button {
                    guard store.milestones.contains(item) else {
                        actionError = "这条纪念事件已更新，请重新确认。"
                        return
                    }
                    var updated = item
                    updated.pinned.toggle()
                    if !store.updateMilestone(updated) {
                        actionError = store.errorMessage ?? "无法更新置顶状态。"
                    }
                } label: {
                    Label(item.pinned ? "取消置顶" : "置顶到今日页", systemImage: item.pinned ? "pin.slash" : "pin")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(DesignSystem.inkCard, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(CampusPressStyle())
                .disabled(store.storageReadOnly)
                .accessibilityIdentifier("milestone.pin")
                .sensoryFeedback(.selection, trigger: item.pinned)
                if item.pinned && !store.pinnedMilestones.contains(where: { $0.id == item.id }) {
                    Text("已置顶。今日页当前显示离今天更近的 3 个事件。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                if hidden {
                    Label("已归档", systemImage: "archivebox")
                } else {
                    Label(item.repeatsAnnually ? "每年重复" : "单次事件", systemImage: item.repeatsAnnually ? "repeat" : "calendar")
                    if item.reminderDaysBefore > 0 {
                        let alerts = MilestoneReminderPlan.make([item], now: store.now)
                        Label(eventReminderSummary(alerts.map(\.date), now: store.now), systemImage: "bell")
                        if !alerts.isEmpty { NotificationPermissionPrompt() }
                    } else {
                        Label("未设置提醒", systemImage: "bell.slash")
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MilestoneDateCard: View {
    let item: Milestone
    let now: Date
    var interactive = false
    @Environment(PreviewStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize = 50.0
    @State private var heartTaps = 0

    private var scene: InkSceneKind {
        switch item.category {
        case .relationship: .love
        case .birthday: .birthday
        case .exam: .exam
        case .graduation: .celebration
        case .enrollment: .sunrise
        case .personal, .custom: item.direction == .countUp ? .reading : .countdown
        }
    }

    var body: some View {
        let reading = MilestoneCounter.read(item, now: now)
        VStack(spacing: 10) {
            HStack {
                InkBadge(symbol: .milestone(item), size: 23).accessibilityHidden(true)
                Text(item.category.title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text(MilestoneFormat.dateText(reading.effectiveDate, relativeTo: now))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(item.title.isEmpty ? "未命名事件" : item.title)
                .font(interactive ? .title2.weight(.semibold) : .headline)
                .multilineTextAlignment(.center)
                .lineLimit(interactive ? nil : 2)
            if let caption = MilestoneFormat.counterCaption(item, reading: reading) {
                Text(caption).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(MilestoneFormat.number(reading))
                .font(.system(size: min(numberSize, interactive ? 86 : 40), weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.45).monospacedDigit()
                .contentTransition(reduceMotion || suppressMotion ? .identity : .numericText())
                .accessibilityIdentifier("milestone.counter")
            if interactive && store.showsCharacter && !typeSize.isAccessibilitySize {
                CampusPaperScene(kind: scene, appearance: store.appearance,
                                 response: !suppressMotion && !reduceMotion && heartTaps % 2 == 1)
                    .frame(maxWidth: 400).frame(height: 110)
            }
            if let highlight = MilestoneFormat.highlight(item, reading: reading) {
                Label(highlight, systemImage: "sparkle")
                    .font(.subheadline.weight(.medium))
            }
            if interactive && item.category == .relationship { heartButton }
        }
        .padding(interactive ? 20 : 16)
        .frame(maxWidth: .infinity)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: 22))
        .animation(reduceMotion || suppressMotion ? nil : .easeInOut(duration: 0.2), value: reading.state)
    }

    private var heartButton: some View {
        Button { heartTaps += 1 } label: {
            Label(heartTaps == 0 ? "比个心" : "收到啦", systemImage: heartTaps == 0 ? "heart" : "heart.fill")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(.primary.opacity(0.07), in: .capsule)
                .symbolEffect(.bounce, value: reduceMotion || suppressMotion ? 0 : heartTaps)
        }
        .buttonStyle(CampusPressStyle())
        .sensoryFeedback(.selection, trigger: heartTaps)
        .accessibilityLabel("比个心")
        .accessibilityValue(heartTaps == 0 ? "" : "收到啦")
        .accessibilityIdentifier("milestone.heart")
    }
}

private struct MilestoneEditorView: View {
    @Environment(PreviewStore.self) private var store
    @State private var draft: Milestone
    let original: Milestone
    let isNew: Bool
    let close: () -> Void

    init(milestone: Milestone, isNew: Bool, close: @escaping () -> Void) {
        _draft = State(initialValue: milestone)
        self.original = milestone
        self.isNew = isNew
        self.close = close
    }

    /// 旧备份允许任意 0...365 天，编辑时保留当前值。
    private var reminderChoices: [Int] {
        let standard = [0, 1, 3, 7, 14, 30]
        return standard.contains(original.reminderDaysBefore) ? standard : (standard + [original.reminderDaysBefore]).sorted()
    }

    var body: some View {
        let alerts = MilestoneReminderPlan.make([draft], now: store.now)
        let requestsNotification = !alerts.isEmpty && (isNew ||
            alerts.map(\.date) != MilestoneReminderPlan.make([original], now: store.now).map(\.date))
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        EventEditorForm(title: isNew ? "添加纪念事件" : "编辑纪念事件",
                        validationError: title.isEmpty ? "请输入名称。" : nil,
                        requestsNotification: requestsNotification,
                        onSave: save, onCancel: close) {
            Section {
                MilestoneDateCard(item: draft, now: store.now)
                    .listRowInsets(EdgeInsets())
            }
            Section {
                TextField("名称", text: $draft.title)
                    .accessibilityIdentifier("milestone.title")
                DatePicker(draft.countsRelationshipDays ? "在一起的日期" : (draft.direction == .countUp ? "起始日期" : "日期"),
                           selection: $draft.date, displayedComponents: .date)
                Picker("方向", selection: $draft.direction) {
                    ForEach(Milestone.Direction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("分类", selection: $draft.category) {
                    ForEach(Milestone.Category.allCases, id: \.self) { category in
                        Label(category.title, systemImage: category.symbol).tag(category)
                    }
                }
            } header: { Text("基本信息") } footer: { Text(countingHint) }
            Section {
                Toggle("置顶到今日页", isOn: $draft.pinned).tint(DesignSystem.switchTint)
                Toggle("每年重复", isOn: $draft.repeatsAnnually).tint(DesignSystem.switchTint)
                Picker("提前提醒", selection: $draft.reminderDaysBefore) {
                    ForEach(reminderChoices, id: \.self) { days in
                        Text(days == 0 ? "不提醒" : "提前 \(days) 天").tag(days)
                    }
                }
            } header: { Text("展示与提醒") } footer: {
                if draft.reminderDaysBefore > 0 {
                    Text(eventReminderSummary(alerts.map(\.date), now: store.now))
                    if !alerts.isEmpty { NotificationPermissionPrompt(askOnSave: requestsNotification) }
                }
            }
            if !draft.repeatsAnnually {
                Section {
                    Picker("过期后", selection: $draft.expiry) {
                        ForEach(Milestone.Expiry.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("归档后仍可在纪念事件列表里编辑或删除。")
                }
            }
        }
    }

    private var countingHint: String {
        switch draft.direction {
        case .countdown:
            return draft.repeatsAnnually ? "按月日计算，显示距下一次还有几天。"
                : "按日历日倒数。日期过后可继续计数或归档。"
        case .countUp:
            return draft.repeatsAnnually ? "从起始日期持续累计，第二天记为 1 天。开启提醒后，每年按周年日提醒。"
                : "从这一天开始累计，第二天记为 1 天。"
        }
    }

    private func save() -> String? {
        guard isNew || store.milestones.contains(original) else {
            return "这条纪念事件已更新，请重新打开。"
        }
        var updated = draft
        updated.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard store.updateMilestone(updated) else { return store.errorMessage ?? "无法保存纪念事件。" }
        close()
        return nil
    }
}
