import SwiftUI

/// 以首次预览的顺序分配稳定编号。改名、换星期或只选部分课程，都不应改变其他行的勾选状态。
private struct ImportPreviewDraft {
    struct Row: Identifiable {
        let id: Int
        let original: ParsedCourse
        var course: ParsedCourse
        var selected = true
        var result: ParsedCourse?
        var recovered = false
        var alternative = false
    }

    private var source: ImportPlanner.Plan
    private(set) var plan: ImportPlanner.Plan
    private(set) var rows: [Row]
    private(set) var selectedCount: Int
    private(set) var recoveredCount = 0
    private(set) var revision = UUID()

    init(_ plan: ImportPlanner.Plan) {
        self.source = plan
        self.plan = plan
        self.selectedCount = plan.courses.count
        self.rows = plan.courses.enumerated().map { index, course in
            Row(id: index, original: course, course: course, result: course)
        }
        appendAlternatives(plan.alternativeCourses, recovered: false)
    }

    private mutating func appendAlternatives(_ alternatives: [ParsedCourse], recovered: Bool) {
        for course in alternatives {
            let row = Row(id: rows.count, original: course, course: course, selected: false,
                          recovered: recovered, alternative: true)
            rows.append(row)
        }
        if recovered { recoveredCount += alternatives.count }
    }

    var hasAlternatives: Bool { rows.contains(where: \.alternative) }
    private var canSelectMore: Bool { rows.contains { !$0.alternative && !$0.selected } }

    var bulkTitle: String? {
        if canSelectMore { return hasAlternatives ? "全选普通课" : "全选" }
        guard selectedCount > 0 else { return nil }
        return hasAlternatives ? "全部取消" : "取消全选"
    }

    var canImport: Bool {
        plan.isApplicable && selectedCount == plan.courses.count
            && rows.allSatisfy { !$0.selected || $0.result != nil }
    }

    func problem(for row: Row) -> String {
        if let weeks = plan.basis?.totalWeeks,
           rows.contains(where: {
               $0.selected && $0.id != row.id && ImportPlanner.sameIdentity($0.course, row.course, totalWeeks: weeks)
           }) {
            if row.alternative { return "同组教学班只能选一个，请取消多选的班。" }
            return "与另一条所选安排同名、同时间，请修改或只保留一条。"
        }
        return "无法导入，请对照提示修改或取消选择。"
    }

    var grouped: [(weekday: Int, rows: [Row])] {
        Dictionary(grouping: rows, by: \.course.weekday).map { weekday, rows in
            (weekday: weekday, rows: rows.sorted {
                ($0.course.startPeriod, $0.course.endPeriod, $0.id) < ($1.course.startPeriod, $1.course.endPeriod, $1.id)
            })
        }.sorted { $0.weekday < $1.weekday }
    }

    mutating func toggleAll() {
        let select = canSelectMore
        // 全选只补上普通课，保留手选的教学班。明确点“全部取消”时才清空所有选择。
        for index in rows.indices where !select || !rows[index].alternative { rows[index].selected = select }
        replan()
    }

    mutating func toggle(_ id: Int) {
        guard rows.indices.contains(id) else { return }
        rows[id].selected.toggle()
        replan()
    }

    mutating func edit(_ course: ParsedCourse, for row: Row) {
        guard rows.indices.contains(row.id), course != rows[row.id].course else { return }
        rows[row.id].course = course
        replan()
    }

    mutating func extendPeriods(to count: Int) {
        // 旧备选及其勾选状态由 rows 保留。只追加新恢复的普通课与备选班，再应用编辑。
        let previousCount = source.courses.count
        source = source.replanned(with: source.courses, periodCount: count)
        for (index, course) in zip(source.sourceIndices, source.courses) where index >= previousCount {
            let row = Row(id: rows.count, original: course, course: course, recovered: true)
            rows.append(row)
            recoveredCount += 1
        }
        appendAlternatives(source.alternativeCourses, recovered: true)
        replan()
    }

    private mutating func replan() {
        revision = UUID()
        let selected = rows.filter(\.selected)
        selectedCount = selected.count
        // 始终从同一份来源重算。编辑过程中短暂出现的重复或矛盾提示应随修正消失。
        plan = source.replanned(with: selected.map(\.course))
        for index in rows.indices { rows[index].result = nil }
        for (index, result) in zip(plan.sourceIndices, plan.courses) where selected.indices.contains(index) {
            rows[selected[index].id].result = result
        }
    }
}

struct ImportPreviewView: View {
    @State private var review: ImportPreviewDraft
    private let hasRefreshCandidate: Bool
    let onConfirm: (ImportPlanner.Plan) -> Bool
    let onCancel: () -> Void
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var writeError: String?
    @State private var previewChanged = false
    @State private var baseline: PreviewStore.TermContent?
    @State private var draft: [DemoPeriod] = []
    @State private var editingPeriods = false
    @State private var editing: ImportPreviewDraft.Row?
    @State private var checked: CheckedImport?
    @State private var checkFailure: UUID?
    @State private var confirmation: CheckedImport?

    private struct CheckedImport {
        let revision: UUID
        let plan: ImportPlanner.Plan
        let conflicts: StudentImportConflictCheck
    }

    init(plan: ImportPlanner.Plan, onConfirm: @escaping (ImportPlanner.Plan) -> Bool,
         onCancel: @escaping () -> Void) {
        self.init(plan: plan, hasRefreshCandidate: false, onConfirm: onConfirm, onCancel: onCancel)
    }

