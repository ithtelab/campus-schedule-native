import SwiftUI
import UniformTypeIdentifiers

/// An independent entry for personal teaching timetables. This screen never
/// opens a school website and cannot replace a student's linked schedule.
struct TeachingImportView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var termID = ""
    @State private var text = ""
    @State private var pickingFile = false
    @State private var fileURL: URL?
    @State private var replacement: String?
    @State private var request: Request?
    @State private var plan: TeachingImportPlan?
    @State private var recovery: Recovery?
    @State private var editingCalendar = false
    @State private var issue: TeachingImport.Issue?
    @State private var confirmingConflict = false
    @State private var format = TemplateFormat.csv
    @State private var exporting = false
    @State private var shareFile: URL?
    @FocusState private var editing: Bool
    let onSaved: (() -> Void)?

    init(onSaved: (() -> Void)? = nil) { self.onSaved = onSaved }

    private struct Request {
        let id = UUID()
        let term: PreviewStore.TermContent
        let source: String
    }

    private struct Recovery {
        let request: Request
        let bounds: TeachingImport.Recovery
        let proposed: [DemoPeriod]?
    }

    private var term: PreviewStore.TermContent? { store.termContents[termID] }
    private var busy: Bool { request != nil || fileURL != nil }
    private var blockReason: String? {
        if store.storageReadOnly { return "本机数据已受保护，请到「数据与同步」中恢复。" }
        if store.pendingCloudConflict != nil { return "请先到「数据与同步」核对本机和 iCloud 中的课表。" }
        guard store.activeTermID == termID, let term, term.role == .teacher else {
            return "当前授课学期已变化，请退出后重新打开导入。"
        }
        if let plan, plan.before != term { return "课表已有变化，请返回重新预览。" }
        return nil
    }
    private var changed: Bool { blockReason != nil }

    var body: some View {
        NavigationStack {
            Form {
                if !termID.isEmpty, let blockReason {
                    Section {
                        Label(blockReason, systemImage: "exclamationmark.triangle")
                    }
                } else if let issue {
                    Section {
                        Label(issue.localizedDescription, systemImage: "exclamationmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("teacher.import.issue")
                        if let number = issue.line, let source = inputLine(number) {
                            Text(verbatim: source)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("teacher.import.issue.source")
                        }
                        if let recovery, recovery.request.term == term, recovery.request.source == text {
                            calendarAction(recovery)
                        }
                    }
                }
                if let plan { preview(plan) } else { entry }
            }
            .id(plan != nil)
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(plan == nil ? "导入授课表" : "核对授课安排")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!text.isEmpty || busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if plan != nil {
                        Button("返回") { plan = nil; issue = nil }
                            .accessibilityIdentifier("teacher.import.back")
                    } else {
                        Button("取消") { dismiss() }
                            .accessibilityIdentifier("teacher.import.cancel")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let plan {
                        Button(plan.changes.isEmpty ? "完成" : "确认导入") {
                            if plan.changes.isEmpty { dismiss() }
                            else if !plan.conflicts.isEmpty { confirmingConflict = true }
                            else { apply(plan) }
                        }
                        .disabled(changed)
                        .accessibilityIdentifier("teacher.import.confirm")
                    } else {
                        Button("预览") { beginPreview() }
                            .disabled(changed || text.isEmpty || busy)
                            .accessibilityIdentifier("teacher.import.preview")
                    }
                }
            }
            // Keep dismissal in the sheet's safe area. On iOS 27 the keyboard
            // accessory toolbar can receive an invalid width as focus changes.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if editing && plan == nil {
                    Button {
                        editing = false
                    } label: {
                        Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("teacher.import.dismissKeyboard")
                    .padding(.horizontal)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(.bar)
                }
            }
            .confirmationDialog("有安排时间重叠，仍要保留吗？", isPresented: $confirmingConflict,
                                titleVisibility: .visible) {
                if let plan {
                    Button("保留冲突并导入") { apply(plan) }
                        .accessibilityIdentifier("teacher.import.keepConflicts")
                }
                Button("返回核对", role: .cancel) {}
            }
            .onAppear { if termID.isEmpty { termID = store.activeTermID } }
            .task(id: request?.id) { if let request { await prepare(request) } }
            .task(id: fileURL) { if let fileURL { await loadFile(fileURL) } }
            .task(id: format) { shareFile = try? format.shareURL() }
            .sheet(isPresented: $editingCalendar, onDismiss: resumeAfterCalendar) {
                if let recovery {
                    if let proposed = recovery.proposed {
                        TeachingImportCalendarView(termID: termID, original: recovery.request.term,
                                                   minimumWeeks: recovery.bounds.totalWeeks, periods: proposed)
                    } else {
                        AcademicSettingsView()
                    }
                }
            }
            .fileImporter(isPresented: $pickingFile, allowedContentTypes: TemplateFormat.allowedTypes) { result in
                switch result {
                case .success(let url): fileURL = url
                case .failure(let error): reportFileError(error)
                }
            }
            .fileExporter(isPresented: $exporting, document: TemplateDocument(data: format.data),
                          contentType: format.type, defaultFilename: format.filename) { result in
                if case .failure(let error) = result { reportFileError(error) }
            }
        }
    }

    @ViewBuilder private var entry: some View {
        Section {
            Button("选择表格文件", systemImage: "doc.badge.plus") {
                editing = false
                pickingFile = true
            }
            .accessibilityIdentifier("teacher.import.file")
            .disabled(busy || changed)
            .confirmationDialog("用文件内容替换当前输入？", isPresented: Binding(
                get: { replacement != nil }, set: { if !$0 { replacement = nil } }
            ), titleVisibility: .visible, presenting: replacement) { content in
                Button("替换输入", role: .destructive) { text = content }
                Button("保留当前输入", role: .cancel) {}
            } message: { _ in
                Text("仅替换下面输入框里的文字，已有课程不会改变。")
            }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("也可以从表格复制整行，粘贴到这里。")
                        .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.top, 8)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                TextEditor(text: $text)
                    .font(.body)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: typeSize.isAccessibilitySize ? 190 : 120)
                    .focused($editing)
                    .disabled(changed || busy)
                    .accessibilityLabel("粘贴授课表")
                    .accessibilityIdentifier("teacher.import.text")
                    .onChange(of: text) { _, _ in issue = nil; recovery = nil }
            }
            if busy { ProgressView(fileURL == nil ? "正在核对授课安排" : "正在读取文件") }
        } header: {
            Text(term?.name ?? "授课学期")
        } footer: {
            if let term {
                Text("共 \(term.totalWeeks) 周，每天 \(term.periods.count) 节。确认后才会新增课程或补齐周次，原有备课记录、待办和调停课会保留。")
            }
        }

        Section {
            Picker("模板格式", selection: $format) {
                ForEach(TemplateFormat.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .pickerStyle(.segmented)
            Button("保存空白模板", systemImage: "square.and.arrow.down") {
                editing = false
                exporting = true
            }
            .accessibilityIdentifier("teacher.import.template")
            if let shareFile, shareFile.lastPathComponent == format.filename {
                ShareLink(item: shareFile) { Label("分享模板", systemImage: "square.and.arrow.up") }
                    .accessibilityIdentifier("teacher.import.share")
            }
        } header: { Text("授课模板") }

        Section {
            DisclosureGroup("怎样填写") {
                Text("每行填一次授课安排，依次为课程名称、教学班、星期、开始节、结束节、周次、地点。校区和教学任务编号可选。")
                Text("合班请将多个班名用 / 分隔。星期用周一至周日或 1 至 7，节次用数字。")
                Text("周次可填每周、单周、双周、1-16、1-16周（单）或 1、3、5。CSV 里含英文逗号的单元格请用英文双引号括起。")
                Text("数字教室可用英文双引号标明，例如 \"3\"。给已有安排补周次时，请填上原有周次和新增周次。")
            }
            .accessibilityIdentifier("teacher.import.instructions")
        } footer: { Text("请在表格应用里另存为 CSV 或 TSV。也可直接粘贴，不必包含表头。") }
    }

    @ViewBuilder private func calendarAction(_ recovery: Recovery) -> some View {
        Button {
            editing = false
            editingCalendar = true
        } label: {
            Label(recovery.proposed == nil ? "调整学期与作息" : "核对学期与作息", systemImage: "calendar.badge.plus")
        }
        .accessibilityIdentifier("teacher.import.extend")
        .disabled(busy || changed)
        Group {
            if recovery.proposed == nil {
                Text("当前作息排不下新增节次。请先调整上课时间，再补齐节次。保存后会用原表重新预览。")
            } else {
                Text("输入内容会保留。保存作息后会重新预览，仍需确认才会导入课程。")
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func preview(_ plan: TeachingImportPlan) -> some View {
        Section {
            LabeledContent("新增授课安排", value: "\(plan.additions.count) 条")
            if !plan.changes.extensions.isEmpty {
                LabeledContent("补齐原课程周次", value: "\(plan.changes.extensions.count) 条")
            }
            if plan.skipped > 0 { LabeledContent("跳过重复安排", value: "\(plan.skipped) 条") }
            if plan.changes.isEmpty {
                Text("这些安排已在课表中，无需再次导入。")
                    .accessibilityIdentifier("teacher.import.duplicate")
            }
        } header: { Text("我授课 · \(term?.name ?? "")") }

        if !plan.conflicts.isEmpty {
            Section {
                ForEach(plan.conflicts.prefix(3), id: \.self) { conflict in
                    conflictRow(conflict)
                }
                if plan.conflicts.count > 3 {
                    DisclosureGroup("其余 \(plan.conflicts.count - 3) 处重叠") {
                        ForEach(plan.conflicts.dropFirst(3), id: \.self) { conflict in
                            conflictRow(conflict)
                        }
                    }
                }
            } header: { Text("时间重叠 · \(plan.conflicts.count) 处") }
            footer: { Text("返回可修改时间。继续导入将保留重叠的安排。") }
        }

        if !plan.changes.extensions.isEmpty {
            Section {
                ForEach(plan.changes.extensions, id: \.index) { change in
                    VStack(alignment: .leading, spacing: 5) {
                        courseRow(change.row, index: plan.additions.count + change.index)
                        Text("原有 \(weekDescription(change.originalWeeks))")
                        Text("补入 \(weekDescription(change.addedWeeks))").fontWeight(.medium)
                            .accessibilityIdentifier("teacher.import.extension.\(change.index)")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } header: { Text("核对补入的周次") }
            footer: { Text("确认后只补入新周次，原课程的教学班、校区、任务编号、备课记录、待办和调停课会保留。") }
        }

        if !plan.additions.isEmpty {
            Section("请核对课程、教学班与地点") {
                ForEach(plan.additions.indices, id: \.self) { index in
                    courseRow(plan.additions[index], index: index)
                }
            }
        }
    }

    private func conflictRow(_ conflict: ScheduleConflict) -> some View {
        Label(conflict.summary, systemImage: "exclamationmark.triangle")
            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
    }

    private func courseRow(_ item: TeachingImportRow, index: Int) -> some View {
        let course = item.course
        let teaching = item.teaching
        let day = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"][course.weekday]
        let times = course.startPeriod == course.endPeriod
            ? "第 \(course.startPeriod) 节" : "第 \(course.startPeriod)–\(course.endPeriod) 节"
        return HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize && store.showsCharacter {
                InkBadge(symbol: .course(course.title), size: 32).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                if let line = item.line {
                    Text("第 \(line) 行").font(.caption).foregroundStyle(.secondary)
                }
                Text(course.title).font(.headline).accessibilityIdentifier("teacher.import.course.\(index)")
                Text(teaching.groupLabel).font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("teacher.import.groups.\(index)")
                if let start = term?.periods.first(where: { $0.id == course.startPeriod }),
                   let end = term?.periods.first(where: { $0.id == course.endPeriod }) {
                    Text("\(day) · \(times) · \(start.start)–\(end.end)")
                }
                Text(weekDescription(course.weeks))
                Text("地点  \(course.room)")
                if !teaching.campus.isEmpty { Text("校区  \(teaching.campus)") }
                if !teaching.taskCode.isEmpty {
                    Text("教学任务编号  \(teaching.taskCode)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private func weekDescription(_ weeks: Set<Int>) -> String {
        let ordered = weeks.sorted()
        guard let first = ordered.first, let last = ordered.last else { return "" }
        if first == last { return "第 \(first) 周" }
        if weeks.count == last - first + 1 { return "第 \(first)–\(last) 周" }
        if weeks == Set(stride(from: first, through: last, by: 2)) {
            return "第 \(first)–\(last) 周" + (first.isMultiple(of: 2) ? "（双）" : "（单）")
        }
        return ordered.map { String($0) }.joined(separator: "、") + " 周"
    }

    private func inputLine(_ number: Int) -> String? {
        guard number > 0 else { return nil }
        let lines = text.split(maxSplits: number, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard number <= lines.count else { return nil }
        let line = lines[number - 1]
        return String(line.prefix(300)) + (line.count > 300 ? "…" : "")
    }

    private func beginPreview() {
        guard !busy, !changed, let term else { return }
        editing = false
        issue = nil
        recovery = nil
        request = Request(term: term, source: text)
    }

    private func resumeAfterCalendar() {
        guard let recovery, recovery.request.source == text, !changed,
              let term, term != recovery.request.term else { return }
        // Reparse the retained text, including "每周" / "单双周", against the new bounds.
        beginPreview()
    }

    private func offerRecovery(_ bounds: TeachingImport.Recovery, for item: Request) {
        recovery = Recovery(request: item, bounds: bounds,
                            proposed: DemoPeriod.extending(item.term.periods, to: bounds.periodCount))
    }

    private func prepare(_ item: Request) async {
        let weeks = item.term.totalWeeks, count = item.term.periods.count, source = item.source
        let operation = Task.detached(priority: .userInitiated) {
            try TeachingImport.parse(source, totalWeeks: weeks, periodCount: count)
        }
        defer { if request?.id == item.id { request = nil } }
        do {
            let rows = try await withTaskCancellationHandler {
                try await operation.value
            } onCancel: { operation.cancel() }
            try Task.checkCancellation()
            guard request?.id == item.id, item.source == text, item.term == term, !changed else {
                issue = .init("授课安排或作息已经变化，请重新预览。")
                return
            }
            if !item.term.calendarConfirmed {
                issue = .init("请先核对授课学期的第一周和作息。")
                offerRecovery(.init(totalWeeks: weeks, periodCount: count), for: item)
                return
            }
            plan = try store.prepareTeachingImport(rows, termID: termID)
        } catch is CancellationError {
        } catch let problem as TeachingImport.Issue {
            guard !Task.isCancelled, request?.id == item.id, item.term == term,
                  item.source == text, !changed else { return }
            issue = problem
            if let bounds = problem.recovery { offerRecovery(bounds, for: item) }
        } catch { issue = .init(error.localizedDescription) }
    }

    private func apply(_ proposal: TeachingImportPlan) {
        guard !changed, plan != nil, !proposal.changes.isEmpty else { return }
        guard store.applyTeachingImport(proposal) else {
            issue = .init(store.errorMessage ?? "授课表未保存，请重新核对。")
            return
        }
        onSaved?()
        dismiss()
    }

    private func loadFile(_ url: URL) async {
        defer { if fileURL == url { fileURL = nil } }
        do {
            let content = try await Self.readFile(url)
            try Task.checkCancellation()
            guard fileURL == url, !changed else { return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = content
            } else if text != content {
                replacement = content
            }
        } catch is CancellationError {
        } catch { reportFileError(error) }
    }

    private nonisolated static func readFile(_ url: URL) async throws -> String {
        do {
            let data = try ScheduleFileReader.data(from: url, limit: TeachingImport.maximumBytes,
                tooLarge: "文件超过 1 MB，请按学期拆分后导入。")
            return try TeachingImport.decoded(data)
        } catch let error as AcademicEditFailure {
            throw TeachingImport.Issue(error.localizedDescription)
        }
    }

    private func reportFileError(_ error: any Error) {
        if let error = error as? CocoaError, error.code == .userCancelled { return }
        recovery = nil
        issue = (error as? TeachingImport.Issue) ?? .init("无法打开或保存文件，请检查访问权限和文件格式。")
    }
}

/// Only the calendar is saved from this sheet. Returning to the import always
/// rebuilds the preview from the original source before asking to add courses.
private struct TeachingImportCalendarView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let termID: String
    let original: PreviewStore.TermContent
    let minimumWeeks: Int
    @State private var weeks: Int
    @State private var start: Date
    @State private var periods: [DemoPeriod]
    @State private var saveError: String?

    init(termID: String, original: PreviewStore.TermContent, minimumWeeks: Int, periods: [DemoPeriod]) {
        self.termID = termID
        self.original = original
        self.minimumWeeks = minimumWeeks
        _weeks = State(initialValue: minimumWeeks)
        _start = State(initialValue: original.startDate)
        _periods = State(initialValue: periods)
    }

    private var current: Bool {
        !store.storageReadOnly && store.pendingCloudConflict == nil && store.activeTermID == termID
            && store.termContents[termID] == original && original.role == .teacher
    }

    private var newCalendar: Bool {
        !original.calendarConfirmed && original.courses.isEmpty && original.exceptions.isEmpty
            && original.exams.isEmpty && original.courseTasks.isEmpty
    }

    private var firstEditable: Int { newCalendar ? 0 : original.periods.count }
    private var isMonday: Bool { ScheduleRules.calendar.component(.weekday, from: start) == 2 }
    private var canSave: Bool {
        current && isMonday && weeks >= minimumWeeks && weeks >= original.totalWeeks
            && (newCalendar || (start == original.startDate && periods.starts(with: original.periods)))
            && periods.indices.allSatisfy { PeriodTimeRow.error(at: $0, in: periods) == nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if newCalendar {
                        DatePicker("第一周周一", selection: $start, displayedComponents: .date)
                        if !isMonday {
                            Button("改为所选周的周一") {
                                let calendar = ScheduleRules.calendar
                                let offset = (calendar.component(.weekday, from: start) + 5) % 7
                                start = calendar.date(byAdding: .day, value: -offset, to: start) ?? start
                            }
                        }
                    }
                    if minimumWeeks > original.totalWeeks || newCalendar {
                        Stepper("共 \(weeks) 个教学周", value: $weeks, in: minimumWeeks...TeachingImport.maximumWeeks)
                    } else {
                        LabeledContent("教学周", value: "\(weeks) 周")
                    }
                    LabeledContent("每天", value: "\(periods.count) 节")
                } header: { Text(original.name) }
                footer: { Text("保存后会用原表重新预览。取消导入也会保留这里保存的学期与作息。") }

                if firstEditable < periods.count {
                    Section {
                        if !newCalendar, let last = original.periods.last {
                            LabeledContent("第 \(last.id) 节下课", value: last.end)
                        }
                        ForEach(firstEditable..<periods.count, id: \.self) { index in
                            PeriodTimeRow(index: index, periods: $periods)
                        }
                    } header: { Text(newCalendar ? "每节课的时间" : "核对新增节次") }
                    footer: { Text("请按学校公布的作息核对时间。") }
                }
                if !current {
                    Section { Text("课表或同步状态已变化，请取消后重新预览。") }
                } else if let saveError {
                    Section { Text(saveError) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .navigationTitle("核对学期与作息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("teacher.import.calendar.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存作息") { save() }
                        .disabled(!canSave)
                        .accessibilityIdentifier("teacher.import.calendar.save")
                }
            }
        }
        .environment(\.calendar, ScheduleRules.calendar)
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
    }

    private func save() {
        guard canSave else { return }
        guard store.applyAcademicSettings(termID: termID, name: original.name, start: start,
                                          weeks: weeks, periods: periods) else {
            saveError = store.errorMessage ?? "未能保存作息，请核对时间。"
            return
        }
        dismiss()
    }
}

private enum TemplateFormat: String, CaseIterable {
    case csv = "CSV", tsv = "TSV"

    var filename: String { "课间册-授课模板." + rawValue.lowercased() }
    var type: UTType { UTType(filenameExtension: rawValue.lowercased()) ?? .plainText }
    var data: Data { TeachingImport.template(tabSeparated: self == .tsv) }
    static var allowedTypes: [UTType] { allCases.map(\.type) + [.plainText] }

    /// Shared files contain column names only. Never share the text field.
    func shareURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }
}

private struct TemplateDocument: FileDocument {
    static var readableContentTypes: [UTType] { TemplateFormat.allCases.map(\.type) }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
