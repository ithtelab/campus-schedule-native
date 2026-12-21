import SwiftUI

/// 导入前的预览与确认。用户在这里看到将要写入的全部内容。
struct ImportPreviewView: View {
    @State private var plan: ImportPlanner.Plan
    let onConfirm: (ImportPlanner.Plan) -> Bool
    let onCancel: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var writeError: String?
    @State private var previewChanged = false
    @State private var baseline: PreviewStore.TermContent?
    @State private var draft: [DemoPeriod] = []
    @State private var editingPeriods = false
    @State private var confirmingPartialImport = false

    init(plan: ImportPlanner.Plan, onConfirm: @escaping (ImportPlanner.Plan) -> Bool,
         onCancel: @escaping () -> Void) {
        _plan = State(initialValue: plan)
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    private var currentTerm: PreviewStore.TermContent? { store.termContents[store.activeTermID] }
    private var hasChanged: Bool {
        previewChanged || plan.targetTermID != store.activeTermID || currentTerm == nil
            || (baseline != nil && baseline != currentTerm)
    }

    private var canWrite: Bool { baseline != nil && !hasChanged && !store.storageReadOnly }

    private var grouped: [(weekday: Int, courses: [ParsedCourse])] {
        Dictionary(grouping: plan.courses, by: \.weekday)
            .map { (weekday: $0.key, courses: $0.value.sorted { $0.startPeriod < $1.startPeriod }) }
            .sorted { $0.weekday < $1.weekday }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("课程安排", value: "\(plan.courses.count) 条")
                    if plan.replacedCount > 0 {
                        LabeledContent("更新已有安排", value: "\(plan.replacedCount) 条")
                    }
                    if !plan.conflicts.isEmpty {
                        LabeledContent("时间重叠", value: "\(plan.conflicts.count) 处")
                            .foregroundStyle(.orange)
                    }
                } header: { Text("将导入「\(store.terms.first { $0.id == plan.targetTermID }?.name ?? store.semesterName)」") }

                ForEach(plan.warnings.indices, id: \.self) { index in
                    Section { Label(plan.warnings[index], systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary) }
                }
                if let recovery = plan.periodRecovery, !hasChanged {
                    Section {
                        Button {
                            guard canWrite, let baseline else { return }
                            guard let proposed = DemoPeriod.extending(baseline.periods, to: recovery.requiredCount) else {
                                writeError = "当天剩余时间不足，请先到「学期与作息」调整节次时间。"
                                return
                            }
                            writeError = nil
                            draft = proposed
                            editingPeriods = true
                        } label: {
                            Label("补齐到第 \(recovery.requiredCount) 节", systemImage: "clock.badge.plus")
                        }
                        .accessibilityIdentifier("import.preview.extend")
                        .disabled(!canWrite)
                    } footer: { Text("核对新增节次的时间后，自动重新预览这份课表。") }
                }
                if hasChanged {
                    Section { Label("学期或课程已变化，请退出预览后重新解析。", systemImage: "arrow.clockwise").font(.footnote) }
                }
                if let writeError { Section { Text(writeError).font(.footnote) } }

                if !plan.conflicts.isEmpty {
                    Section {
                        ForEach(plan.conflicts.indices, id: \.self) { index in
                            let conflict = plan.conflicts[index]
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(conflict.incoming.title) 与 \(conflict.existingTitle)").font(.callout)
                                Text("\(conflict.detail) · \(conflict.fromSameImport ? "本次导入内" : "与已有课程")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text("时间冲突")
                    } footer: {
                        Text("导入后这些时段会有两门课。可以继续导入，之后在课表里调整。")
                    }
                }

                ForEach(grouped, id: \.weekday) { group in
                    Section(weekdayTitle(group.weekday)) {
                        ForEach(group.courses, id: \.self) { course in
                            row(course)
                        }
                    }
                }
            }
            .navigationTitle("确认导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { onCancel() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入") {
                        if plan.periodRecovery != nil { confirmingPartialImport = true }
                        else { confirm() }
                    }
                        .fontWeight(.semibold)
                        .disabled(!plan.isApplicable || !canWrite)
                }
            }
            .alert("仅导入已列出的安排？", isPresented: $confirmingPartialImport) {
                Button("返回核对", role: .cancel) {}
                Button("仅导入 \(plan.courses.count) 条") { confirm() }
            } message: { Text("超出当前作息的课程会被跳过。你也可以先补齐节次。") }
            .sheet(isPresented: $editingPeriods) { periodEditor }
            .onAppear {
                guard baseline == nil else { return }
                guard plan.basis == store.makeImportPlan(.empty).basis else { previewChanged = true; return }
                baseline = currentTerm
            }
            // 即使冲突数量不变，预览期间同步的教室、教师或作息也不能被旧预览覆盖。
            .onChange(of: store.activeTermID) { _, _ in previewChanged = true }
            .onChange(of: currentTerm) { _, term in
                if baseline != nil && baseline != term { previewChanged = true }
            }
        }
    }

    private func confirm() {
        guard canWrite, plan.isApplicable else { return }
        if !onConfirm(plan) { writeError = store.errorMessage ?? "导入未完成，请核对当前学期后重试。" }
    }

    private var periodEditor: some View {
        NavigationStack {
            Form {
                if let baseline {
                    Section {
                        if let last = baseline.periods.last {
                            LabeledContent("第 \(last.id) 节下课", value: last.end)
                        }
                        ForEach(Array(draft.indices.dropFirst(baseline.periods.count)), id: \.self) { index in
                            PeriodTimeRow(index: index, periods: $draft)
                        }
                    } footer: {
                        Text("仅追加新节次，已有节次时间不变。保存后回到预览，仍需确认导入。取消导入也会保留新作息。")
                    }
                }
                if hasChanged { Text("学期或课程已变化，请退出预览后重新解析。") }
                else if let writeError { Text(writeError) }
            }
            .navigationTitle("核对新增节次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editingPeriods = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存作息") { savePeriods() }
                        .accessibilityIdentifier("import.periods.save")
                        .disabled(!canSavePeriods)
                }
            }
        }
    }

    private var canSavePeriods: Bool {
        guard canWrite, let baseline, draft.count == plan.periodRecovery?.requiredCount,
              draft.count > baseline.periods.count, draft.starts(with: baseline.periods) else { return false }
        return draft.indices.allSatisfy { PeriodTimeRow.error(at: $0, in: draft) == nil }
    }

    private func savePeriods() {
        guard canSavePeriods, let term = baseline, let source = plan.recoverySource else { return }
        guard store.applyAcademicSettings(termID: store.activeTermID, name: term.name, start: term.startDate,
                                          weeks: term.totalWeeks, periods: draft) else {
            writeError = store.errorMessage ?? "作息未保存，请核对节次时间。"
            return
        }
        baseline = currentTerm
        plan = store.makeImportPlan(source)
        writeError = nil
        editingPeriods = false
    }

    private func row(_ course: ParsedCourse) -> some View {
        let details = CourseDisplay.details(["第\(course.startPeriod)–\(course.endPeriod)节",
                                             CourseDisplay.room(course.room), CourseDisplay.teacher(course.teacher)])
        return HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize, store.appearance.density.showsCharacter {
                InkBadge(symbol: .course(course.title), size: 28)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(course.title).font(.body.weight(.medium))
                Text(details).font(.subheadline).foregroundStyle(.secondary)
                Text(weeksText(course.weeks)).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func weeksText(_ weeks: Set<Int>) -> String {
        guard !weeks.isEmpty else { return "整学期" }
        let sorted = weeks.sorted()
        // 连续区间压成「1-8」，其余用逗号。
        var parts: [String] = []
        var start = sorted[0]
        var previous = sorted[0]
        for week in sorted.dropFirst() {
            if week == previous + 1 { previous = week; continue }
            parts.append(start == previous ? "\(start)" : "\(start)-\(previous)")
            start = week; previous = week
        }
        parts.append(start == previous ? "\(start)" : "\(start)-\(previous)")
        return parts.joined(separator: ",") + " 周"
    }

    private func weekdayTitle(_ weekday: Int) -> String {
        "周" + ImportPlanner.weekdayName(weekday)
    }
}

struct ImportArchiveReview: View {
    let archive: ScheduleArchive
    let restore: () throws -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section("备份内容") {
                    LabeledContent("备份日期") { Text(archive.exportedAt, format: .dateTime.year().month().day().hour().minute()) }
                    LabeledContent("学期", value: "\(archive.semesters.count) 个")
                    LabeledContent("纪念事件", value: "\(archive.milestones.count) 条")
                }
                Section("学期") {
                    ForEach(archive.semesters, id: \.id) { term in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(term.name)
                            Text("\(term.courses.count) 门课程 · \(term.exams.count) 场考试 · \(term.courseTasks.count) 条待办")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button("恢复这份备份", role: .destructive) { confirming = true }
                } footer: {
                    Text("恢复会替换本机全部学期和纪念事件，并保留恢复前的副本。")
                }
                if let error { Section { Text(error).font(.footnote) } }
            }
            .navigationTitle("预览备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .alert("恢复备份并替换本机数据？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button("替换本机数据", role: .destructive) {
                    do { try restore() }
                    catch { self.error = store.errorMessage ?? error.localizedDescription }
                }
            } message: {
                Text("将用备份中的 \(archive.semesters.count) 个学期替换本机的 \(store.terms.count) 个学期。")
            }
        }
    }
}

