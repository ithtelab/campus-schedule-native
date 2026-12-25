import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 识别只产生可编辑的文本。确认后交回学生课表的解析和预览流程。
struct TimetableScanView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var editing: Bool
    private enum Job: Equatable { case prepare, recognize, rescanPDF }
    private struct Reference: Identifiable { let id: Int }
    @State private var photo: PhotosPickerItem?
    @State private var job: Job?
    @State private var source: TimetableScanReader.Source?
    @State private var selection: Set<Int> = [0]
    @State private var crop = TimetableScanCrop()
    @State private var reference: Reference?
    @State private var issue: String?
    @State private var draft: TimetableScanReader.Draft?
    @State private var replacement: TimetableScanReader.Draft?
    @State private var text = ""
    @State private var discarding = false
    @State private var restoring = false
    @State private var reselecting = false
    private let fileURL: URL?
    private let onConfirm: (String) -> Void

    init(fileURL: URL? = nil, onConfirm: @escaping (String) -> Void) {
        self.fileURL = fileURL
        self.onConfirm = onConfirm
        _job = State(initialValue: fileURL == nil ? nil : .prepare)
    }

    nonisolated static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if let type = UTType(filenameExtension: url.pathExtension), !type.isDynamic {
            return type.conforms(to: .pdf) || type.conforms(to: .image)
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .image)
    }

    private var edited: Bool { draft.map { $0.text != text } ?? false }
    private var tooLong: Bool { text.utf16.count > TimetableScanLimit.textLength }

    var body: some View {
        NavigationStack {
            Form {
                if let issue {
                    Section {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("import.scan.issue")
                    }
                }
                if let job {
                    Section {
                        ProgressView(job == .prepare ? "正在读取原件…" : "正在本机识别课表…")
                            .accessibilityIdentifier("import.scan.progress")
                    }
                } else if let draft {
                    review(draft)
                } else {
                    if let source {
                        TimetableScanSelection(source: source, selection: $selection, crop: $crop) { index in
                            reference = Reference(id: index)
                        }
                    }
                    if source == nil || fileURL == nil { entry }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(draft == nil ? "识别课表" : "校对课表")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(edited)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(job == .rescanPDF ? "停止" : "取消") {
                        if job == .rescanPDF { job = nil }
                        else if edited { discarding = true }
                        else { dismiss() }
                    }
                    .accessibilityIdentifier("import.scan.cancel")
                }
                if draft != nil && job == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("预览") {
                            editing = false
                            onConfirm(text)
                            dismiss()
                        }
                        .disabled(tooLong || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("import.scan.preview")
                    }
                } else if source != nil && job == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("识别") { job = .recognize }
                            .disabled(selection.isEmpty)
                            .accessibilityIdentifier("import.scan.recognize")
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if editing {
                    Button("收起键盘", systemImage: "keyboard.chevron.compact.down") { editing = false }
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                        .padding(.horizontal)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .background(.bar)
                }
            }
            .alert("放弃本次修改？", isPresented: $discarding) {
                Button("放弃修改", role: .destructive) { dismiss() }
                Button("继续校对", role: .cancel) {}
            }
            .onChange(of: photo) { _, item in
                if item != nil { job = .prepare }
            }
            .task(id: job) { if let job { await perform(job) } }
            .sheet(item: $reference) { page in
                if let source {
                    TimetableScanReference(source: source, index: page.id, crop: crop)
                }
            }
            .sheet(item: $replacement) { candidate in
                compare(candidate)
            }
        }
        .tint(DesignSystem.accent)
    }

    private var entry: some View {
        Section {
            if let fileURL {
                Label(fileURL.lastPathComponent, systemImage: "doc")
                if issue != nil {
                    Button("重试", systemImage: "arrow.clockwise") { job = .prepare }
                }
            } else {
                let needsPhoto = source == nil
                PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                    Label(needsPhoto ? "选择课表截图" : "换一张截图", systemImage: "photo")
                }
                .accessibilityIdentifier("import.scan.photo")
                if needsPhoto {
                    Text("请保留星期表头和左侧节次。选图后可裁掉无关内容。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("本机识别")
        } footer: {
            Text("仅在本机处理所选内容，文件限 20 MB，PDF 最多 \(TimetableScanLimit.pages) 页。预览并确认导入后才会保存课程。")
        }
    }

    @ViewBuilder private func review(_ result: TimetableScanReader.Draft) -> some View {
        let restored = result.pages.contains { $0.content.restoredColumns }
        Section {
            if let fileURL {
                Text(verbatim: fileURL.lastPathComponent).font(.subheadline)
            }
            if result.pages.count > 1 {
                Menu("对照原件", systemImage: "plus.magnifyingglass") {
                    ForEach(result.pages, id: \.index) { page in
                        referenceButton(page.index)
                    }
                }
            } else if let page = result.pages.first {
                referenceButton(page.index)
            }
            if !result.emptyPages.isEmpty {
                let missing = result.emptyPages.map(String.init).joined(separator: "、")
                Label("第 \(missing) 页没有识别到文字，请对照原件补充。", systemImage: "doc.text.magnifyingglass")
            }
            if !result.incompletePages.isEmpty {
                let pages = result.incompletePages.map(String.init).joined(separator: "、")
                Label("第 \(pages) 页未读出完整课程行，请对照原件补齐。", systemImage: "doc.text.magnifyingglass")
            }
            Label(restored ? "部分星期和节次按表格位置整理，跨节课程可能错位。请对照原表，每行只保留一门课。"
                           : "表格的文字可能错行或漏列，请把每门课整理成一行，补齐星期和节次。",
                  systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Text("每行一课").font(.subheadline.weight(.medium))
                Text("周三 第1-2节 高等数学 陈老师 A302 1-16周")
                    .textSelection(.enabled)
                Text("请核对数字、地点和单双周。未写周次会按整学期预览。")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
        } header: {
            if result.recognizedPages == 0 {
                Text("已读取 \(result.pages.count) 页 PDF 文字")
            } else if result.pages.count == 1 {
                Text("已在本机识别图片文字")
            } else {
                Text("共 \(result.pages.count) 页，其中 \(result.recognizedPages) 页使用图片识别")
            }
        }

        Section {
            TextEditor(text: $text)
                .font(.body)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .scrollContentBackground(.hidden)
                .frame(minHeight: typeSize.isAccessibilitySize ? 300 : 210)
                .focused($editing)
                .privacySensitive()
                .accessibilityLabel("校对课表文字")
                .accessibilityIdentifier("import.scan.text")
            if tooLong {
                Label("文字过多，请删掉无关内容后再预览。", systemImage: "exclamationmark.circle")
            }
            if edited {
                Button("还原识别结果", systemImage: "arrow.uturn.backward") { restoring = true }
                    .confirmationDialog("还原后会丢失本次手动修改。", isPresented: $restoring, titleVisibility: .visible) {
                        Button("还原识别结果", role: .destructive) { text = result.text }
                        Button("取消", role: .cancel) {}
                    }
            }
        } header: {
            Text("可编辑文字")
        } footer: {
            Text("预览时请检查漏课、重复和时间冲突。确认导入前不会改动已有课程。")
        }

        if restored || result.pages.count > 1 {
            Section {
                DisclosureGroup("对照整理前的文字") {
                    ForEach(result.pages, id: \.index) { page in
                        VStack(alignment: .leading, spacing: 6) {
                            Text("第 \(page.index + 1) 页").font(.subheadline.weight(.medium))
                            let raw = page.content.original
                            Text(verbatim: raw.isEmpty ? "未识别到文字" : raw)
                                .font(.callout).textSelection(.enabled).privacySensitive()
                        }
                    }
                }
            }
        }
        if let source, case .document = source {
            Section {
                Button("按图片重新识别", systemImage: "text.viewfinder") {
                    editing = false
                    job = .rescanPDF
                }
                .accessibilityIdentifier("import.scan.rescanPDF")
            } footer: {
                Text("如果 PDF 文字层缺课或错行，可将所选页面全部按图片识别。看过新结果后再决定是否替换当前文字。")
            }
        }
        Section {
            Button("重新选择识别范围", systemImage: "crop") {
                if edited { reselecting = true } else { resetDraft() }
            }
            .confirmationDialog("重新选择会丢失本次手动修改。", isPresented: $reselecting, titleVisibility: .visible) {
                Button("重新选择范围", role: .destructive) { resetDraft() }
                Button("继续校对", role: .cancel) {}
            }
        }
    }

    private func compare(_ candidate: TimetableScanReader.Draft) -> some View {
        NavigationStack {
            Form {
                Section {
                    if edited {
                        Label("替换校对稿会丢失手动修改。可先复制缺少的课程，再选「保留原稿」返回补充。",
                              systemImage: "exclamationmark.triangle")
                    }
                    if !candidate.emptyPages.isEmpty {
                        let missing = candidate.emptyPages.map(String.init).joined(separator: "、")
                        Label("第 \(missing) 页未读到文字。", systemImage: "exclamationmark.triangle")
                    }
                    Text(verbatim: candidate.text).textSelection(.enabled).privacySensitive()
                } header: { Text("图片识别结果") }
                Section {
                    DisclosureGroup("对照当前校对稿") {
                        Text(verbatim: text).textSelection(.enabled).privacySensitive()
                    }
                } footer: {
                    Text("仅替换校对稿，已有课表不会改变。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(DesignSystem.inkCanvas)
            .navigationTitle("核对新结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("保留原稿") { replacement = nil }
                        .accessibilityIdentifier("import.scan.keepDraft")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("替换校对稿") {
                        text = candidate.text
                        draft = candidate
                        replacement = nil
                    }
                    .accessibilityIdentifier("import.scan.replaceDraft")
                }
            }
        }
    }

    private func referenceButton(_ index: Int) -> some View {
        Button("对照第 \(index + 1) 页原件", systemImage: "plus.magnifyingglass") {
            editing = false
            reference = Reference(id: index)
        }
        .accessibilityIdentifier("import.scan.reference.\(index + 1)")
    }

    private func resetDraft() {
        editing = false
        issue = nil
        text = ""
        draft = nil
    }

    private func perform(_ task: Job) async {
        defer { if !Task.isCancelled && job == task { job = nil; photo = nil } }
        issue = nil
        do {
            let reader = TimetableScanReader()
            switch task {
            case .prepare:
                source = nil
                let input: TimetableScanReader.Input
                if let fileURL {
                    input = .file(fileURL)
                } else if let photo, let value = try await photo.loadTransferable(type: TimetableScanFile.self) {
                    input = .photo(value)
                } else {
                    throw TimetableScanIssue("无法读取所选图片，请换一张清晰的本机截图。")
                }
                let prepared = try await reader.prepare(input)
                try Task.checkCancellation()
                source = prepared
                selection = [0]
                crop = TimetableScanCrop()
            case .recognize, .rescanPDF:
                guard let source else { return }
                let result = try await reader.read(source, selection: selection, crop: crop, asImage: task == .rescanPDF)
                try Task.checkCancellation()
                guard job == task else { return }
                if task == .rescanPDF {
                    // 保留原稿到用户实际看过新稿并同意替换，包括失败、取消和下滑关闭的情况。
                    if result.text == draft?.text || result.text == text {
                        issue = "图片识别没有得到不同的结果，已保留当前校对稿。"
                    } else {
                        replacement = result
                    }
                } else {
                    text = result.text
                    draft = result
                }
            }
        } catch {
            guard !Task.isCancelled, job == task else { return }
            issue = (error as? TimetableScanIssue)?.message ?? "读取或识别失败，请检查文件是否已下载到本机，或改用清晰截图。"
        }
    }
}
