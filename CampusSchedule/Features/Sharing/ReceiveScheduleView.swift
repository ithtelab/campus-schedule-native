import SwiftUI

/// 隔空投送、「文件」和 App 里的文件选择器共用此确认流程。
struct ReceiveScheduleView: View {
    let document: ClassmateSchedule
    let onSaved: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ClassmateImportDraft?
    @State private var separate = false
    @State private var name = ""
    @State private var excluded: Set<Int> = []
    @State private var pending: ClassmateImportDraft.Request?
    @State private var review: ClassmateImportDraft.Review?
    @State private var issue: String?

    /// 保存主动取消的原始行号，位置互换时只改变哪些行可以导入。
    private var indices: Set<Int> {
        guard let draft else { return [] }
        let rows = separate ? draft.separateRows : draft.compatibleRows
        return Set(rows.compactMap { $0.missing == nil ? nil : $0.index }).subtracting(excluded)
    }

    var body: some View {
        NavigationStack {
            List {
                if let draft {
                    if !draft.isCurrent(in: store) {
                        Section {
                            Label("本机课表已变化，或有待核对的同步内容。请重新核对后再导入。", systemImage: "exclamationmark.circle")
                            if !store.storageReadOnly && store.pendingCloudConflict == nil {
                                Button("重新核对", action: load)
                            }
                        }
                    } else {
                        destination(draft)
                        choices(separate ? draft.separateRows : draft.compatibleRows)
                    }
                }
            }
            .disabled(pending != nil)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if pending != nil {
                    ProgressView("正在核对课程和考试…")
                        .padding(20).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .navigationTitle("收到同学的课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("下一步", action: prepare)
                        .disabled(pending != nil || draft?.isCurrent(in: store) != true || indices.isEmpty)
                        .accessibilityIdentifier("schedule.receive.next")
                }
            }
            .onAppear { if draft == nil { load() } }
            .task(id: pending?.id) { if let pending { await check(pending) } }
            .sheet(item: $review) { candidate in
                ScheduleImportConfirmation(review: candidate) {
                    review = nil
                    onSaved()
                    dismiss()
                }
            }
            .alert("暂时无法导入", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(issue ?? "") }
        }
    }

