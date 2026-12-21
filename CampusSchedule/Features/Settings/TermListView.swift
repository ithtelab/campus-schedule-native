import SwiftUI

/// 学期列表：切换、新建、重命名、删除。
struct TermListView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: TermSummary?
    @State private var renameText = ""
    private struct Removal {
        let term: TermSummary
        let original: PreviewStore.TermContent
        let lastOfRole: Bool
    }
    @State private var pendingDeletion: Removal?
    @State private var deletionIssue: String?
    @State private var showingNewTerm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.terms) { term in
                        Button {
                            store.selectTerm(term.id)
                            dismiss()
                        } label: {
                            row(term)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(term.id == store.activeTermID ? .isSelected : [])
                        .accessibilityIdentifier("term.\(term.id)")
                        .swipeActions(edge: .trailing) {
                            if store.allTerms.count > 1 && !store.storageReadOnly {
                                Button("删除", systemImage: "trash", role: .destructive) {
                                    if let content = store.termContents[term.id] {
                                        pendingDeletion = Removal(term: term, original: content, lastOfRole: store.terms.count == 1)
                                    }
                                }
                            }
                            Button("重命名", systemImage: "pencil") {
                                renameText = term.name
                                renaming = term
                            }
                        }
                    }
                } header: {
                    Text("\(store.activeRole.title) · 全部学期")
                } footer: {
                    Text(store.hasBothRoles ? "这里只显示当前身份的学期。两份课表分别按日期安排提醒。左滑移除最后一个学期时，也会移除这个身份。" : "轻点切换查看课表。课程提醒和组件按学期日期自动选择课表。")
                }
            }
            .navigationTitle("学期")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("新建", systemImage: "plus") { showingNewTerm = true }
                        .disabled(store.storageReadOnly)
                }
            }
            .alert("重命名学期", isPresented: .init(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            )) {
                TextField("学期名称", text: $renameText)
                Button("保存") {
                    if let term = renaming { store.renameTerm(term.id, to: renameText) }
                    renaming = nil
                }
                Button("取消", role: .cancel) { renaming = nil }
            }
            .alert("删除这个学期？", isPresented: .init(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ), presenting: pendingDeletion) { intent in
                Button("删除", role: .destructive) {
                    guard store.activeRole == intent.original.role, store.termContents[intent.term.id] == intent.original,
                          store.allTerms.count > 1, (store.terms.count == 1) == intent.lastOfRole else {
                        deletionIssue = "学期内容已变化，请重新核对后再删除。"
                        return
                    }
                    if !store.deleteTerm(intent.term.id, now: store.now) {
                        deletionIssue = store.errorMessage ?? "原学期已保留。"
                    }
                    pendingDeletion = nil
                }
                Button("取消", role: .cancel) { pendingDeletion = nil }
            } message: { intent in
                let extra = intent.lastOfRole ? "这是「\(intent.original.role.title)」的最后一个学期。删除后将移除这个身份并返回另一份课表。" : ""
                Text("\(extra)将删除「\(intent.term.name)」的课程、作息、调停课、考试、待办和备课记录。删除前会备份，可在「设置 → 数据与同步 → 备份记录与学期恢复」中恢复。")
            }
            .alert("未能删除学期", isPresented: .init(get: { deletionIssue != nil }, set: { if !$0 { deletionIssue = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(deletionIssue ?? "") }
            .sheet(isPresented: $showingNewTerm) { NewTermView() }
        }
    }

    private func row(_ term: TermSummary) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(term.name).foregroundStyle(.primary)
                Text(dateRange(term)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if term.id == store.activeTermID {
                Image(systemName: "checkmark").foregroundStyle(DesignSystem.accent)
            }
        }
        .contentShape(Rectangle())
    }

    private func dateRange(_ term: TermSummary) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = ScheduleRules.calendar.timeZone
        formatter.dateFormat = "yyyy.MM.dd"
        return "\(formatter.string(from: term.startDate)) – \(formatter.string(from: term.endDate)) · \(term.totalWeeks) 周"
    }

}

private struct NewTermView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var start = Date()
    @State private var weeks = 20
    @State private var reusePeriods = true
    @State private var newTermID: String?
    @State private var importCourses = false
    @State private var addCourse = false
    @State private var message: String?

    private var isMonday: Bool { ScheduleRules.calendar.component(.weekday, from: start) == 2 }

    var body: some View {
        @Bindable var settings = store
        NavigationStack {
            Form {
                if let newTermID {
                    Section("加入课程") {
                        Button("导入课表", systemImage: "square.and.arrow.down") {
                            store.selectTerm(newTermID)
                            importCourses = true
                        }
                        .accessibilityIdentifier("new-term.import")
                        Button("手动添加", systemImage: "plus") { addCourse = true }
                            .accessibilityIdentifier("new-term.add-course")
                    }
                    Section {
                        Toggle("所有学期的上课提醒", isOn: $settings.reminderPreview)
                            .tint(DesignSystem.switchTint)
                            .accessibilityIdentifier("new-term.reminders")
                            .disabled(store.storageReadOnly)
                    } header: {
                        Text("提醒与组件")
                    } footer: {
                        VStack(alignment: .leading, spacing: 10) {
                            if settings.reminderPreview || settings.endReminder {
                                NotificationPermissionPrompt()
                            }
                            Text("长按桌面进入编辑，搜索「课间册」即可添加组件。")
                        }
                    }
                } else {
                    Section("学期信息") {
                        TextField("学期名称", text: $name)
                        DatePicker("第一周周一", selection: $start, displayedComponents: .date)
                        if !isMonday { Text("请选择周一作为开学日。").font(.footnote).foregroundStyle(.secondary) }
                        Stepper("教学周数 · \(weeks) 周", value: $weeks, in: 1...53)
                    }
                    Section {
                        Toggle("沿用「\(store.semesterName)」的作息", isOn: $reusePeriods)
                    } footer: { Text("新学期从空课表开始。") }
                }
                if let message { Section { Text(message).font(.footnote).foregroundStyle(.secondary) } }
            }
            .navigationTitle(newTermID == nil ? "新建学期" : "学期已创建")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if newTermID == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if newTermID != nil { Button("完成") { dismiss() } }
                    else { Button("创建") { create() }.disabled(!isMonday || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
            }
            .onAppear {
                if name.isEmpty && newTermID == nil {
                    name = TermSelection.uniqueName("新学期", existing: store.terms)
                    start = TermSelection.suggestedStart(after: store.terms)
                }
            }
            .sheet(isPresented: $importCourses) { ImportView() }
            .sheet(isPresented: $addCourse) { CourseEditorView(targetTermID: newTermID) }
        }
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
    }

    private func create() {
        let previous = store.activeTermID
        let id = store.addTerm(name: name, start: start, totalWeeks: weeks, reusePeriods: reusePeriods, select: true)
        if id == previous { message = store.errorMessage ?? "未能新建学期，请稍后重试。" }
        else { message = nil; newTermID = id }
    }
}
