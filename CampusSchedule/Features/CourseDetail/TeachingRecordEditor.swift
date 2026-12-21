import SwiftUI

struct TeachingRecordEditor: View {
    let snapshot: TeachingPlanSnapshot
    let onSaved: () -> Void

    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TeachingRecord
    @State private var confirmDiscard = false
    @State private var confirmClear = false
    @State private var saveError: String?

    init(snapshot: TeachingPlanSnapshot, onSaved: @escaping () -> Void) {
        self.snapshot = snapshot
        self.onSaved = onSaved
        _draft = State(initialValue: snapshot.original ?? TeachingRecord(
            courseID: snapshot.course.id, week: snapshot.lesson.week))
    }

    private var hasChanges: Bool {
        if let original = snapshot.original { return original != draft }
        return !draft.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    context
                    Toggle("已备课", isOn: $draft.prepared)
                        .tint(DesignSystem.switchTint)
                        .disabled(store.storageReadOnly)
                        .accessibilityIdentifier("teacher.prepared")
                }
                .listRowBackground(DesignSystem.inkCard)

                Section {
                    notes("教案", hint: "目标、重点和教学步骤", text: $draft.topic, id: "teacher.topic")
                    notes("准备事项", hint: "课件、讲义、器材等", text: $draft.materials, id: "teacher.materials")
                } header: { Text("课前") }
                .listRowBackground(DesignSystem.inkCard)

                Section {
                    notes("上课进度", hint: "这节课讲到哪里", text: $draft.progress, id: "teacher.progress")
                    notes("批改记录", hint: "作业反馈和下次讲评重点", text: $draft.grading, id: "teacher.grading")
                } header: { Text("课后") }
                .listRowBackground(DesignSystem.inkCard)

                if snapshot.original != nil && !store.storageReadOnly {
                    Section {
                        Button("清空本次记录", systemImage: "trash", role: .destructive) {
                            confirmClear = true
                        }
                        .accessibilityIdentifier("teacher.clearPlan")
                    }
                    .listRowBackground(DesignSystem.inkCard)
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(DesignSystem.inkCanvas)
            .navigationTitle("备课与进度")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.storageReadOnly ? "完成" : "取消") {
                        if hasChanges { confirmDiscard = true } else { dismiss() }
                    }
                }
                if !store.storageReadOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            if draft.isEmpty { confirmClear = true } else { save(draft) }
                        }
                        .disabled(!hasChanges)
                        .accessibilityIdentifier("teacher.savePlan")
                    }
                }
            }
            .interactiveDismissDisabled(hasChanges)
            .alert("放弃本次修改？", isPresented: $confirmDiscard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃修改", role: .destructive) { dismiss() }
            }
            .alert("清空本次记录？", isPresented: $confirmClear) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    save(TeachingRecord(courseID: snapshot.course.id, week: snapshot.lesson.week))
                }
            } message: {
                Text("将清空「\(snapshot.course.title)」\(snapshot.lesson.dateLabel) 的教案、准备事项、进度和批改记录，并取消已备课标记。其他课次不受影响。")
            }
            .alert("未能保存", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: { Text(saveError ?? "") }
        }
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(snapshot.course.title)
                .font(.title3.bold())
                .foregroundStyle(DesignSystem.inkTitle)
                .accessibilityAddTraits(.isHeader)
            if let label = snapshot.course.teaching?.groupLabel, !label.isEmpty {
                Text(label)
            }
            Text(snapshot.lesson.dateLabel)
            Text(snapshot.lesson.detail)
        }
        .font(.subheadline)
        .foregroundStyle(DesignSystem.inkNote)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }

    private func notes(_ title: String, hint: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(DesignSystem.inkNote)
                .accessibilityHidden(true)
            if store.storageReadOnly {
                Text(text.wrappedValue.isEmpty ? "尚未填写" : text.wrappedValue)
                    .textSelection(.enabled)
                    .accessibilityLabel("\(title)，\(text.wrappedValue.isEmpty ? "尚未填写" : text.wrappedValue)")
            } else {
                TextField(hint, text: text, axis: .vertical)
                    .lineLimit(2...10)
                    .accessibilityLabel(title)
                    .accessibilityHint(hint)
                    .accessibilityIdentifier(id)
            }
        }
        .foregroundStyle(DesignSystem.inkTitle)
        .padding(.vertical, 3)
    }

    private func save(_ value: TeachingRecord) {
        let termID = snapshot.termID
        let course = snapshot.course
        guard !store.storageReadOnly,
              store.course(withID: course.id, in: termID) == course,
              TeachingLesson.options(for: course, in: termID, store: store).contains(snapshot.lesson),
              store.teachingRecord(courseID: course.id, week: snapshot.lesson.week, in: termID) == snapshot.original else {
            saveError = "课程、上课时间或备课内容已变化。当前输入还在，请复制需要保留的文字后重新打开。"
            return
        }
        guard store.saveTeachingRecord(value, replacing: snapshot.original, in: termID) else {
            saveError = store.errorMessage ?? "本次备课未能保存，请稍后重试。"
            return
        }
        onSaved()
        dismiss()
    }
}