    init(plan: ImportPlanner.Plan, hasRefreshCandidate: Bool,
         onConfirm: @escaping (ImportPlanner.Plan) -> Bool, onCancel: @escaping () -> Void) {
        _review = State(initialValue: ImportPreviewDraft(plan))
        self.hasRefreshCandidate = hasRefreshCandidate
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    private var plan: ImportPlanner.Plan { review.plan }
    private var currentTerm: PreviewStore.TermContent? { store.termContents[store.activeTermID] }
    private var targetName: String {
        baseline?.name ?? plan.targetTermID.flatMap { store.termContents[$0]?.name } ?? "原学期"
    }

    private var blockReason: String? {
        if previewChanged || plan.targetTermID != store.activeTermID || currentTerm?.role != .student
            || (baseline != nil && baseline != currentTerm) {
            return "学期或课程已变化，请退出预览后重新解析。"
        }
        if store.storageReadOnly { return "本机数据已受保护，请到「数据与同步」中恢复。" }
        if store.pendingCloudConflict != nil { return "请先到「数据与同步」核对本机和 iCloud 中的课表。" }
        return nil
    }

    private var canWrite: Bool { baseline != nil && blockReason == nil }
    private var checkID: UUID? { canWrite && review.canImport ? review.revision : nil }
    private var verified: CheckedImport? {
        guard let checked, checked.revision == checkID else { return nil }
        return checked
    }

    var body: some View {
        NavigationStack {
            List {
                if let issue = blockReason ?? writeError {
                    Section { Label(issue, systemImage: "exclamationmark.triangle").font(.footnote) }
                }
                summary
                notices
                if let verified, !verified.conflicts.entries.isEmpty { conflicts(verified.conflicts.entries) }
                courseSections
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if hasRefreshCandidate {
                    Label(plan.wasEdited ? "已修改或筛选课程，本次仅手动导入，原有教务连接保持不变。"
                                         : "修改或筛选课程后仅手动导入，原有教务连接不变。", systemImage: "info.circle")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                        .background(.bar)
                        .accessibilityIdentifier("import.preview.connection")
                }
            }
            .navigationTitle("确认导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { onCancel() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("导入") { requestImport() }
                        .fontWeight(.semibold)
                        .disabled(verified == nil)
                        .accessibilityIdentifier("import.preview.confirm")
                }
            }
            .alert(confirmationTitle, isPresented: Binding(
                get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
            ), presenting: confirmation) { request in
                Button("返回核对", role: .cancel) {}
                Button(approvalTitle) { confirm(request) }
                    .accessibilityIdentifier("import.preview.approve")
            } message: { request in
                Text(confirmationMessage(request))
            }
            .sheet(item: $editing) { row in
                if let baseline {
                    ImportCourseEditor(course: row.course, original: row.original, periods: baseline.periods,
                                       totalWeeks: baseline.totalWeeks, blockReason: blockReason) { course in
                        guard canWrite, editing?.id == row.id else { return }
                        review.edit(course, for: row)
                        writeError = nil
                        editing = nil
                    }
                }
            }
            .sheet(isPresented: $editingPeriods) { periodEditor }
            .onAppear {
                guard baseline == nil else { return }
                guard plan.basis == store.makeImportPlan(.empty).basis else { previewChanged = true; return }
                baseline = currentTerm
            }
            .task(id: checkID) { await checkConflicts() }
            // 即使冲突数量不变，预览期间同步的教室、教师或作息也不能被旧预览覆盖。
            .onChange(of: store.activeTermID) { _, _ in previewChanged = true }
            .onChange(of: currentTerm) { _, term in
                if baseline != nil && baseline != term { previewChanged = true }
            }
            .onChange(of: checkID) { _, revision in
                if revision != confirmation?.revision { confirmation = nil }
            }
        }
    }

    private func checkConflicts() async {
        guard let revision = checkID, let term = baseline, let termID = plan.targetTermID,
              checked?.revision != revision else { return }
        let requested = plan
        let worker = Task.detached(priority: .userInitiated) {
            try StudentImportConflictCheck.evaluate(requested, in: term, termID: termID)
        }
        let result = await withTaskCancellationHandler {
            await worker.result
        } onCancel: {
            worker.cancel()
        }
        // 即使用户先取消再重新勾回同一条，也不复用上一轮尚未完成的核对。
        guard !Task.isCancelled, checkID == revision, requested == plan,
              term == baseline, term == currentTerm else { return }
        switch result {
        case .success(let conflicts):
            checked = CheckedImport(revision: revision, plan: requested, conflicts: conflicts)
            checkFailure = nil
        case .failure:
            checkFailure = revision
        }
    }

