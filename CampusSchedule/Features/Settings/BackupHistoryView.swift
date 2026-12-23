import SwiftUI

@MainActor struct SemesterBackupReview {
    let term: ArchivedSemester
    // Absence is part of the confirmation. A new term with this ID must not be replaced.
    let original: PreviewStore.TermContent?
    let syncEnabled: Bool
    let exportedAt: Date?

    init(_ term: ArchivedSemester, in store: PreviewStore, exportedAt: Date? = nil) throws {
        guard store.pendingCloudConflict == nil else { throw SettingsRestoreFailure.conflict }
        guard !store.storageReadOnly else { throw CocoaError(.fileWriteNoPermission) }
        self.term = term
        original = store.termContents[term.id]
        syncEnabled = store.cloudSyncEnabled
        self.exportedAt = exportedAt
    }

    func restore(in store: PreviewStore) throws {
        guard store.pendingCloudConflict == nil else { throw SettingsRestoreFailure.conflict }
        guard !store.storageReadOnly, syncEnabled == store.cloudSyncEnabled,
              original == store.termContents[term.id] else { throw SettingsRestoreFailure.changed }
        try store.restoreSemester(term, exportedAt: exportedAt)
    }
}

struct BackupHistoryView: View {
    @Environment(PreviewStore.self) private var store
    @State private var backups: [LocalPersistence.Backup] = []
    @State private var pending: SemesterBackupReview?
    @State private var message: String?

    var body: some View {
        List {
            ForEach(backups) { backup in
                Section {
                    ForEach(backup.archive.semesters, id: \.id) { term in
                        Button {
                            do { pending = try SemesterBackupReview(term, in: store, exportedAt: backup.archive.exportedAt) }
                            catch { message = error.localizedDescription }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(term.displayName).foregroundStyle(.primary)
                                Text(term.restoreSummary)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(store.storageReadOnly)
                    }
                } header: {
                    Text(backup.savedAt, format: .dateTime.year().month().day().hour().minute())
                }
            }
        }
        .overlay {
            if backups.isEmpty {
                ContentUnavailableView("还没有历史备份", systemImage: "clock.arrow.circlepath",
                                       description: Text("导入、删除学期等操作前会保存本机副本。"))
            }
        }
        .navigationTitle("备份记录")
        .task { reload() }
        .alert("恢复此学期？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
               presenting: pending) { review in
            let replacesExisting = review.original != nil
            Button(replacesExisting ? "替换此学期" : "恢复此学期", role: replacesExisting ? .destructive : nil) {
                do {
                    try review.restore(in: store)
                    reload()
                    message = "已恢复「\(review.term.displayName)」。"
                } catch { message = error.localizedDescription }
                pending = nil
            }
            Button("取消", role: .cancel) { pending = nil }
        } message: { review in
            Text(restoreMessage(for: review))
        }
        .alert("备份记录", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func restoreMessage(for review: SemesterBackupReview) -> String {
        let term = review.term
        let contents = "恢复「\(term.displayName)」的作息、调停课和以下内容。\n\(term.restoreSummary)"
        var effect = "其他学期和纪念事件不受影响。"
        if let local = review.original {
            let records = local.teachingRecords.isEmpty ? "" : "及其 \(local.teachingRecords.count) 条备课记录"
            effect = "会替换本机「\(local.name) · \(local.role.title)」\(records)。" + effect
        }
        if review.syncEnabled { effect += "若与 iCloud 副本不同，请在「数据与同步」核对后选择保留的版本。" }
        return "\(contents)\n\n\(effect)恢复前会备份本机课表。"
    }

    private func reload() {
        do { backups = try store.recentBackups() }
        catch { message = error.localizedDescription }
    }
}
