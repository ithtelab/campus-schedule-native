import SwiftUI
import UniformTypeIdentifiers

enum SettingsRestoreFailure: LocalizedError {
    case conflict, changed

    var errorDescription: String? {
        switch self {
        case .conflict: "请先在「数据与同步」解决 iCloud 冲突，再重新选择备份并确认。"
        case .changed: "本机数据或同步状态已变化，未恢复备份。请重新选择备份并确认。"
        }
    }
}

/// Settings also supports replacing an unreadable document and restoring while sync is enabled.
@MainActor struct FullBackupReview {
    let archive: ScheduleArchive
    let local: LocalRestoreSnapshot
    let readOnly: Bool
    let syncEnabled: Bool

    init(_ archive: ScheduleArchive, in store: PreviewStore) throws {
        guard store.pendingCloudConflict == nil else { throw SettingsRestoreFailure.conflict }
        self.archive = archive
        local = LocalRestoreSnapshot(store)
        readOnly = store.storageReadOnly
        syncEnabled = store.cloudSyncEnabled
    }

    func restore(in store: PreviewStore) throws {
        guard store.pendingCloudConflict == nil else { throw SettingsRestoreFailure.conflict }
        guard readOnly == store.storageReadOnly, syncEnabled == store.cloudSyncEnabled,
              local == LocalRestoreSnapshot(store) else { throw SettingsRestoreFailure.changed }
        try store.restore(from: archive)
    }
}

@MainActor private struct CloudConflictReview {
    let local: LocalRestoreSnapshot
    let remote: StampedPayload
    let message: String

    init(_ conflict: StampedPayload, in store: PreviewStore) throws {
        local = LocalRestoreSnapshot(store)
        remote = conflict
        let localData = try store.makeArchive().encoded()
        let here = try CloudSyncPlan.canonicalArchive(from: localData)
        let cloud = try CloudSyncPlan.canonicalArchive(from: conflict.payload)
        var device = "本机"
        if let date = CloudSync.shared.restoredBackupDate {
            device += "（备份导出于 \(date.formatted(date: .abbreviated, time: .shortened))）"
        }
        let date = conflict.updatedAt.formatted(date: .abbreviated, time: .shortened)
        var lines = [
            "\(device)\n\(CloudArchiveComparison.summary(here))",
            "iCloud（更新于 \(date)）\n\(CloudArchiveComparison.summary(cloud))"
        ]
        let examples = CloudArchiveComparison.examples(local: here, remote: cloud)
        if !examples.isEmpty { lines.append("差异示例\n" + examples.joined(separator: "\n")) }
        lines.append("选择一个版本会覆盖另一份。稍后决定会保留两份，并暂停同步。")
        message = lines.joined(separator: "\n\n")
    }
}