    private var summary: some View {
        Section {
            if !review.rows.isEmpty {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text("已选 \(review.selectedCount) / \(review.rows.count) 条")
                        .font(.headline.monospacedDigit()).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("共 \(review.rows.count) 条，已选 \(review.selectedCount) 条")
                        .accessibilityIdentifier("import.preview.count")
                    if let title = review.bulkTitle {
                        Button {
                            review.toggleAll()
                            writeError = nil
                        } label: {
                            Text(title).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!canWrite)
                        .accessibilityIdentifier("import.preview.selectAll")
                    }
                }
                if review.selectedCount > plan.courses.count {
                    Label("所选安排中有 \(review.selectedCount - plan.courses.count) 条无法导入，请编辑或取消勾选。", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("import.preview.invalid")
                } else if let checkID, verified == nil {
                    if checkFailure == checkID {
                        Label("无法核对实际课次和考试，请检查所选安排或重新解析。", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                    } else {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在核对课次和考试…").font(.subheadline)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("import.preview.checking")
                    }
                } else if review.selectedCount > 0 {
                    Text("新增 \(plan.addedCount) 条 · 更新 \(plan.updatedCount) 条 · 无变化 \(plan.unchangedCount) 条")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(DesignSystem.inkNote)
                        .accessibilityIdentifier("import.preview.changes")
                }
            } else {
                Text("当前没有可导入的安排。").font(.subheadline)
            }
            if review.recoveredCount > 0 {
                Label("作息已保存，补回 \(review.recoveredCount) 条安排，请再次核对。", systemImage: "clock.badge.checkmark")
                    .font(.subheadline)
            }
        } header: {
            Text("将导入「\(targetName)」")
        } footer: {
            if review.hasAlternatives {
                Text("备选教学班需要手动勾选，请按教师和地点选择自己的班。")
                    .accessibilityIdentifier("import.preview.alternatives")
            } else if !review.rows.isEmpty {
                Text("只导入勾选的安排。点编辑可修改课程和上课时间。")
            }
        }
    }

    @ViewBuilder private var notices: some View {
        if !plan.warnings.isEmpty {
            Section("导入提示") {
                ForEach(plan.warnings.indices, id: \.self) { index in
                    Label(plan.warnings[index], systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                }
            }
        }
        if let recovery = plan.periodRecovery, blockReason == nil {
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
            } footer: { Text("核对新增节次的时间后，将保留当前编辑和勾选，重新预览这份课表。") }
        }
    }

    private func conflicts(_ entries: [StudentImportConflictCheck.Entry]) -> some View {
        Section {
            DisclosureGroup {
                ForEach(entries.indices, id: \.self) { index in
                    let conflict = entries[index]
                    VStack(alignment: .leading, spacing: 4) {
                        Text(conflict.title).font(.callout)
                        Text(conflict.detail).font(.footnote).foregroundStyle(DesignSystem.inkNote)
                    }
                    .accessibilityElement(children: .combine)
                }
            } label: {
                Label("时间重叠 \(entries.count) 处", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.medium))
            }
            .accessibilityIdentifier("import.preview.conflicts")
        } footer: {
            Text("已按调停课和考试时间核对。可以编辑、取消勾选，或在导入时确认保留重叠。")
        }
    }

    private var courseSections: some View {
        let overlapping = verified?.conflicts.affectedCourses ?? []
        let blocked = !canWrite
        return ForEach(review.grouped, id: \.weekday) { group in
            Section(CourseSearch.weekdayName(group.weekday)) {
                ForEach(group.rows) { row in
                    courseRow(row, conflict: row.result.map { overlapping.contains($0) } ?? false)
                        .listRowBackground(row.selected ? DesignSystem.inkCard : DesignSystem.inkCanvas)
                        .disabled(blocked)
                }
            }
        }
    }