struct AcademicChangesView: View {
    let refresh: AcademicRefreshService
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<AcademicRefreshChange> = []
    @State private var removalConfirmation: (connectionID: UUID, latest: Set<ParsedCourse>, changes: [AcademicRefreshChange])?
    @State private var confirmingRemoval = false
    @State private var feedback: String?

    private var changes: [AcademicRefreshChange] {
        guard let connection = refresh.connection, !refresh.requiresReconnect(connection) else { return [] }
        return connection.diff.changes(totalWeeks: connection.totalWeeks)
    }

    private var selectedChanges: [AcademicRefreshChange] { changes.filter { selection.contains($0) } }

    var body: some View {
        NavigationStack {
            List {
                if let connection = refresh.connection {
                    sourceSection(connection)
                    if changes.isEmpty {
                        Text("当前没有待核对的变更。")
                    } else {
                        Section {
                            ForEach(changes) { change in
                                Toggle(isOn: binding(for: change)) { changeRow(change) }
                            }
                        } header: { Text("选择要处理的变更") }
                        actions(connection)
                    }
                    if let termID = connection.termID, store.canUndoAcademicChanges(termID: termID) {
                        Button("撤销上次应用", systemImage: "arrow.uturn.backward") {
                            if store.undoAcademicChanges(termID: termID) {
                                refresh.reopenLastAppliedReview()
                                feedback = "已恢复应用变更前的本地课表。"
                            } else {
                                feedback = store.errorMessage ?? "课表已再次编辑，无法撤销上次应用。"
                            }
                        }
                        .disabled(refresh.busy)
                    }
                } else {
                    Text("教务连接已关闭。")
                }
                if let feedback { Section { Text(feedback).font(.footnote) } }
                if let message = refresh.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("教务课表变更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .onChange(of: changes) { _, current in selection.formIntersection(current) }
            .onChange(of: refresh.connection?.id) { _, _ in
                selection.removeAll()
                removalConfirmation = nil
                feedback = nil
            }
            .alert("应用选中的教务变更？", isPresented: $confirmingRemoval) {
                Button("取消", role: .cancel) {}
                Button("应用并移除", role: .destructive) {
                    if let removalConfirmation, let connection = refresh.connection,
                       connection.id == removalConfirmation.connectionID, connection.latest == removalConfirmation.latest {
                        apply(removalConfirmation.changes, to: connection)
                    } else { feedback = "教务结果已更新，请重新选择。" }
                }
            } message: { Text("选中的移除会从本地课表删除对应安排。请先对照学校通知。") }
        }
    }

    private func sourceSection(_ connection: AcademicRefreshService.Connection) -> some View {
        Section("教务来源") {
            LabeledContent("学校", value: connection.school)
            LabeledContent("学期", value: store.terms.first { $0.id == connection.termID }?.name ?? connection.term)
        }
    }

    private func actions(_ connection: AcademicRefreshService.Connection) -> some View {
        Section {
            Button("应用所选到课表", systemImage: "checkmark.circle") {
                if selectedChanges.contains(where: { $0.after == nil }) {
                    removalConfirmation = (connection.id, connection.latest, selectedChanges)
                    confirmingRemoval = true
                } else { apply(selectedChanges, to: connection) }
            }
            .disabled(selectedChanges.isEmpty || refresh.busy || store.storageReadOnly)
            Button("忽略所选", systemImage: "minus.circle") {
                if refresh.markReviewed(id: connection.id, latest: connection.latest, changes: selectedChanges) {
                    selection.removeAll()
                    feedback = "已标记所选变更为忽略。"
                } else { feedback = refresh.message ?? "教务结果已更新，请重新选择。" }
            }
            .disabled(selectedChanges.isEmpty || refresh.busy)
        } footer: { Text("只处理选中的条目。页面未见的课程，请核对停课通知后再移除。") }
    }

    private func apply(_ chosen: [AcademicRefreshChange], to connection: AcademicRefreshService.Connection) {
        guard let termID = connection.termID, refresh.canReview(id: connection.id, latest: connection.latest, changes: chosen) else {
            feedback = "教务结果已更新，请重新选择。"
            return
        }
        guard store.applyAcademicChanges(chosen, termID: termID) else {
            feedback = store.errorMessage ?? "本机课表已变动，请核对后再试。"
            return
        }
        let reviewed = refresh.markReviewed(id: connection.id, latest: connection.latest, changes: chosen, applied: true)
        selection.removeAll()
        feedback = reviewed ? "已应用 \(chosen.count) 条变更。" : "本机课表已更新，教务核对状态暂未保存。"
    }

    private func binding(for change: AcademicRefreshChange) -> Binding<Bool> {
        Binding(get: { selection.contains(change) }, set: { selected in
            if selected { selection.insert(change) }
            else { selection.remove(change) }
        })
    }

    private func changeRow(_ change: AcademicRefreshChange) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(change.after?.title ?? change.before?.title ?? "课程").font(.headline)
            if let before = change.before { courseSummary(before, label: change.after == nil ? "页面未见" : "原安排") }
            if let after = change.after { courseSummary(after, label: change.before == nil ? "新增" : "新安排") }
        }
        .accessibilityElement(children: .combine)
    }

    private func courseSummary(_ course: ParsedCourse, label: String) -> some View {
        let weeks = course.weeks.isEmpty ? "整学期"
            : "第 \(course.weeks.sorted().map(String.init).joined(separator: "、")) 周"
        let room = CourseDisplay.room(course.room) ?? "教室待确认"
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(label) · 周\(ImportPlanner.weekdayName(course.weekday)) 第 \(course.startPeriod)–\(course.endPeriod) 节")
            Text("\(room) · \(weeks)")
            if let teacher = CourseDisplay.teacher(course.teacher) { Text(teacher) }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
