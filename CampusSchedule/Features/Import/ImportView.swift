import SwiftUI
import UniformTypeIdentifiers

/// 教务页、粘贴、截图与文件统一先预览，用户确认后才写入。
struct ImportView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var showChangesOnOpen = false
    enum SaveResult { case imported, restored }
    private let onSaved: ((SaveResult) -> Void)?

    @State private var query = ""
    @State private var resultLimit = 60
    @State private var directory: SchoolDirectory?
    @State private var directoryError: String?
    @State private var importError: String?
    @State private var selectedArchive: ArchiveFile?
    @State private var pastedText = ""
    @State private var previousPaste: String?
    @State private var loadedFile: StudentImportInput.TextInput?
    @State private var showingFile = false
    @State private var parseRequest: StudentImportInput?
    @State private var preparation: Preparation?
    @State private var nextStep: Step?
    @State private var received: ScheduleEnvelope?
    @State private var plan: ImportPlanner.Plan?
    @State private var mode: Mode = .school
    private struct SchoolDestination: Identifiable {
        let id = UUID()
        let school: SchoolEntry
        let reconnecting: Bool
    }
    @State private var selectedSchool: SchoolDestination?
    @State private var schoolImportResult: String?
    @State private var numbering: AcademicSystemProfile.WeekdayNumbering = .automatic
    @State private var refresh = AcademicRefreshService.shared
    @State private var reviewingChanges = false
    @State private var openedChangesFromNotification = false

    init(showChangesOnOpen: Bool = false, onSaved: ((SaveResult) -> Void)? = nil) {
        self.showChangesOnOpen = showChangesOnOpen
        self.onSaved = onSaved
    }

    private struct ArchiveFile: Identifiable {
        let id = UUID()
        let archive: ScheduleArchive
        let local: LocalRestoreSnapshot
    }

    private struct Preparation: Identifiable {
        let id = UUID()
        let target: StudentImportInput.Target
        let source: Source
        enum Source {
            case scan(URL?)
            case pages([ParseOutcome], [String])
            case columns(StudentTableImport.Table, [String])
            case workbook(String, [SchoolWorkbook.Sheet])
        }
    }

    private enum Step {
        case scan(String, StudentImportInput.Target)
        case file(StudentImportInput.TextInput, StudentImportInput.Target)
        case preview(ParseOutcome, StudentImportInput.Target, [String])
        case saved
    }

    enum Mode: String, CaseIterable, Identifiable {
        case school = "学校"
        case paste = "粘贴"
        case file = "文件"
        var id: String { rawValue }
    }

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if store.activeRole == .teacher {
            TeachingImportView(onSaved: { onSaved?(.imported) })
        } else {
            studentImport
        }
    }

    private var studentImport: some View {
        NavigationStack {
            Group {
                switch mode {
                case .school: schoolList
                case .paste: pasteView
                case .file: fileView
                }
            }
            .disabled(parseRequest != nil)
            .overlay {
                if parseRequest != nil {
                    ProgressView("正在解析课表…")
                        .padding(20).background(.regularMaterial, in: .rect(cornerRadius: 16))
                }
            }
            .navigationTitle("导入课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(schoolImportResult == nil ? "取消" : "完成") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    Picker("方式", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                    .disabled(parseRequest != nil)
                }
            }
            .sheet(item: $plan) { plan in
                ImportPreviewView(plan: plan) { finalPlan in
                    apply(finalPlan)
                } onCancel: { self.plan = nil }
            }
            .sheet(item: $preparation, onDismiss: continueAfterPreparation) { item in
                preparationView(item)
            }
            .sheet(item: $received, onDismiss: continueAfterPreparation) { item in
                ReceiveScheduleView(document: item.document) { nextStep = .saved }
            }
            .sheet(item: $selectedSchool) { destination in
                AcademicLoginView(school: destination.school, reconnecting: destination.reconnecting) { count in
                    query = ""
                    if count > 0 {
                        schoolImportResult = "已导入 \(count) 条安排到「\(store.semesterName)」"
                        onSaved?(.imported)
                    } else {
                        schoolImportResult = "已重新连接，本机课表保持不变"
                    }
                }
            }
            .sheet(isPresented: $reviewingChanges) {
                AcademicChangesView(refresh: refresh)
            }
            .sheet(item: $selectedArchive) { file in
                ImportArchiveReview(archive: file.archive) {
                    guard selectedArchive?.id == file.id, file.local == LocalRestoreSnapshot(store),
                          LocalRestoreSnapshot.blockReason(store) == nil else {
                        throw LocalRestoreSnapshot.Changed()
                    }
                    try store.restore(from: file.archive)
                    onSaved?(.restored)
                    selectedArchive = nil
                    dismiss()
                }
            }
            .alert("未能导入课表", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(importError ?? "") }
            .task(id: parseRequest?.id) {
                if let request = parseRequest { await preview(request) }
            }
            .task {
                loadDirectory()
                if !store.isPreview {
                    refresh.updateLocalTerms(store.terms(for: .student))
                    refresh.restore()
                    do { try refresh.recoverInterruptedWrite(in: store) }
                    catch { importError = error.localizedDescription }
                    if showChangesOnOpen, !openedChangesFromNotification, let connection = refresh.connection,
                       !refresh.requiresReconnect(connection),
                       !connection.diff.isEmpty || refresh.receipt(in: store) != nil || connection.warning != nil {
                        openedChangesFromNotification = true
                        reviewingChanges = true
                    }
                }
            }
        }
    }

    // MARK: 学校

    private var schoolList: some View {
        let results = directory?.search(searchText, limit: resultLimit + 1) ?? []
        let hasMore = results.count > resultLimit
        return List {
            if searchText.isEmpty, let schoolImportResult {
                Section { Label(schoolImportResult, systemImage: "checkmark.circle.fill").font(.subheadline) }
            }
            if searchText.isEmpty { refreshSection }
            if let error = directoryError {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
            }
            if let directory, searchText.isEmpty {
                Section {
                    LabeledContent("收录教务入口", value: "\(directory.webEntranceCount) 个")
                } header: { Text("目录") }
                footer: { Text("选择学校后登录教务系统，进入课表页面再提取。收录入口不代表已逐校验证导入兼容性。") }
                Section {
                    Button("从截图识别", systemImage: "text.viewfinder") { scan(nil) }
                        .accessibilityIdentifier("import.scan")
                    Button("同学分享、Excel 或其他文件", systemImage: "doc") { mode = .file }
                }
            }
            if results.isEmpty, directory != nil, !searchText.isEmpty {
                Section {
                    ContentUnavailableView("没有匹配的教务入口", systemImage: "magnifyingglass",
                        description: Text("试试学校全名或教务网址，也可以粘贴课表或导入文件。"))
                    Button("粘贴课表", systemImage: "doc.on.clipboard") { mode = .paste }
                    Button("从文件导入", systemImage: "folder") { mode = .file }
                }
            } else {
                Section {
                    ForEach(results.prefix(resultLimit)) { entry in row(entry) }
                    if hasMore {
                        Button("显示更多入口", systemImage: "chevron.down") { resultLimit += 60 }
                    }
                } header: {
                    if !searchText.isEmpty {
                        Text(hasMore ? "显示前 \(resultLimit) 个匹配入口" : "\(results.count) 个匹配入口")
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜索学校名称或教务地址")
        .onChange(of: query) { _, _ in resultLimit = 60 }
    }

    @ViewBuilder private var refreshSection: some View {
        if refresh.connection != nil || refresh.unreadableConnection || refresh.busy || refresh.message != nil {
            Section {
                if let connection = refresh.connection {
                    AcademicConnectionSummary(connection: connection, refresh: refresh)
                    LabeledContent("教务来源", value: connection.school)
                    if connection.scope.usesHTTP {
                        LabeledContent("连接方式", value: "HTTP · 未加密")
                    }
                    let term = store.terms(for: .student).first { $0.id == connection.termID }
                    LabeledContent("绑定学期", value: term?.name ?? connection.term)
                    LabeledContent("更新方式", value: connection.mode == .classrooms ? "仅自动更新教室" : "变更由我确认")
                    if !connection.needsLogin && connection.expires > store.now {
                        LabeledContent("登录最晚保留至") {
                            Text(connection.expires, format: .dateTime.year().month().day().hour().minute())
                        }
                    }
                    if let warning = connection.warning,
                       warning != AcademicConnectionHealth.current(connection, refresh: refresh, store: store).detail {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                    if refresh.requiresReconnect(connection) {
                        Text("绑定的学期已移除或日期、总周数有变化。恢复原学期设置后可继续核对，换学期请重新导入。").font(.footnote)
                    } else if connection.needsLogin || connection.expires <= store.now {
                        Text("请重新登录，在课表页核对学期。重连不会再次导入课程。").font(.footnote)
                    } else {
                        AcademicNextCheck(connection: connection, refresh: refresh)
                        Button("立即检查", systemImage: "arrow.clockwise") { Task { await refresh.check(force: true, store: store) } }
                            .disabled(refresh.busy || store.storageReadOnly)
                    }
                    // 有些学校会直接返回正常状态码的登录页，用户也应能主动重连。
                    Button("重新登录并核对", systemImage: "person.badge.key") {
                        if let term, term.id != store.activeTermID {
                            importError = "请先切换到「\(term.name)」再重新登录。"
                            return
                        }
                        let school = SchoolEntry(name: connection.school, url: connection.scope.entrance.absoluteString,
                                                 system: nil, confidence: 0)
                        selectedSchool = SchoolDestination(school: school, reconnecting: true)
                    }
                    .disabled(refresh.busy || refresh.requiresReconnect(connection))
                    if !refresh.requiresReconnect(connection), !connection.diff.isEmpty
                        || refresh.receipt(in: store) != nil || connection.warning != nil {
                        Button("查看课表变更", systemImage: "list.bullet.rectangle") { reviewingChanges = true }
                    }
                    Toggle("调课时通知我", isOn: Binding(
                        get: { connection.notificationsEnabled },
                        set: { refresh.updateNotificationPreference($0) }
                    )).disabled(refresh.busy)
                    if connection.notificationsEnabled { NotificationPermissionPrompt() }
                    if connection.mode == .classrooms {
                        Button("改为所有变更由我确认") { refresh.requireManualReview() }.disabled(refresh.busy)
                    }
                }
                AcademicDisconnectButton(refresh: refresh)
                if refresh.busy { ProgressView() }
                if let message = refresh.message, message != refresh.connection?.warning {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("课表变更检查") }
            footer: { Text("正常检查间隔 6 小时，网络失败会提前重试。实际后台时间由系统安排。学校可能提前结束登录，重新登录可修改保留期限和更新方式。") }
        }
    }

    private func row(_ entry: SchoolEntry) -> some View {
        Button {
            schoolImportResult = nil
            selectedSchool = SchoolDestination(school: entry, reconnecting: false)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                HStack(spacing: 6) {
                    if let system = entry.system {
                        Text(system.displayName).font(.caption2)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(DesignSystem.accent.opacity(0.12), in: Capsule())
                    }
                }
                if !entry.url.isEmpty {
                    Text(entry.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("复制地址", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = entry.url
            }
        }
    }

    // MARK: 粘贴

    private var pasteView: some View {
        List {
            Section {
                TextEditor(text: $pastedText)
                    .accessibilityIdentifier("import.paste.text")
                    .frame(minHeight: 220)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.callout)
                    .overlay(alignment: .topLeading) {
                        if pastedText.isEmpty {
                            Text("把教务系统的课表页面全选复制后粘贴到这里")
                                .foregroundStyle(.tertiary).allowsHitTesting(false).padding(.top, 8).padding(.leading, 4)
                        }
                    }
            } header: { Text("课表内容") }
            footer: { Text("支持课表页面、CSV、表格和逐行文字。每条课程请保留课名、星期、节次和周次。") }

            Section {
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { replaceDraft(with: first) }
                }
                if let previousPaste, previousPaste != pastedText {
                    Button("恢复上一份内容", systemImage: "arrow.uturn.backward") { replaceDraft(with: previousPaste) }
                        .accessibilityIdentifier("import.paste.restore")
                }
                Button("解析并预览", systemImage: "wand.and.stars") { parseAndPreview(pastedText) }
                    .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Picker("星期格式", selection: $numbering) {
                    ForEach(AcademicSystemProfile.WeekdayNumbering.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func replaceDraft(with text: String) {
        guard text != pastedText else { return }
        previousPaste = pastedText.isEmpty ? nil : pastedText
        pastedText = text
    }

    // MARK: 文件

    private var fileView: some View {
        List {
            Section {
                Button("选择文件", systemImage: "folder") { showingFile = true }
                    .accessibilityIdentifier("import.file.open")
                Button("从照片选择截图", systemImage: "text.viewfinder") { scan(nil) }
                    .accessibilityIdentifier("import.file.photo")
            } header: { Text("从文件或照片导入") }
            footer: { Text("图片和 PDF 在本机识别。每份不超过 20 MB，PDF 最多 8 页。") }
            if let loadedFile, let name = loadedFile.name {
                Section("已读取") {
                    Label(name, systemImage: "doc.text").font(.subheadline)
                    Picker("星期格式", selection: $numbering) {
                        ForEach(AcademicSystemProfile.WeekdayNumbering.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(loadedFile.text.prefix(200)).font(.caption).foregroundStyle(.secondary)
                    Button("解析并预览", systemImage: "wand.and.stars") { begin(.text(loadedFile)) }
                }
            }
            ScheduleTemplateSection(audience: .student)
            Section("可用格式") {
                Label("同学分享的课间册课表（.kejiance）", systemImage: "person.2")
                Label("Excel（.xlsx）、CSV 和 TSV 表格", systemImage: "tablecells")
                Label("日历文件（.ics）、HTML 与纯文本", systemImage: "calendar")
                Label("课间册完整备份（.json）", systemImage: "externaldrive")
            }.font(.subheadline)
            Section {
                DisclosureGroup("怎样整理一份学生表格？") {
                    Text("保留第一行列名，每个上课时段占一行。可用「节次」代替「开始节」和「结束节」。周次可写 1-16周、1-8周（单）或每周。")
                    Text("星期用周一到周日，数字星期请在下一步核对起点。教师、地点可以留空。")
                    Text("导入会添加你选中的课程，不会按名称覆盖已有课程。")
                    Button("复制表头", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = ScheduleTemplate.header(for: .student).joined(separator: "\t")
                    }
                    .accessibilityIdentifier("student.import.copyHeader")
                }
            } footer: { Text("从同学分享的文件只添加所选课程。完整备份另行核对，会替换本机数据。") }
        }
        .fileImporter(isPresented: $showingFile, allowedContentTypes: StudentImportInput.allowedTypes) { result in
            readFile(result)
        }
    }

    // MARK: 动作

    private func loadDirectory() {
        guard directory == nil else { return }
        guard let url = Bundle.main.url(forResource: "schools", withExtension: "json") else {
            directoryError = "学校目录文件缺失，请重新安装 App。"
            return
        }
        do {
            directory = try SchoolDirectory.decode(Data(contentsOf: url))
        } catch {
            directoryError = error.localizedDescription
        }
    }

    private func readFile(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            loadedFile = nil
            if TimetableScanView.accepts(url) { scan(url) }
            else { begin(.file(url)) }
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch { importError = "读取文件失败：\(error.localizedDescription)" }
    }

    private func parseAndPreview(_ text: String) {
        begin(.text(.init(name: nil, text: text)))
    }

    private func begin(_ source: StudentImportInput.Source) {
        parseRequest = StudentImportInput(source: source, target: .init(store), numbering: numbering)
    }

    private func scan(_ url: URL?) {
        preparation = Preparation(target: .init(store), source: .scan(url))
    }

    private func check(_ target: StudentImportInput.Target) -> Bool {
        guard store.activeRole == .student, target == StudentImportInput.Target(store) else {
            importError = "学期或作息已变化，请核对当前学期后重新解析。"
            return false
        }
        return true
    }

    private func preview(_ request: StudentImportInput) async {
        let worker = Task.detached(priority: .userInitiated) { try request.read() }
        let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
        guard !Task.isCancelled, request.id == parseRequest?.id else { return }
        parseRequest = nil
        guard check(request.target) else { return }
        do {
            switch try result.get() {
            case .backup(let data):
                if let reason = LocalRestoreSnapshot.blockReason(store) { importError = reason; return }
                selectedArchive = ArchiveFile(archive: try PreviewStore.inspectArchive(data), local: LocalRestoreSnapshot(store))
            case .shared(let document):
                received = ScheduleEnvelope(document: document)
            case .workbook(let name, let sheets):
                preparation = Preparation(target: request.target, source: .workbook(name, sheets))
            case .parsed(let contents, let output):
                if contents.name != nil { loadedFile = contents }
                switch output {
                case .schedule(let document):
                    received = ScheduleEnvelope(document: document)
                case .columns(let table):
                    preparation = Preparation(target: request.target, source: .columns(table, contents.warnings))
                case .pages(let choices):
                    preparation = Preparation(target: request.target, source: .pages(choices, contents.warnings))
                case .courses(let parsed):
                    display(parsed, warnings: contents.warnings)
                }
            }
        } catch { importError = error.localizedDescription }
    }

    @ViewBuilder private func preparationView(_ item: Preparation) -> some View {
        switch item.source {
        case .scan(let url):
            TimetableScanView(fileURL: url) { text in
                nextStep = .scan(text, item.target)
            }
        case .columns(let table, let warnings):
            StudentTableMappingView(table: table, totalWeeks: item.target.term.totalWeeks, numbering: numbering) { outcome in
                nextStep = .preview(outcome, item.target, warnings)
                preparation = nil
            }
        case .pages(let pages, let warnings):
            AcademicPageChoiceView(candidates: pages) { selected in
                nextStep = .preview(selected, item.target, warnings)
                preparation = nil
            }
        case .workbook(let name, let sheets):
            NavigationStack {
                List {
                    Section {
                        ForEach(sheets) { sheet in
                            Button {
                                let contents = StudentImportInput.TextInput(name: "\(name) · \(sheet.name)",
                                    text: sheet.tsv, warnings: sheet.warnings)
                                nextStep = .file(contents, item.target)
                                preparation = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Label(sheet.name, systemImage: "tablecells")
                                    Text(sheet.tsv.prefix(150)).font(.footnote)
                                        .foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                        }
                    } footer: { Text("一次只读取一张工作表，请选择本学期的课程。") }
                    if let warnings = sheets.first?.warnings, !warnings.isEmpty {
                        Section("未载入的内容") {
                            ForEach(warnings, id: \.self) { Text($0).font(.footnote) }
                        }
                    }
                }
                .navigationTitle("选择工作表").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { preparation = nil } } }
            }
        }
    }

    // 先结束选表/识别弹层，再展示下一步，避免连续 present 造成首次点按白屏。
    private func continueAfterPreparation() {
        let step = nextStep
        nextStep = nil
        switch step {
        case .scan(let text, let target):
            replaceDraft(with: text)
            mode = .paste
            if check(target) { parseAndPreview(text) }
        case .file(let contents, let target):
            loadedFile = contents
            if check(target) { begin(.text(contents)) }
        case .preview(let outcome, let target, let warnings):
            if check(target) { display(outcome, warnings: warnings) }
        case .saved:
            onSaved?(.imported)
            dismiss()
        case nil: break
        }
    }

    private func display(_ parsed: ParseOutcome, warnings: [String]) {
        guard !parsed.courses.isEmpty else {
            importError = parsed.warnings.first ?? "没有识别到课程。请检查内容是否包含课程名称、星期和节次。"
            return
        }
        guard parsed.courses.count <= 400 else {
            importError = "一次最多核对 400 条安排，请按学期或分批导入。"
            return
        }
        var result = parsed
        result.warnings.append(contentsOf: warnings)
        plan = store.makeImportPlan(result)
    }

    private func apply(_ plan: ImportPlanner.Plan) -> Bool {
        guard store.applyImport(plan) > 0 else { return false }
        onSaved?(.imported)
        self.plan = nil
        dismiss()
        return true
    }
}

extension ImportPlanner.Plan: Identifiable {
    public var id: String { "\(courses.count)-\(conflicts.count)-\(courses.first?.title ?? "")" }
}