    private func courseRow(_ row: ImportPreviewDraft.Row, conflict: Bool) -> some View {
        let course = row.result ?? row.course
        let previous = plan.previousCourse(for: course)
        let slot = course.startPeriod == course.endPeriod
            ? "第 \(course.startPeriod) 节" : "第 \(course.startPeriod)–\(course.endPeriod) 节"
        let weeks = CourseSearch.weeksText(course.weeks, totalWeeks: baseline?.totalWeeks ?? store.totalWeeks)
        let details = CourseDisplay.details([CourseDisplay.room(course.room), CourseDisplay.teacher(course.teacher)])
        let description = CourseDisplay.details([course.title, CourseSearch.weekdayName(course.weekday), slot, weeks,
                                                 row.alternative ? "备选教学班" : nil, details], separator: "，")
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Button {
                review.toggle(row.id)
                writeError = nil
            } label: {
                Label(row.selected ? "已选择" : "未选择", systemImage: row.selected ? "checkmark.circle.fill" : "circle")
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(description)
            .accessibilityAddTraits(row.selected ? [.isSelected] : [])
            .accessibilityHint(row.selected ? "取消选择" : "选择这条安排")
            .accessibilityIdentifier("import.preview.select.\(row.id)")

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 6) {
                    if !typeSize.isAccessibilitySize, store.appearance.density.showsCharacter {
                        InkBadge(symbol: .course(course.title), size: 22)
                    }
                    Text(course.title).font(.body.weight(.semibold)).foregroundStyle(DesignSystem.inkTitle)
                }
                Text("\(slot) · \(weeks)").font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(DesignSystem.inkNote) }
                courseStatus(row, previous: previous, conflict: conflict)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                editing = row
            } label: {
                Text("编辑").font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑\(description)")
            .accessibilityIdentifier("import.preview.edit.\(row.id)")
        }
        .foregroundStyle(DesignSystem.inkTitle)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func courseStatus(_ row: ImportPreviewDraft.Row, previous: ParsedCourse?, conflict: Bool) -> some View {
        let alternative = row.alternative ? "备选班" : nil
        let edited = row.course != row.original ? "已编辑" : nil
        let recovered = row.recovered ? "已补回" : nil
        if let course = row.result {
            let changed = previous.map { $0.room != course.room || $0.teacher != course.teacher } ?? false
            let covered = plan.coveredWeeks[course]
            let status = previous == nil ? (covered == nil ? "新增" : "补充周次") : (changed ? "更新" : "无变化")
            Text(CourseDisplay.details([alternative, status, edited, recovered]))
                .font(.caption.weight(.medium)).foregroundStyle(DesignSystem.inkNote)
            if let covered {
                let totalWeeks = baseline?.totalWeeks ?? store.totalWeeks
                let before = CourseSearch.weeksText(covered, totalWeeks: totalWeeks)
                let added = CourseSearch.weeksText(course.weeks, totalWeeks: totalWeeks)
                Text("保留 \(before)，仅新增 \(added)").font(.footnote.weight(.semibold))
            }
            if let previous, changed {
                if previous.teacher != course.teacher {
                    difference("教师", from: previous.teacher, to: course.teacher)
                }
                if previous.room != course.room {
                    difference("地点", from: previous.room, to: course.room)
                }
            }
            if conflict {
                Label("时间重叠", systemImage: "exclamationmark.triangle").font(.footnote.weight(.medium))
            }
        } else if row.selected {
            Label(review.problem(for: row), systemImage: "exclamationmark.circle")
                .font(.footnote.weight(.semibold))
        } else {
            Text(CourseDisplay.details([alternative, edited, recovered, "未选择"]))
                .font(.caption).foregroundStyle(DesignSystem.inkNote)
        }
    }

    private func difference(_ name: String, from old: String, to new: String) -> some View {
        let before = old.isEmpty ? "未注明" : old
        let after = new.isEmpty ? "未注明" : new
        return Text("\(name)  \(before) → \(after)")
            .font(.footnote.weight(.semibold))
            .accessibilityLabel("\(name)从\(before)改为\(after)")
    }

    private var confirmationTitle: String {
        if plan.periodRecovery != nil { return "仅导入已列出的安排？" }
        if plan.updatedCount > 0 { return "更新已有安排并导入？" }
        if confirmation?.conflicts.entries.isEmpty == false { return "保留时间重叠并导入？" }
        if !plan.coveredWeeks.isEmpty { return "补充上课周次并导入？" }
        return "确认补齐后的安排？"
    }

    private var approvalTitle: String {
        if plan.periodRecovery != nil { return "仅导入 \(plan.courses.count) 条" }
        if confirmation?.conflicts.entries.isEmpty == false { return "保留重叠并导入" }
        if plan.updatedCount == 0, !plan.coveredWeeks.isEmpty { return "补充周次并导入" }
        return plan.updatedCount > 0 ? "确认更新并导入" : "导入 \(plan.courses.count) 条"
    }

    private func confirmationMessage(_ checked: CheckedImport) -> String {
        let request = checked.plan
        var parts = ["「\(targetName)」将新增 \(request.addedCount) 条，更新 \(request.updatedCount) 条，另有 \(request.unchangedCount) 条无变化。"]
        if request.updatedCount > 0 { parts.append("已有安排中的教师或地点将按预览更新。") }
        if !request.coveredWeeks.isEmpty {
            parts.append("其中 \(request.coveredWeeks.count) 条仅补充缺少的周次，保留原有周次、待办和调停课记录。")
        }
        let entries = checked.conflicts.entries
        if !entries.isEmpty {
            parts.append("导入后会保留 \(entries.count) 处时间重叠。")
            for entry in entries.prefix(2) { parts.append("\(entry.title)\n\(entry.detail)") }
            if entries.count > 2 { parts.append("还有 \(entries.count - 2) 处，可返回预览查看。") }
        }
        if request.periodRecovery != nil { parts.append("超出当前作息的课程会被跳过。你也可以先补齐节次。") }
        return parts.joined(separator: "\n")
    }

    private func requestImport() {
        guard let verified else { return }
        if plan.updatedCount > 0 || !verified.conflicts.entries.isEmpty || !plan.coveredWeeks.isEmpty
            || plan.periodRecovery != nil || review.recoveredCount > 0 {
            confirmation = verified
        } else {
            confirm(verified)
        }
    }

    private func confirm(_ request: CheckedImport) {
        guard canWrite else { return }
        guard let verified, request.revision == verified.revision, request.plan == plan,
              request.conflicts == verified.conflicts, request.plan.basis == store.makeImportPlan(.empty).basis else {
            previewChanged = true
            return
        }
        if !onConfirm(request.plan) { writeError = store.errorMessage ?? "导入未完成，请核对当前学期后重试。" }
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
                if let blockReason { Text(blockReason) }
                else if let writeError { Text(writeError) }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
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
        guard canSavePeriods, let term = baseline, let termID = plan.targetTermID else { return }
        guard plan.basis == store.makeImportPlan(.empty).basis else { previewChanged = true; return }
        guard store.applyAcademicSettings(termID: termID, name: term.name, start: term.startDate,
                                          weeks: term.totalWeeks, periods: draft) else {
            writeError = store.errorMessage ?? "作息未保存，请核对节次时间。"
            return
        }
        baseline = currentTerm
        review.extendPeriods(to: draft.count)
        if plan.basis != store.makeImportPlan(.empty).basis { previewChanged = true }
        writeError = nil
        editingPeriods = false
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
                    if archive.semesters.contains(where: { $0.role == .teacher }) {
                        LabeledContent("备课记录", value: "\(archive.teachingRecordCount) 条")
                    }
                    LabeledContent("纪念事件", value: "\(archive.milestones.count) 条")
                }
                Section("学期") {
                    ForEach(archive.semesters, id: \.id) { term in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(term.displayName)
                            Text(term.restoreSummary)
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button("恢复这份备份", role: .destructive) { confirming = true }
                } footer: {
                    Text("恢复会替换「我上课」和「我授课」的全部学期及纪念事件。恢复前会保留本机副本。")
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
                let localRecords = store.termContents.values.reduce(0) { $0 + $1.teachingRecords.count }
                Text("将用备份中的 \(archive.semesters.count) 个学期替换本机两个身份下的全部 \(store.termContents.count) 个学期。现有的 \(localRecords) 条备课记录和 \(store.milestones.count) 个纪念事件也会被替换。")
            }
        }
    }
}