    @ViewBuilder private func destination(_ draft: ClassmateImportDraft) -> some View {
        Section("分享的学期") { SharedTermSummary(term: document.term) }
        Section {
            if let mismatch = draft.mismatch {
                Label(mismatch, systemImage: "calendar.badge.exclamationmark").font(.subheadline)
                if draft.original.role == .student {
                    LabeledContent("本机第一周周一", value: draft.original.sharedCalendar.firstMonday)
                }
                Text("将另存并打开一个学生学期，保留现有课表。").font(.footnote).foregroundStyle(.secondary)
            } else {
                Picker("导入到", selection: $separate) {
                    Text(draft.original.name).tag(false)
                    Text("新建学生学期").tag(true)
                }
                .accessibilityIdentifier("schedule.receive.target")
                if !separate && draft.original.emptyStudentPlaceholder {
                    Text("空白课表将采用对方的开学日期和作息。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if separate {
                TextField("新学期名称", text: $name)
                    .accessibilityIdentifier("schedule.receive.name")
            }
        } header: {
            Text("保存位置")
        } footer: {
            Text(separate ? "不会复制对方的账号、教务连接或个人事项。"
                 : "同名、同星期、同节次的安排只补缺少的周次。已有的教室、任课老师和调停课保持原样。")
        }
    }

    private func choices(_ rows: [ClassmateSchedule.Addition]) -> some View {
        let possible = Set(rows.filter { $0.missing != nil }.map(\.index))
        let checkedIndices = possible.subtracting(excluded)
        return Section {
            if possible.isEmpty {
                Label("这些课本机都已排好，无需重复导入。", systemImage: "checkmark.circle")
            }
            ForEach(rows, id: \.index) { row in
                let index = row.index
                let checked = checkedIndices.contains(index)
                if let lesson = row.missing {
                    Button {
                        if checked { excluded.insert(index) } else { excluded.remove(index) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(checked ? Color.primary : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                SharedLessonLabel(lesson: lesson, term: document.term)
                                if !row.skippedWeeks.isEmpty {
                                    Text("已保留本机 \(CourseSearch.weeksText(row.skippedWeeks, totalWeeks: document.term.totalWeeks))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("schedule.receive.row.\(index)")
                    .accessibilityValue(checked ? "已勾选" : "未勾选")
                } else {
                    let original = document.lessons[index]
                    DisclosureGroup("\(original.title) · 已有") {
                        SharedLessonLabel(lesson: original, term: document.term)
                        Text("以上是对方的安排，不会覆盖本机。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            HStack {
                Text("已选 \(checkedIndices.count) 条新增安排")
                Spacer()
                if !possible.isEmpty {
                    Button(checkedIndices == possible ? "取消全选" : "全选") {
                        if checkedIndices == possible { excluded.formUnion(possible) }
                        else { excluded.subtract(possible) }
                    }
                }
            }
        }
    }

    private func load() {
        do {
            let draft = try ClassmateImportDraft(document: document, store: store)
            self.draft = draft
            separate = draft.mismatch != nil
            name = draft.suggestedName
        } catch { issue = error.localizedDescription }
    }

    private func prepare() {
        guard let draft else { return }
        do {
            pending = try draft.request(in: store, separate: separate, name: name, indices: indices)
        } catch { issue = error.localizedDescription }
    }

    private func check(_ request: ClassmateImportDraft.Request) async {
        let worker = Task.detached(priority: .userInitiated) { try ClassmateImportDraft.check(request) }
        let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
        guard !Task.isCancelled, pending?.id == request.id else { return }
        pending = nil
        guard draft?.isCurrent(in: store) == true else {
            issue = "核对期间本机课表有变化，请重新核对。"
            return
        }
        do { review = try result.get() }
        catch { issue = error.localizedDescription }
    }
}

private struct ScheduleImportConfirmation: View {
    let review: ClassmateImportDraft.Review
    let onSaved: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent(review.isNew ? "创建并打开学生学期" : "导入到", value: review.proposed.name)
                    TermDatePreview(term: TermSummary(id: review.targetID, name: review.proposed.name,
                        startDate: review.proposed.startDate, totalWeeks: review.proposed.totalWeeks),
                        otherTerms: store.terms(for: .student))
                    DisclosureGroup("查看新增的 \(review.count) 条安排") {
                        ForEach(review.proposed.courses.suffix(review.count)) { lesson in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(lesson.title).font(.headline)
                                Text("\(CourseSearch.weekdayName(lesson.weekday)) \(lesson.startTime)–\(lesson.endTime) · \(CourseSearch.weeksText(lesson.weeks, totalWeeks: review.proposed.totalWeeks))")
                                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                            }
                        }
                    }
                    if review.conflicts.isEmpty {
                        Label("目标学期内未发现新的课程或考试冲突", systemImage: "checkmark.circle")
                    }
                } footer: {
                    Text(review.isNew ? "旧学期保留在「全部学期」中，不会与同学保持同步。"
                         : "只添加选中的新课次，不会覆盖已有安排或与同学保持同步。")
                }
                if !review.conflicts.isEmpty {
                    Section {
                        ForEach(review.conflicts.prefix(20), id: \.self) { conflict in
                            Text(conflict.summary).font(.subheadline)
                        }
                        if review.conflicts.count > 20 {
                            Text("另有 \(review.conflicts.count - 20) 项时间重叠。").foregroundStyle(.secondary)
                        }
                    } header: { Text("时间重叠 · \(review.conflicts.count) 项") }
                    footer: { Text("返回可取消勾选。继续导入会同时保留有冲突的安排。") }
                }
                Section {
                    Button(review.conflicts.isEmpty ? "确认导入" : "保留冲突并导入") {
                        do {
                            try store.acceptClassmateSchedule(review)
                            onSaved()
                        } catch { issue = error.localizedDescription }
                    }
                    .accessibilityIdentifier("schedule.receive.confirm")
                }
            }
            .navigationTitle("核对课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } } }
            .alert("没有导入课表", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(issue ?? "") }
        }
    }
}
