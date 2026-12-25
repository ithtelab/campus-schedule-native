import SwiftUI
import UniformTypeIdentifiers

/// This view deliberately has no access to a timetable or to the import draft.
struct ScheduleTemplateSection: View {
    let audience: ScheduleTemplate.Audience
    var willSave: () -> Void = {}

    @State private var expanded = false
    @State private var format = ScheduleTemplate.Format.xlsx
    @State private var exporting = false
    @State private var document: TemplateDocument?
    @State private var shareFile: URL?
    @State private var issue: String?
    @State private var retry = 0

    private var filename: String {
        let title = audience == .teacher ? "课间册-授课模板" : "课间册-学生课表模板"
        return title + "." + format.rawValue
    }
    private var identifier: String { audience.rawValue + ".import." }
    private var visible: Bool { audience == .teacher || expanded }

    var body: some View {
        Section {
            if audience == .student {
                Button {
                    expanded.toggle()
                } label: {
                    HStack {
                        Label("空白模板", systemImage: "doc.badge.plus")
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityValue(expanded ? "已展开" : "已收起")
                .accessibilityIdentifier("student.import.template.open")
                .disabled(exporting)
            }
            if visible {
                Picker("模板格式", selection: $format) {
                    ForEach(ScheduleTemplate.Format.allCases, id: \.self) { item in
                        Text(item == .xlsx ? "Excel" : item.rawValue.uppercased()).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier(identifier + "format")
                .disabled(exporting)
                .task(id: "\(filename)-\(retry)") { await prepare() }

                Button("保存空白模板", systemImage: "square.and.arrow.down") {
                    guard document?.name == filename else { return }
                    willSave()
                    if shareFile != nil { issue = nil }
                    exporting = true
                }
                .accessibilityValue(Text(filename))
                .accessibilityIdentifier(identifier + "template")
                .disabled(document?.name != filename || exporting)
                .fileExporter(isPresented: $exporting, document: document,
                              contentType: format.contentType, defaultFilename: filename) { result in
                    if case .failure(let error) = result {
                        if let cocoa = error as? CocoaError, cocoa.code == .userCancelled { return }
                        issue = "未能保存模板，请检查剩余空间或换一个文件夹再试。"
                    }
                }
                if let shareFile, shareFile.lastPathComponent == filename {
                    ShareLink(item: shareFile) { Label("分享模板", systemImage: "square.and.arrow.up") }
                        .id(shareFile)
                        .accessibilityValue(Text(filename))
                        .accessibilityIdentifier(identifier + "share")
                }
                if let issue {
                    Label(issue, systemImage: "exclamationmark.circle").font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("重新准备模板") { retry += 1 }
                        .accessibilityIdentifier(identifier + "retry")
                        .disabled(exporting)
                }
            }
        } header: {
            if audience == .teacher { Text("授课模板") }
        } footer: {
            if visible {
                Text(audience == .teacher
                     ? "模板只含表头。从第二行起，每行填一个授课时段。填好后点上方「选择表格文件」，再点「预览」核对。"
                     : "模板只含表头。从第二行起，每行填一个上课时段。填好后点上方「选择文件」，核对后再导入。")
            }
        }
    }

    private func prepare() async {
        let name = filename
        guard !Task.isCancelled, !exporting else { return }
        issue = nil
        shareFile = nil
        document = nil
        do {
            let data = try ScheduleTemplate.data(for: audience, format: format)
            document = TemplateDocument(name: name, data: data)
            let url = try await Self.writeShareFile(name: name, data: data)
            guard !Task.isCancelled, name == filename, visible else { return }
            shareFile = url
        } catch {
            guard !Task.isCancelled, name == filename, visible else { return }
            issue = document == nil ? "未能生成模板，请重试或切换格式。" : "未能准备分享文件，可以先保存模板。"
        }
    }

    // Each format and role gets its own URL. A pending share never points at another format.
    private nonisolated static func writeShareFile(name: String, data: Data) async throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BlankScheduleTemplates")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
        return url
    }
}

extension ScheduleTemplate.Format {
    fileprivate var contentType: UTType {
        UTType(filenameExtension: rawValue) ?? (self == .xlsx ? .spreadsheet : .plainText)
    }

    static var allowedTypes: [UTType] { allCases.map(\.contentType) + [.plainText] }
}

private struct TemplateDocument: FileDocument {
    static var readableContentTypes: [UTType] { ScheduleTemplate.Format.allCases.map(\.contentType) }
    let name: String
    let data: Data

    init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        name = configuration.file.preferredFilename ?? ""
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
