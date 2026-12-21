import Combine
import SwiftUI
import UniformTypeIdentifiers

/// 首次恢复只取一份副本。预览、核对和最终写入分开，取消不会启用同步。
struct FirstRestoreView: View {
    let onRestored: () -> Void

    @Environment(PreviewStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pickingFile = false
    @State private var fileURL: URL?
    @State private var review: Review?
    @State private var restored = false
    @State private var feedback: String?

    private struct LocalSnapshot: Equatable {
        let activeTermID: String
        let terms: [String: PreviewStore.TermContent]
        let milestones: [Milestone]
    }

    private struct Review: Identifiable {
        let id = UUID()
        let local: LocalSnapshot
        let archive: ScheduleArchive
        let cloud: CloudSync.RestoreCopy?
    }

    private var localSnapshot: LocalSnapshot {
        LocalSnapshot(activeTermID: store.activeTermID, terms: store.termContents, milestones: store.milestones)
    }

    private var blockReason: String? {
        if store.storageReadOnly { return "本机数据已受保护，请到「设置」的「数据与同步」中恢复。" }
        if store.pendingCloudConflict != nil { return "请先到「数据与同步」核对本机和 iCloud 中的课表。" }
        if store.cloudSyncEnabled { return "这台设备正在同步。请到「设置」的「数据与同步」查看或恢复课表。" }
        return nil
    }

    private var canRestore: Bool { !store.isPreview && blockReason == nil }

    private var accountChanges: some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)
            .merge(with: NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange))
            .receive(on: RunLoop.main)
            .filter { note in
                note.name == .NSUbiquityIdentityDidChange ||
                    note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int == NSUbiquitousKeyValueStoreAccountChange
            }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if store.showsCharacter {
                        CampusPaperScene(kind: .books, appearance: store.appearance, cornerRadius: 22)
                            .frame(height: 150)
                    }
                    VStack(spacing: 8) {
                        Text("你的课表存在哪儿？")
                            .font(.title2.bold()).foregroundStyle(DesignSystem.inkTitle)
                            .accessibilityAddTraits(.isHeader)
                        Text("先预览学期和课程，确认后才会替换本机数据。")
                            .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    }
                    .multilineTextAlignment(.center)

                    VStack(spacing: 0) {
                        source("查看 iCloud 副本", symbol: "icloud.and.arrow.down",
                               hint: "仅查看本次副本，不会开启同步。", action: previewCloud)
                            .accessibilityIdentifier("firstRestore.cloud")
                        Divider().padding(.leading, 44)
                        source("打开备份文件", symbol: "folder", hint: "选择课间册导出的 JSON 文件。") {
                            feedback = nil
                            pickingFile = true
                        }
                        .accessibilityIdentifier("firstRestore.file")
                    }
                    .padding(.horizontal, 18)
                    .background(DesignSystem.inkCard, in: .rect(cornerRadius: 22))
                    .disabled(!canRestore || fileURL != nil || restored)

                    if fileURL != nil {
                        ProgressView("正在读取备份…")
                    } else if let message = blockReason ?? feedback {
                        Label(message, systemImage: "info.circle")
                            .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                            .accessibilityIdentifier("firstRestore.feedback")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.vertical, 20)
                .frame(maxWidth: 530).frame(maxWidth: .infinity)
            }
            .background(DesignSystem.inkCanvas)
            .navigationTitle("恢复已有课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("firstRestore.cancel")
                }
            }
        }
        .tint(DesignSystem.toolbarTint)
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.json]) { result in
            do { fileURL = try result.get() }
            catch { report(error) }
        }
        .task(id: fileURL) {
            if let fileURL { await previewFile(fileURL) }
        }
        .sheet(item: $review, onDismiss: {
            if restored { onRestored() }
        }) { item in
            ImportArchiveReview(archive: item.archive) { try restore(item) }
                .safeAreaInset(edge: .bottom) {
                    if item.archive.semesters.allSatisfy({ ScheduleRules.week(on: Date(), semesterStart: $0.startDate) > $0.totalWeeks }) {
                        Label("备份中的学期都已结束，恢复后可另建新学期。", systemImage: "calendar.badge.clock")
                            .font(.footnote).padding().frame(maxWidth: .infinity)
                            .background(.regularMaterial)
                    }
                }
        }
        .onReceive(accountChanges) { _ in
            guard review?.cloud != nil else { return }
            review = nil
            feedback = CloudSyncError.accountChanged.localizedDescription
        }
    }

    private func source(_ title: String, symbol: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title2).frame(width: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.headline)
                    Text(hint).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true)
            }
            .foregroundStyle(DesignSystem.inkTitle)
            .padding(.vertical, 18).contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
    }

    private func previewCloud() {
        guard canRestore else { return }
        feedback = nil
        let local = localSnapshot
        do {
            let copy = try CloudSync.shared.readRestoreCopy()
            review = Review(local: local, archive: copy.archive, cloud: copy)
        } catch { report(error) }
    }

    private func previewFile(_ url: URL) async {
        defer { fileURL = nil }
        guard canRestore else { return }
        let local = localSnapshot
        do {
            let archive = try await Self.readFile(url)
            try Task.checkCancellation()
            review = Review(local: local, archive: archive, cloud: nil)
        } catch {
            if !Task.isCancelled { report(error) }
        }
    }

    /// 在后台限量读取文件，包含文件提供方无法事先报告大小的情况。
    private nonisolated static func readFile(_ url: URL) async throws -> sending ScheduleArchive {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = 16 * 1024 * 1024
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while true {
            try Task.checkCancellation()
            guard let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty else { break }
            guard data.count + chunk.count <= limit else { throw RestoreFailure.largeFile }
            data.append(chunk)
        }
        try Task.checkCancellation()
        return try PreviewStore.inspectArchive(data)
    }

    private func restore(_ item: Review) throws {
        guard canRestore, !restored, review?.id == item.id, localSnapshot == item.local else {
            throw RestoreFailure.changed
        }
        if let cloud = item.cloud { try CloudSync.shared.verifyRestoreCopy(cloud) }
        try store.restore(from: item.archive)
        restored = true
        review = nil
    }

    private func report(_ error: any Error) {
        if let cocoa = error as? CocoaError, cocoa.code == .userCancelled { return }
        if error is DecodingError {
            feedback = "这份文件无法解析，请选择课间册导出的完整备份。"
        } else {
            feedback = error.localizedDescription
        }
    }

    private enum RestoreFailure: LocalizedError {
        case largeFile, changed

        var errorDescription: String? {
            switch self {
            case .largeFile: "备份超过 16 MB，请到「设置」的「数据与同步」中恢复。"
            case .changed: "本机数据或同步状态已变化，请取消预览，重新核对后再恢复。"
            }
        }
    }
}
