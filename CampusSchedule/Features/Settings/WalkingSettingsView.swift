import SwiftUI

struct WalkingSettingsLink: View {
    @Environment(PreviewStore.self) private var store
    @State private var preview = WalkingPreferences(preview: true)

    private var preferences: WalkingPreferences { store.isPreview ? preview : .shared }

    private var summary: String {
        if preferences.unreadable { return "读取失败" }
        if !preferences.value.enabled { return "关闭" }
        if !store.reminderPreview { return "已暂停" }
        let count = preferences.value.routes.count
        return count == 0 ? "待添加路线" : "\(count) 条路线"
    }

    var body: some View {
        NavigationLink {
            WalkingSettingsView(preferences: preferences)
        } label: {
            LabeledContent("换楼提醒", value: summary)
        }
        .accessibilityIdentifier("settings.reminder.walking")
    }
}

private struct WalkingSettingsView: View {
    @Environment(PreviewStore.self) private var store
    let preferences: WalkingPreferences
    @State private var editing: WalkingRoute?
    @State private var reset = false
    @State private var saveFailed = false

    var body: some View {
        Form {
            if preferences.unreadable {
                Section {
                    Text("无法读取本机的步行路线，换楼提醒已暂停。")
                    Button("重新读取") {
                        preferences.reload()
                        store.synchronize()
                    }
                    Button("清空步行路线", role: .destructive) { reset = true }
                        .confirmationDialog("清空这台设备上的所有步行路线？", isPresented: $reset,
                                            titleVisibility: .visible) {
                            Button("清空路线", role: .destructive) { save(.init()) }
                        }
                }
            } else {
                Section {
                    Toggle("换楼提醒", isOn: Binding(get: { preferences.value.enabled }, set: { enabled in
                        var settings = preferences.value
                        settings.enabled = enabled
                        save(settings)
                    }))
                    .tint(DesignSystem.switchTint)
                    .accessibilityIdentifier("settings.walking.enabled")
                    if !store.reminderPreview {
                        Label("上课提醒已关闭，换楼提醒也会暂停。可返回上一页开启。", systemImage: "bell.slash")
                            .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                    }
                } footer: {
                    Text("如果课间不够走到下一节课，或走到后只剩 \(WalkingReminderPlan.margin) 分钟以内，上课提醒会写明出发时间和地点，必要时提前发送。两节课都要允许提醒。")
                }
                Section {
                    ForEach(preferences.value.routes) { route in
                        Button {
                            editing = route
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(route.from) ↔ \(route.to)")
                                Text("步行 \(route.minutes) 分钟").font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .foregroundStyle(.primary)
                        .accessibilityLabel("\(route.from) 和 \(route.to) 之间，步行 \(route.minutes) 分钟")
                        .accessibilityHint("编辑或删除路线")
                    }
                    .onDelete { offsets in
                        var settings = preferences.value
                        settings.routes.remove(atOffsets: offsets)
                        save(settings)
                    }
                    Button("添加步行路线", systemImage: "plus") { editing = WalkingRoute() }
                        .accessibilityIdentifier("settings.walking.add")
                } header: {
                    Text("步行路线")
                } footer: {
                    Text("往返共用同一时间。路线只存在这台设备上，不使用定位，也不随课表分享、备份或同步。")
                }
            }
        }
        .disabled(store.storageReadOnly)
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .navigationTitle("换楼提醒")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { route in
            WalkingRouteEditor(preferences: preferences, draft: route)
        }
        .alert("未能保存步行路线，请稍后重试。", isPresented: $saveFailed) {
            Button("好", role: .cancel) {}
        }
    }

    private func save(_ settings: WalkingSettings) {
        guard !store.storageReadOnly else { return }
        do {
            try preferences.save(settings)
            store.synchronize()
        } catch { saveFailed = true }
    }
}

private struct WalkingRouteEditor: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let preferences: WalkingPreferences
    @State var draft: WalkingRoute
    @State private var saveFailed = false
    @State private var deleting = false
    @State private var choices: [String] = []

    private var existing: Bool { preferences.value.routes.contains { $0.id == draft.id } }
    private var issue: String? { draft.validationError(in: preferences.value.routes) }

    private func loadChoices() {
        var places = store.courses.compactMap { WalkingPlace(room: $0.room, campus: $0.teaching?.campus, title: $0.title) }
        for change in store.exceptions where !change.cancelled {
            if let room = change.room, let place = WalkingPlace(room: room) { places.append(place) }
        }
        var seen: Set<String> = []
        choices = (places.compactMap(\.building) + places.compactMap(\.campus))
            .filter { seen.insert(WalkingPlace.key($0)).inserted }.sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    endpoint("起点", text: $draft.from, identifier: "settings.walking.from")
                    endpoint("终点", text: $draft.to, identifier: "settings.walking.to")
                } footer: {
                    if !draft.from.isEmpty && !draft.to.isEmpty, let issue {
                        Label(issue, systemImage: "exclamationmark.circle")
                    } else {
                        Text("按课表填写楼名或校区。例如「教学楼 A · 302」填「教学楼 A」。")
                    }
                }
                Section {
                    Stepper("步行 \(draft.minutes) 分钟", value: $draft.minutes, in: WalkingRoute.duration)
                        .monospacedDigit()
                        .accessibilityIdentifier("settings.walking.minutes")
                }
                if existing {
                    Button("删除路线", role: .destructive) { deleting = true }
                        .confirmationDialog("删除这条步行路线？", isPresented: $deleting, titleVisibility: .visible) {
                            Button("删除路线", role: .destructive) { commit(delete: true) }
                        }
                }
            }
            .disabled(store.storageReadOnly)
            .onAppear(perform: loadChoices)
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .navigationTitle(existing ? "编辑步行路线" : "添加步行路线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commit(delete: false) }
                        .disabled(store.storageReadOnly || issue != nil)
                        .accessibilityIdentifier("settings.walking.save")
                }
            }
            .alert("未能保存步行路线，请稍后重试。", isPresented: $saveFailed) {
                Button("好", role: .cancel) {}
            }
        }
    }

    private func endpoint(_ label: String, text: Binding<String>, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                .accessibilityHidden(true)
            HStack {
                TextField("教学楼或校区", text: text)
                    .autocorrectionDisabled()
                    .accessibilityLabel(label)
                    .accessibilityIdentifier(identifier)
                if !choices.isEmpty {
                    Menu {
                        ForEach(choices, id: \.self) { name in Button(name) { text.wrappedValue = name } }
                    } label: {
                        Image(systemName: "list.bullet").frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("从本学期课表选择\(label)")
                }
            }
        }
    }

    private func commit(delete: Bool) {
        guard !store.storageReadOnly, delete || issue == nil else { return }
        var settings = preferences.value
        draft.from = draft.from.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.to = draft.to.trimmingCharacters(in: .whitespacesAndNewlines)
        if delete {
            settings.routes.removeAll { $0.id == draft.id }
        } else if let index = settings.routes.firstIndex(where: { $0.id == draft.id }) {
            settings.routes[index] = draft
        } else {
            settings.routes.append(draft)
        }
        do {
            try preferences.save(settings)
            store.synchronize()
            dismiss()
        } catch { saveFailed = true }
    }
}
