import SwiftUI
import CoreFoundation

/// 教务课表导入。三条路径：搜索学校、粘贴文本、选择文件。
///
/// 无论走哪条，最终都落到同一个「解析 → 预览 → 确认」流程，
/// 因此在真正写入前，用户总能看到将要导入什么。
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
    @State private var loadedFile: (name: String, text: String)?
    @State private var showingFile = false
    @State private var parseRequest: ParseRequest?
    @State private var plan: ImportPlanner.Plan?
    @State private var mode: Mode = .school
    private struct SchoolDestination: Identifiable {
        let id = UUID()
        let school: SchoolEntry
        let reconnecting: Bool
    }
    @State private var selectedSchool: SchoolDestination?
    @State private var schoolImportResult: String?
    @State private var confirmingDisconnect = false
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

    private struct ParseRequest: Identifiable, Sendable {
        let id = UUID()
        let text: String
        let termID: String
        let totalWeeks: Int
        let numbering: AcademicSystemProfile.WeekdayNumbering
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
                       !refresh.requiresReconnect(connection) {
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
        .alert("关闭教务检查？", isPresented: $confirmingDisconnect) {
            Button("关闭并清除会话", role: .destructive) { refresh.disconnect() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本机保存的教务登录会话和待核对变更将被清除。已导入的课程会保留。")
        }
    }

    @ViewBuilder private var refreshSection: some View {
        if refresh.connection != nil || refresh.busy || refresh.message != nil {
            Section {
                if let connection = refresh.connection {
                    LabeledContent("教务来源", value: connection.school)
                    if connection.scope.usesHTTP {
                        LabeledContent("连接方式", value: "HTTP · 未加密")
                    }
                    let term = store.terms(for: .student).first { $0.id == connection.termID }
                    LabeledContent("绑定学期", value: term?.name ?? connection.term)
                    LabeledContent("更新方式", value: connection.mode == .classrooms ? "仅自动更新教室" : "变更由我确认")
                    LabeledContent("最近成功检查") { Text(connection.checkedAt, format: .dateTime.month().day().hour().minute()) }
                    if !connection.needsLogin {
                        LabeledContent("登录最晚保留至") {
                            Text(connection.expires, format: .dateTime.year().month().day().hour().minute())
                        }
                    }
                    if let warning = connection.warning {
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.footnote).fixedSize(horizontal: false, vertical: true)
                    }
                    if refresh.requiresReconnect(connection) {
                        Text("绑定的学期已移除或日期、总周数有变化。恢复原学期设置后可继续核对，换学期请重新导入。").font(.footnote)
                    } else if connection.needsLogin {
                        Text("请重新登录，在课表页核对学期。重连不会再次导入课程。").font(.footnote)
                    } else {
                        if let failures = connection.failures, failures > 0, let next = connection.nextCheck(at: Date()) {
                            LabeledContent("最早重试") { Text(next, format: .dateTime.month().day().hour().minute()) }
                        }
                        Button("立即检查", systemImage: "arrow.clockwise") { Task { await refresh.check(force: true, store: store) } }
                            .disabled(refresh.busy)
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
                    Button("关闭检查并清除会话", systemImage: "trash", role: .destructive) { confirmingDisconnect = true }
                }
                if refresh.unreadableConnection, refresh.connection == nil {
                    Button("清除无法读取的教务会话", systemImage: "trash", role: .destructive) { confirmingDisconnect = true }
                        .disabled(refresh.busy)
                }
                if refresh.busy { ProgressView("正在检查教务课表…") }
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
            footer: { Text("支持表格与逐行文本。每条课程需包含名称、星期和节次。") }

            Section {
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { pastedText = first }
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

    // MARK: 文件

    private var fileView: some View {
        List {
            Section {
                Button("选择文件", systemImage: "folder") { showingFile = true }
            } header: { Text("从文件导入") }
            footer: { Text("支持从教务系统导出的 HTML、纯文本，或本 App 的备份 JSON。") }
            if let loadedFile {
                Section("已读取") {
                    Label(loadedFile.name, systemImage: "doc.text").font(.subheadline)
                    Picker("星期格式", selection: $numbering) {
                        ForEach(AcademicSystemProfile.WeekdayNumbering.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(loadedFile.text.prefix(200)).font(.caption).foregroundStyle(.secondary)
                    Button("解析并预览", systemImage: "wand.and.stars") { parseAndPreview(loadedFile.text) }
                }
            }
        }
        .fileImporter(isPresented: $showingFile, allowedContentTypes: [.plainText, .html, .json, .text]) { result in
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
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            if let header = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               header["schema"] != nil, header["semesters"] != nil {
                if let reason = LocalRestoreSnapshot.blockReason(store) { importError = reason; return }
                selectedArchive = ArchiveFile(archive: try PreviewStore.inspectArchive(data), local: LocalRestoreSnapshot(store))
                return
            }
            // 部分 Windows 电子表格导出带 BOM 的 UTF-16，国内教务系统也常导出 GB18030。
            let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            guard let text = String(data: data, encoding: utf16 ? .utf16 : .utf8)
                    ?? String(data: data, encoding: gb18030)
                    ?? String(data: data, encoding: .isoLatin1) else {
                importError = "无法读取文件内容，请另存为 UTF-8 后重试。"
                return
            }
            loadedFile = (url.lastPathComponent, text)
            // 文件读取后直接进入解析，省一次点击。
            parseAndPreview(text)
        } catch let error as CocoaError where error.code == .userCancelled {
            return
        } catch {
            importError = "读取文件失败：\(error.localizedDescription)"
        }
    }

    private func parseAndPreview(_ text: String) {
        parseRequest = ParseRequest(text: text, termID: store.activeTermID,
                                    totalWeeks: store.totalWeeks, numbering: numbering)
    }

    private func preview(_ request: ParseRequest) async {
        let parsed = await Task.detached(priority: .userInitiated) { Self.parse(request) }.value
        guard !Task.isCancelled, request.id == parseRequest?.id else { return }
        parseRequest = nil
        guard store.activeTermID == request.termID, store.totalWeeks == request.totalWeeks else {
            importError = "学期已变化，请核对当前学期后重新解析。"
            return
        }
        guard !parsed.courses.isEmpty else {
            importError = parsed.warnings.first ?? "没有识别到课程。请检查内容是否包含课程名称、星期和节次。"
            return
        }
        plan = store.makeImportPlan(parsed)
    }

    nonisolated private static func parse(_ request: ParseRequest) -> ParseOutcome {
        let text = request.text
        let totalWeeks = request.totalWeeks
        // 教务页面中的脚本可能恰好带有分享码同名字段，不能把网页当成分享码。
        if text.range(of: #"<(?:html|table|div|script|body)\b"#,
                      options: [.regularExpression, .caseInsensitive]) != nil {
            return AcademicSystemProfile.parsePage(text, totalWeeks: totalWeeks, numbering: request.numbering)
        }
        if let share = ShareCodeParser.parse(text, totalWeeks: totalWeeks) { return share }
        if text.contains("\t") {
            let grid = TimetableTextParser.parseTSV(text, totalWeeks: totalWeeks)
            if !grid.courses.isEmpty || !grid.warnings.isEmpty { return grid }
        }
        return TimetableTextParser.parseLines(text, totalWeeks: totalWeeks)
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
