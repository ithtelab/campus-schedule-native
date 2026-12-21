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
    @State private var issue: String?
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
                        Label(issue, systemImage: "exclamationmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("teacher.import.issue")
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if plan != nil {
                        Button("返回") { plan = nil; issue = nil }
                            .accessibilityIdentifier("teacher.import.back")
                    } else {
                        Button("取消") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let plan {
                        Button(plan.additions.isEmpty ? "完成" : "确认导入") {
                            if plan.additions.isEmpty { dismiss() }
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
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editing = false }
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
                    .onChange(of: text) { _, _ in issue = nil }
            }
            if busy { ProgressView(fileURL == nil ? "正在核对授课安排" : "正在读取文件") }
        } header: {
            Text(term?.name ?? "授课学期")
        } footer: {
            if let term {
                Text("共 \(term.totalWeeks) 周，每天 \(term.periods.count) 节。预览后确认才会写入，已有课程不会被覆盖。")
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
            }
            .accessibilityIdentifier("teacher.import.instructions")
        } footer: { Text("请在表格应用里另存为 CSV 或 TSV。也可直接粘贴，不必包含表头。") }
    }

    @ViewBuilder private func preview(_ plan: TeachingImportPlan) -> some View {
        Section {
            LabeledContent("新增授课安排", value: "\(plan.additions.count) 条")
            if plan.skipped > 0 { LabeledContent("跳过重复安排", value: "\(plan.skipped) 条") }
            if plan.additions.isEmpty {
                Label("这些安排已在课表中，无需再次导入。", systemImage: "checkmark.circle")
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
        let location = [teaching.campus, course.room].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize && store.showsCharacter {
                InkBadge(symbol: .course(course.title), size: 32).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(course.title).font(.headline).accessibilityIdentifier("teacher.import.course.\(index)")
                Text(teaching.groupLabel).font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("teacher.import.groups.\(index)")
                if let start = term?.periods.first(where: { $0.id == course.startPeriod }),
                   let end = term?.periods.first(where: { $0.id == course.endPeriod }) {
                    Text("\(day) · \(times) · \(start.start)–\(end.end)")
                }
                Text("\(weekDescription(course.weeks)) · \(location)")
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

    private func beginPreview() {
        guard !busy, !changed, let term else { return }
        editing = false
        issue = nil
        request = Request(term: term, source: text)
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
                issue = "授课安排或作息已经变化，请重新预览。"
                return
            }
            plan = try store.prepareTeachingImport(rows, termID: termID)
        } catch is CancellationError {
        } catch { issue = error.localizedDescription }
    }

    private func apply(_ proposal: TeachingImportPlan) {
        guard !changed, plan != nil, !proposal.additions.isEmpty else { return }
        guard store.applyTeachingImport(proposal) else {
            issue = store.errorMessage ?? "授课表未保存，请重新核对。"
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
            issue = nil
        } catch is CancellationError {
        } catch { reportFileError(error) }
    }

    private nonisolated static func readFile(_ url: URL) async throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard data.count + chunk.count <= TeachingImport.maximumBytes else {
                throw TeachingImport.Issue("文件超过 1 MB，请按学期拆分后导入。")
            }
            data.append(chunk)
        }
        return try TeachingImport.decoded(data)
    }

    private func reportFileError(_ error: any Error) {
        if let error = error as? CocoaError, error.code == .userCancelled { return }
        issue = (error as? TeachingImport.Issue)?.errorDescription ?? "无法打开或保存文件，请检查访问权限和文件格式。"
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