struct AcademicChangesView: View {
    let refresh: AcademicRefreshService
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: Set<AcademicRefreshChange> = []
    @State private var selectedSource: Source?
    @State private var confirmation: Confirmation?
    @State private var feedback: String?
    @State private var batch = ReviewBatch()

    private struct ReviewBatch {
        var rows: [AcademicRefreshChange] = []
        var moves: [AcademicRoomChange] = []
        var validUntil: Date?
    }

    // Even a successful refresh with identical rows invalidates a previous selection.
    // Keep only the comparison inputs here, never the school's login session.
    private struct Source: Equatable {
        let id: UUID
        let checkedAt: Date
        let baseline: Set<ParsedCourse>
        let review: AcademicReviewState?
        let latest: Set<ParsedCourse>
        let termID: String?
        let activeID: String
        let local: PreviewStore.TermContent?
        let needsLogin: Bool
        let needsReconnect: Bool
        let pending: Bool
        let expires: Date
        let cloudConflict: Bool
        let warning: String?
    }

    private struct Confirmation: Identifiable {
        enum Action { case apply(AcademicEdit), ignore([AcademicRoomChange]), undo(AcademicReceipt) }
        let id = UUID()
        let source: Source
        let action: Action
        let changes: [AcademicRefreshChange]

        var moves: [AcademicRoomChange] {
            switch action {
            case .apply(let edit): edit.receipt.roomChanges
            case .ignore(let preview): preview
            case .undo: []
            }
        }

        var removals: Int {
            guard moves.isEmpty else { return 0 }
            return changes.filter { $0.after == nil && source.review?.isIgnoredWithdrawal($0) != true }.count
        }

        var onlyWithdrawals: Bool {
            !changes.isEmpty && changes.allSatisfy { source.review?.isIgnoredWithdrawal($0) == true }
        }

        var title: String {
            switch action {
            case .apply: moves.isEmpty ? "确认课表变更" : "确认更换教室"
            case .ignore: onlyWithdrawals ? "已核对这些安排？" : "忽略所选变更？"
            case .undo: "撤销上次更新？"
            }
        }

        var buttonTitle: String {
            switch action {
            case .apply(let edit):
                if !moves.isEmpty { return "更新 \(moves.count) 个课次的教室" }
                if removals > 0 { return "应用并移除 \(removals) 条安排" }
                return edit.conflicts.isEmpty ? "应用 \(changes.count) 条变更" : "保留重叠并应用"
            case .ignore:
                if !moves.isEmpty { return "忽略本次换教室" }
                return onlyWithdrawals ? "标为已核对" : "忽略这 \(changes.count) 条"
            case .undo: return "撤销上次更新"
            }
        }

        var destructive: Bool {
            if case .apply = action { return removals > 0 }
            return false
        }
    }

    private var source: Source? {
        guard let connection = refresh.connection else { return nil }
        return Source(id: connection.id, checkedAt: connection.checkedAt, baseline: connection.baseline, review: connection.review,
                      latest: connection.latest, termID: connection.termID, activeID: store.activeTermID,
                      local: connection.termID.flatMap { store.termContents[$0] },
                      needsLogin: connection.needsLogin, needsReconnect: refresh.requiresReconnect(connection),
                      pending: connection.pending != nil, expires: connection.expires,
                      cloudConflict: store.pendingCloudConflict != nil,
                      warning: connection.warning)
    }

    /// Resolve a split timetable only when its inputs change. Tapping a check
    /// mark, expanding history or drawing a list row must not rerun the plan.
    private func reloadBatch() {
        if !selection.isEmpty || confirmation != nil { invalidate() }
        guard let connection = refresh.connection, !refresh.requiresReconnect(connection) else {
            batch = ReviewBatch()
            return
        }
        let rows = connection.orderedChanges(in: store)
        guard !rows.isEmpty, let state = connection.review,
              let edit = store.confirmedRoomEdit(connection: connection, previous: state, changes: rows),
              let first = edit.receipt.roomChanges.first,
              let course = edit.before.courses.first(where: { $0.id == first.courseID }),
              let start = ScheduleRules.date(day: first.day, time: course.startTime) else {
            batch = ReviewBatch(rows: rows)
            return
        }
        batch = ReviewBatch(rows: rows, moves: edit.receipt.roomChanges, validUntil: min(start, connection.expires))
    }