struct DataSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @State private var confirmingCloudDeletion = false
    @State private var reviewedConflict: CloudConflictReview?
    @State private var reviewedUpload: LocalRestoreSnapshot?
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var backupDocument: BackupDocument?
    @State private var importURL: URL?
    @State private var pendingArchive: FullBackupReview?
    @State private var feedback: String?
    @State private var failure: String?

    var body: some View {
        Form {
            if store.storageReadOnly { protectionSection }
            cloudSection
            backupSection
            if store.cloudSyncEnabled && !store.storageReadOnly {
                cloudDeletion
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .navigationTitle("数据与同步")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(importURL != nil)
        .overlay {
            if importURL != nil {
                ProgressView("正在读取备份…")
                    .padding(20).background(.regularMaterial, in: .rect(cornerRadius: 16))
            }
        }
        .fileExporter(isPresented: $showingExporter, document: backupDocument,
                      contentType: backupDocument?.contentType ?? .json,
                      defaultFilename: backupDocument?.filename ?? "课间册.json") { result in
            defer { backupDocument = nil }
            switch result {
            case .success(let url): feedback = "已导出「\(url.lastPathComponent)」。"
            case .failure(let error): report(error, action: "导出")
            }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): importURL = url
            case .failure(let error): report(error, action: "打开备份")
            }
        }
        .task(id: importURL) {
            if let importURL { await inspectBackup(at: importURL) }
        }
        .alert("恢复备份？", isPresented: Binding(
            get: { pendingArchive != nil }, set: { if !$0 { pendingArchive = nil } }
        ), presenting: pendingArchive) { review in
            Button("替换全部学期和纪念事件", role: .destructive) { restore(review) }
            Button("取消", role: .cancel) {}
        } message: { review in
            Text(restoreMessage(for: review))
        }
        .alert("操作未完成", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        ), presenting: failure) { _ in
            Button("好", role: .cancel) {}
        } message: { Text($0) }
    }

    private var cloudSection: some View {
        @Bindable var settings = store
        return Section {
            Toggle("iCloud 同步", isOn: $settings.cloudSyncEnabled)
                .tint(DesignSystem.switchTint)
                .accessibilityIdentifier("settings.icloud")
            if let conflict = store.pendingCloudConflict {
                Button("解决同步冲突", systemImage: "exclamationmark.icloud") {
                    do { reviewedConflict = try CloudConflictReview(conflict, in: store) }
                    catch { report(error, action: "核对课表") }
                }
                .accessibilityIdentifier("settings.icloud.conflict")
            } else if store.cloudSyncEnabled && store.needsCloudRestoreUploadConfirmation {
                Button("重新检查 iCloud", systemImage: "arrow.clockwise") { store.refreshCloudSync() }
                    .accessibilityIdentifier("settings.icloud.recheck")
                Button("上传本机课表", systemImage: "icloud.and.arrow.up") {
                    reviewedUpload = LocalRestoreSnapshot(store)
                }
                .accessibilityIdentifier("settings.icloud.uploadRestore")
            } else if store.cloudSyncEnabled {
                Button("立即同步", systemImage: "arrow.clockwise") { store.refreshCloudSync() }
            }
        } footer: {
            Text(store.cloudSyncStatus ?? "同一 Apple 账户下的设备会同步「我上课」和「我授课」的课表、备课记录、考试、待办和纪念事件。")
        }
        .disabled(store.storageReadOnly || store.isPreview)
        .alert("核对本机与 iCloud 课表", isPresented: Binding(
            get: { reviewedConflict != nil }, set: { if !$0 { reviewedConflict = nil } }
        ), presenting: reviewedConflict) { conflict in
            Button("使用 iCloud 版本") { resolve(conflict, usingCloud: true) }
            Button("保留本机版本", role: .destructive) { resolve(conflict, usingCloud: false) }
            Button("稍后决定", role: .cancel) {}
        } message: { conflict in
            Text(conflict.message)
        }
        .alert("上传恢复后的本机课表？", isPresented: Binding(
            get: { reviewedUpload != nil }, set: { if !$0 { reviewedUpload = nil } }
        ), presenting: reviewedUpload) { review in
            Button("确认上传") {
                guard store.cloudSyncEnabled, store.needsCloudRestoreUploadConfirmation,
                      !store.storageReadOnly, store.pendingCloudConflict == nil,
                      LocalRestoreSnapshot(store) == review else {
                    failure = "本机课表或 iCloud 状态已变化，未上传。请重新核对。"
                    return
                }
                store.confirmCloudRestoreUpload()
            }
            Button("稍后核对", role: .cancel) {}
        } message: { review in
            let courses = review.terms.values.reduce(0) { $0 + $1.courses.count }
            Text("iCloud 副本可能还在下载。确认后会再次检查，若仍未找到副本，将上传本机全部 \(review.terms.count) 个学期、\(courses) 门课和 \(review.milestones.count) 个纪念事件。若随后收到不同的副本，会保留两份等你核对。")
        }
    }

    private var cloudDeletion: some View {
        Section {
            Button("删除 iCloud 副本", systemImage: "trash", role: .destructive) {
                confirmingCloudDeletion = true
            }
            .alert("删除 iCloud 课表副本？", isPresented: $confirmingCloudDeletion) {
                Button("删除 iCloud 副本", role: .destructive) { store.removeCloudCopy() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机数据会保留，并关闭同步。其他设备收到变更后会暂停同步。请先在仍使用旧版课间册的设备上关闭同步，以免再次上传。")
            }
        }
    }

    private var backupSection: some View {
        Section {
            Button("导出备份", systemImage: "square.and.arrow.up") {
                export(filename: "课间册-\(Self.timestamp()).json") { try store.makeArchive().encoded() }
            }
            .disabled(store.storageReadOnly || store.isPreview)
            Button("从备份恢复", systemImage: "square.and.arrow.down") {
                feedback = nil
                showingImporter = true
            }
            NavigationLink(value: SettingsRoute.backupHistory) {
                Label("备份记录与学期恢复", systemImage: "clock.arrow.circlepath")
            }
            Button("导出修改前的副本", systemImage: "doc.on.doc") {
                export(filename: "课间册-修改前备份.json") { try store.previousBackupForExport() }
            }
            .disabled(store.isPreview)
        } header: {
            Text("备份与恢复")
        } footer: {
            if let feedback {
                Text(feedback)
            } else if store.storageReadOnly {
                Text("数据保护期间只能恢复完整备份。也可以先导出修改前的副本，再选择该文件恢复。")
            } else {
                Text("备份包含「我上课」和「我授课」的全部学期、备课记录和纪念事件。只恢复一个学期，请打开备份记录。")
            }
        }
    }

    private var protectionSection: some View {
        Section {
            Label(store.storageIssue ?? "课表读取失败，已停止写入。", systemImage: "exclamationmark.shield")
                .font(.subheadline)
            Button("导出原始数据", systemImage: "doc.badge.arrow.up") {
                export(filename: "课间册-原始数据.bin", type: .data) { try store.recoveryDataForExport() }
            }
        } header: {
            Text("原始数据已保护")
        } footer: {
            Text("建议先保存原始文件，再从完整的 JSON 备份恢复。原始文件仅用于保留数据，不能直接导入。")
        }
    }

    private func resolve(_ review: CloudConflictReview, usingCloud: Bool) {
        guard store.cloudSyncEnabled, !store.storageReadOnly, store.pendingCloudConflict == review.remote,
              LocalRestoreSnapshot(store) == review.local else {
            failure = "本机数据或同步状态已变化，请重新核对两份课表。"
            return
        }
        if usingCloud { store.resolveConflictUsingCloud() }
        else { store.resolveConflictKeepingLocal() }
    }

    private func export(filename: String, type: UTType = .json, data: () throws -> Data) {
        feedback = nil
        do {
            backupDocument = BackupDocument(data: try data(), filename: filename, contentType: type)
            showingExporter = true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            failure = type == .data ? "暂时无法取得原始文件。" : "还没有可导出的修改前副本。"
        } catch { report(error, action: "导出") }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter.string(from: Date())
    }

    private func inspectBackup(at url: URL) async {
        defer { importURL = nil }
        do {
            // 文件可能位于 iCloud 云盘，等待下载时让界面保持响应。
            let data = try await Task.detached(priority: .userInitiated) {
                try ScheduleFileReader.fullBackup(at: url)
            }.value
            try Task.checkCancellation()
            pendingArchive = try FullBackupReview(PreviewStore.inspectArchive(data), in: store)
        } catch {
            if !Task.isCancelled { report(error, action: "读取备份") }
        }
    }

    private func restoreMessage(for review: FullBackupReview) -> String {
        let archive = review.archive
        let names = archive.semesters.map(\.displayName).joined(separator: "、")
        let date = archive.exportedAt.formatted(date: .abbreviated, time: .shortened)
        let contents = "\(date) 的备份包含 \(archive.semesters.count) 个学期（\(names)）、\(archive.courseCount) 门课程、\(archive.teachingRecordCount) 条备课记录和 \(archive.milestones.count) 个纪念事件。"
        let localRecords = review.local.terms.values.reduce(0) { $0 + $1.teachingRecords.count }
        let warning = review.readOnly
            ? "本机数据暂时无法读取，恢复会替换「我上课」和「我授课」的全部学期、备课记录和纪念事件。"
            : "将替换「我上课」和「我授课」的全部 \(review.local.terms.count) 个学期、\(localRecords) 条备课记录和 \(review.local.milestones.count) 个纪念事件。"
        let sync = review.syncEnabled ? "\n若与 iCloud 副本不同，将保留两份课表，等你核对后再继续同步。" : ""
        return "\(warning)会先保留原始副本，无法保留时将停止恢复。\(sync)\n\n\(contents)"
    }

    private func restore(_ review: FullBackupReview) {
        do {
            try review.restore(in: store)
            let archive = review.archive
            feedback = "已恢复 \(archive.semesters.count) 个学期、\(archive.teachingRecordCount) 条备课记录和 \(archive.milestones.count) 个纪念事件。"
        } catch { report(error, action: "恢复备份") }
    }

    private func report(_ error: any Error, action: String) {
        if let error = error as? CocoaError, error.code == .userCancelled { return }
        if error is SettingsRestoreFailure { failure = error.localizedDescription; return }
        failure = "未能\(action)。\(error.localizedDescription)"
    }

}

private struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .data] }
    let data: Data
    let filename: String
    let contentType: UTType

    init(data: Data, filename: String, contentType: UTType) {
        self.data = data
        self.filename = filename
        self.contentType = contentType
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.init(data: data, filename: configuration.file.filename ?? "课间册.json", contentType: configuration.contentType)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