    var body: some View {
        NavigationStack {
            List {
                if let connection = refresh.connection {
                    sourceSection(connection)
                    if let receipt = refresh.receipt(in: store) { lastUpdate(receipt) }
                    if !batch.moves.isEmpty {
                        roomGroup
                    } else if !batch.rows.isEmpty {
                        changeList(batch.rows)
                    } else if refresh.requiresReconnect(connection) {
                        Text("绑定的学期已变化，请返回导入页核对并重新连接。")
                    } else if connection.warning == nil && !connection.needsLogin && !refresh.busy {
                        Label("本次检查没有待核对的变更", systemImage: "checkmark.circle")
                    }
                } else {
                    Text("教务连接已关闭。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .navigationTitle("教务课表变更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
            .onChange(of: source, initial: true) { _, _ in reloadBatch() }
            .onChange(of: store.clockDate) { _, now in
                if let deadline = batch.validUntil, now >= deadline { reloadBatch() }
            }
            .sheet(item: $confirmation) { request in review(request) }
        }
        .tint(DesignSystem.accent)
    }

    private func sourceSection(_ connection: AcademicRefreshService.Connection) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                if !batch.rows.isEmpty && !connection.needsLogin {
                    FirstUseNote(.changes, "先对照学校和本机的安排。忽略会保留本机课程，同一条变化不会再提醒。")
                }
                Text(connection.school).font(.headline)
                Text(connection.termID.flatMap { store.termContents[$0]?.name } ?? connection.term)
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
            }
            LabeledContent("最近成功检查") { Text(connection.checkedAt, format: .dateTime.month().day().hour().minute()) }
            LabeledContent("更新方式", value: modeName(connection.mode))
            if refresh.busy { ProgressView("正在核对教务课表…") }
            if connection.needsLogin {
                Label(connection.warning ?? "登录已失效。以下是上次的检查结果，请返回导入页重新登录。", systemImage: "person.badge.key")
                    .font(.subheadline)
            } else if let warning = connection.warning {
                Label(warning, systemImage: "exclamationmark.triangle").font(.subheadline)
            }
            if store.pendingCloudConflict != nil {
                Label("请先到「数据与同步」核对 iCloud 课表，再处理教务变更。", systemImage: "icloud")
                    .font(.subheadline)
            }
            if let message = refresh.message, message != connection.warning, message != feedback {
                Text(message).font(.footnote).foregroundStyle(DesignSystem.inkNote)
            }
        } header: { Text("教务来源") }
    }

    private func modeName(_ mode: AcademicCheckMode) -> String {
        switch mode {
        case .importOnly: "仅本次导入"
        case .review: "变更由我确认"
        case .classrooms: "仅自动更新教室"
        }
    }

    private var reviewBlocked: Bool {
        refresh.busy || store.storageReadOnly || store.pendingCloudConflict != nil
            || refresh.connection?.needsLogin != false || refresh.connection?.pending != nil
    }

    private var roomGroup: some View {
        let picked = !selection.isEmpty
        return Section {
            Button {
                guard let current = source else { return }
                selection = picked ? [] : Set(batch.rows)
                selectedSource = picked ? nil : current
                feedback = nil
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                        .font(.title3).accessibilityHidden(true)
                    Text(batch.moves.count == 1 ? "更新这次上课的教室" : "同时更新 \(batch.moves.count) 个课次的教室")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .listRowBackground(picked ? DesignSystem.inkSelected : DesignSystem.inkCard)
            .accessibilityAddTraits(picked ? [.isSelected] : [])
            .accessibilityHint(picked ? "取消选择" : "选择本次教室调整")
            .accessibilityIdentifier("academic.review.change.0")
            .disabled(reviewBlocked)
            roomRows(batch.moves, term: source?.local)
        } header: {
            Text("待核对 · 仅换教室")
        } footer: {
            Text("保留原课程、时间和待办，已开课的记录不变。")
        }
    }

    private func changeList(_ rows: [AcademicRefreshChange]) -> some View {
        return Section {
            ForEach(Array(rows.enumerated()), id: \.element) { index, change in
                let picked = selection.contains(change)
                Button {
                    guard let current = source else { return }
                    if let selectedSource, selectedSource != current { invalidate(); return }
                    if picked { selection.remove(change) }
                    else { selection.insert(change) }
                    selectedSource = selection.isEmpty ? nil : current
                    feedback = nil
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(picked ? DesignSystem.inkTitle : DesignSystem.inkNote)
                            .accessibilityHidden(true)
                        changeRow(change, includeLocal: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .listRowBackground(picked ? DesignSystem.inkSelected : DesignSystem.inkCard)
                .accessibilityAddTraits(picked ? [.isSelected] : [])
                .accessibilityHint(picked ? "取消选择" : "选择这条变更")
                .accessibilityIdentifier("academic.review.change.\(index)")
                .disabled(reviewBlocked)
            }
        } header: {
            Text("待核对 \(rows.count) 条 · 已选 \(selection.count) 条")
        } footer: {
            Text("只处理选中的安排。教务页面没显示的课程，请先核实学校是否停课。")
        }
    }

    @ViewBuilder private var actionBar: some View {
        if feedback != nil || !selection.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let feedback {
                    HStack {
                        Text(feedback).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("知道了") { self.feedback = nil }
                            .font(.subheadline).frame(minHeight: 44)
                    }
                }
                if !selection.isEmpty {
                    let onlyWithdrawals = selection.allSatisfy { selectedSource?.review?.isIgnoredWithdrawal($0) == true }
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        Button { prepare(ignore: true) } label: {
                            Text(onlyWithdrawals ? "标为已核对" : "忽略所选")
                                .frame(minWidth: 78, minHeight: 44).contentShape(.rect)
                        }
                        .accessibilityIdentifier("academic.review.ignore")
                        if !onlyWithdrawals {
                            Button { prepare(ignore: false) } label: {
                                Text(batch.moves.isEmpty ? "核对并应用 \(selection.count) 条" : "核对 \(batch.moves.count) 个课次")
                                    .font(.headline).multilineTextAlignment(.center)
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .foregroundStyle(DesignSystem.inkCanvas)
                                    .background(DesignSystem.inkTitle, in: Capsule())
                            }
                            .accessibilityIdentifier("academic.review.apply")
                        }
                    }
                    .disabled(reviewBlocked)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            .background(.regularMaterial)
        }
    }

    private func lastUpdate(_ receipt: AcademicReceipt) -> some View {
        Section {
            DisclosureGroup {
                history(receipt)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(updateTitle(receipt))
                        .font(.headline)
                    Text("\(receipt.school) · \(receipt.date, format: .dateTime.month().day().hour().minute())")
                        .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                }
            }
            if refresh.canUndo(in: store) {
                Button("撤销上次更新", systemImage: "arrow.uturn.backward") {
                    guard let source else { return }
                    feedback = nil
                    confirmation = Confirmation(source: source, action: .undo(receipt), changes: [])
                }
                .disabled(refresh.busy || store.storageReadOnly || store.pendingCloudConflict != nil)
                .accessibilityIdentifier("academic.review.undo")
            }
        } header: { Text("上次写入课表") }
    }

    private func updateTitle(_ receipt: AcademicReceipt) -> String {
        guard !receipt.roomChanges.isEmpty else { return "已应用 \(receipt.changes.count) 条变更" }
        let prefix = receipt.automatic ? "已自动更新教室" : "已确认换教室"
        return "\(prefix) · \(receipt.roomChanges.count) 个课次"
    }

    private func roomRows(_ moves: [AcademicRoomChange], term: PreviewStore.TermContent?) -> some View {
        let times = Dictionary((term?.courses ?? []).map { ($0.id, $0.startTime) },
                               uniquingKeysWith: { first, _ in first })
        return ForEach(moves.indices, id: \.self) { index in
            let change = moves[index]
            VStack(alignment: .leading, spacing: 5) {
                Text(change.title).font(.headline)
                Text("第 \(change.week) 周 · \(ScheduleRules.lessonDay(change.day)) \(times[change.courseID] ?? "")")
                    .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                Text("\(change.from) → \(change.to)").font(.subheadline.weight(.medium))
                    .accessibilityLabel("从\(change.from)换到\(change.to)")
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func history(_ receipt: AcademicReceipt) -> some View {
        if !receipt.roomChanges.isEmpty {
            roomRows(receipt.roomChanges, term: receipt.before)
        } else {
            let rows = localHistory(receipt)
            ForEach(rows.indices, id: \.self) { index in changeRow(rows[index], includeLocal: false) }
        }
    }

    /// After an ignored A → B and an accepted B → C, undo restores A, not B.
    /// Derive both sides of the receipt from the saved local course IDs.
    private func localHistory(_ receipt: AcademicReceipt) -> [AcademicRefreshChange] {
        let before = Dictionary(receipt.before.courses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(receipt.after.courses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = receipt.after.courses.map(\.id) + receipt.before.courses.filter { after[$0.id] == nil }.map(\.id)
        return ids.compactMap { id in
            let old = before[id].map { PreviewStore.parsedCourse($0) }
            let current = after[id].map { PreviewStore.parsedCourse($0) }
            guard old != current else { return nil }
            return AcademicRefreshChange(before: old, after: current)
        }
    }

    private func review(_ request: Confirmation) -> some View {
        NavigationStack {
            List {
                Section {
                    Text(request.source.local?.name ?? "当前学期").font(.headline)
                    if case .apply = request.action, let warning = request.source.warning {
                        Label(warning, systemImage: "exclamationmark.triangle")
                    }
                    switch request.action {
                    case .apply(let edit):
                        if !request.moves.isEmpty {
                            Text("只改下列课次的教室。原课程、时间、待办和已开课的记录都会保留。")
                        }
                        if request.removals > 0 {
                            Label("将从本机课表移除 \(request.removals) 条安排。确认学校已停课或删除安排后再继续。",
                                  systemImage: "exclamationmark.triangle")
                        }
                        if !edit.conflicts.isEmpty {
                            ScheduleConflictWarning(conflicts: edit.conflicts)
                        }
                        Text("已开启的课程提醒会随课表更新。")
                    case .ignore:
                        if request.onlyWithdrawals {
                            Text("上次没有添加这些安排。这次只更新核对记录，保留本机课表。")
                        } else {
                            Text("保留本机安排，这一版教务变更将从待核对列表移除。之后有新变化时会再次列出。")
                        }
                        if refresh.canUndo(in: store) { Text("确认后将无法再撤销上次更新。") }
                    case .undo:
                        Text("下列安排会一起恢复到更新前的状态。")
                    }
                }
                if case .undo(let receipt) = request.action {
                    Section("将撤销的更新") { history(receipt) }
                } else if !request.moves.isEmpty {
                    Section("本次换教室 · \(request.moves.count) 个课次") {
                        roomRows(request.moves, term: request.source.local)
                    }
                } else {
                    Section("所选变更") {
                        ForEach(request.changes) { change in changeRow(change, includeLocal: true) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { confirmation = nil } }
            }
            .safeAreaInset(edge: .bottom) {
                Button(role: request.destructive ? .destructive : nil) {
                    commit(request)
                } label: {
                    Text(request.buttonTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(refresh.busy || store.storageReadOnly || source != request.source)
                .accessibilityIdentifier("academic.review.confirm")
                .padding(.vertical, 8)
                .background(.regularMaterial)
            }
        }
    }

    private func prepare(ignore: Bool) {
        guard let source, selectedSource == source, !reviewBlocked else { invalidate(); return }
        if let deadline = batch.validUntil, Date() >= deadline { reloadBatch(); return }
        let chosen = batch.rows.filter { selection.contains($0) }
        guard chosen.count == selection.count, !chosen.isEmpty,
              refresh.canReview(id: source.id, latest: source.latest, changes: chosen) else { invalidate(); return }
        do {
            let action: Confirmation.Action
            if ignore {
                action = .ignore(batch.moves)
            } else {
                let edit = try refresh.prepare(chosen, in: store)
                guard batch.moves.isEmpty || edit.receipt.roomChanges == batch.moves else { reloadBatch(); return }
                action = .apply(edit)
            }
            feedback = nil
            confirmation = Confirmation(source: source, action: action, changes: chosen)
        } catch { feedback = error.localizedDescription }
    }

    private func commit(_ request: Confirmation) {
        guard confirmation?.id == request.id, source == request.source, !refresh.busy, !store.storageReadOnly else {
            invalidate()
            return
        }
        if !request.moves.isEmpty, let deadline = batch.validUntil, Date() >= deadline { reloadBatch(); return }
        confirmation = nil
        let saved: Bool
        let success: String
        switch request.action {
        case .apply(let edit):
            saved = refresh.apply(edit, in: store)
            success = request.moves.isEmpty ? "已应用 \(request.changes.count) 条变更。" : "已更新 \(request.moves.count) 个课次的教室。"
        case .ignore:
            saved = refresh.markReviewed(id: request.source.id, latest: request.source.latest, changes: request.changes)
            if !request.moves.isEmpty { success = "已忽略本次教室调整，本机课表保持原样。" }
            else if request.onlyWithdrawals { success = "已核对，本机课表保持原样。" }
            else { success = "已忽略 \(request.changes.count) 条变更，本机课表保持原样。" }
        case .undo(let receipt):
            guard refresh.receipt(in: store)?.id == receipt.id, refresh.canUndo(in: store) else {
                invalidate()
                return
            }
            saved = refresh.undo(in: store)
            success = "已恢复上次更新前的课表。"
        }
        selection.removeAll()
        selectedSource = nil
        feedback = saved ? success : (refresh.message ?? "课表已变化，请重新核对。")
    }

    private func invalidate() {
        selection.removeAll()
        selectedSource = nil
        confirmation = nil
        feedback = "教务结果或本机课表已变化，请重新选择。"
    }

    private func changeRow(_ change: AcademicRefreshChange, includeLocal: Bool) -> some View {
        let local = includeLocal ? refresh.localCourse(for: change, store: store) : nil
        let title = change.after?.title ?? change.before?.title ?? "课程"
        let isNew = change.before == nil
        return VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline).foregroundStyle(DesignSystem.inkTitle)
            if includeLocal, let before = change.before {
                if refresh.connection?.review?.wasIgnoredAddition(before) == true {
                    if change.after == nil {
                        Label("上次未添加，只需核对，本机课程会保留。", systemImage: "checkmark.circle").font(.footnote)
                    } else {
                        Label("上次未添加，应用后会新增这门课。", systemImage: "plus.circle").font(.footnote)
                    }
                } else if let local {
                    if !sameValue(local, before) { summary(local, title: title, label: "本机", emphasized: true) }
                } else {
                    Label("无法确认本机对应的课程", systemImage: "questionmark.circle").font(.footnote)
                }
            }
            if let before = change.before, let after = change.after,
               roomOnly(before, after) {
                Text(CourseDisplay.details([lessonTime(after), CourseDisplay.teacher(after.teacher)]))
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                let previous = CourseDisplay.room(before.room) ?? "未注明"
                let current = CourseDisplay.room(after.room) ?? "未注明"
                let label = includeLocal ? "教务记录" : "本机教室"
                Text("\(label)  \(previous) → \(current)").font(.subheadline.weight(.semibold))
                    .accessibilityLabel("\(label)从\(previous)变为\(current)")
            } else {
                if let before = change.before { summary(before, title: title, label: includeLocal ? "上次教务" : "更新前") }
                if let after = change.after {
                    let label = includeLocal ? (isNew ? "教务新增" : "本次教务") : (isNew ? "新增" : "更新后")
                    summary(after, title: title, label: label, emphasized: true)
                } else {
                    Label(includeLocal ? "本次教务页面未列出" : "本机已移除此安排",
                          systemImage: "minus.circle")
                        .font(.footnote.weight(.medium))
                }
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func sameValue(_ lhs: ParsedCourse, _ rhs: ParsedCourse) -> Bool {
        var first = lhs, second = rhs
        let allWeeks = Set(1...min(53, max(1, refresh.connection?.totalWeeks ?? 1)))
        if first.weeks.isEmpty { first.weeks = allWeeks }
        if second.weeks.isEmpty { second.weeks = allWeeks }
        return first == second
    }

    private func roomOnly(_ before: ParsedCourse, _ after: ParsedCourse) -> Bool {
        guard CourseDisplay.room(before.room) != CourseDisplay.room(after.room) else { return false }
        var copy = before
        copy.room = after.room
        return sameValue(copy, after)
    }

    private func lessonTime(_ course: ParsedCourse) -> String {
        let weeks = CourseSearch.weeksText(course.weeks, totalWeeks: refresh.connection?.totalWeeks ?? 53)
        let slot = course.startPeriod == course.endPeriod ? "第 \(course.startPeriod) 节" : "第 \(course.startPeriod)–\(course.endPeriod) 节"
        return "\(CourseSearch.weekdayName(course.weekday)) \(slot) · \(weeks)"
    }

    private func summary(_ course: ParsedCourse, title: String, label: String, emphasized: Bool = false) -> some View {
        let room = CourseDisplay.room(course.room) ?? "教室未注明"
        let details = CourseDisplay.details([course.title == title ? nil : course.title, room, CourseDisplay.teacher(course.teacher)])
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(label) · \(lessonTime(course))")
            Text(details).fontWeight(emphasized ? .semibold : .regular)
        }
        .font(.subheadline)
        .foregroundStyle(emphasized ? DesignSystem.inkTitle : DesignSystem.inkNote)
    }
}
