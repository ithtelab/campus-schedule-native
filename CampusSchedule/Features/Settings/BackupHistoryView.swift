import SwiftUI

struct BackupHistoryView: View {
    @Environment(PreviewStore.self) private var store
    @State private var backups: [LocalPersistence.Backup] = []
    @State private var pending: ArchivedSemester?
    @State private var message: String?

    var body: some View {
        List {
            ForEach(backups) { backup in
                Section {
                    ForEach(backup.archive.semesters, id: \.id) { term in
                        Button { pending = term } label: {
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
               presenting: pending) { term in
            let replacesExisting = store.termContents[term.id] != nil
            Button(replacesExisting ? "替换此学期" : "恢复此学期", role: replacesExisting ? .destructive : nil) {
                do {
                    try store.restoreSemester(term)
                    reload()
                    message = "已恢复「\(term.displayName)」。"
                } catch { message = error.localizedDescription }
                pending = nil
            }
            Button("取消", role: .cancel) { pending = nil }
        } message: { term in
            Text(restoreMessage(for: term))
        }
        .alert("备份记录", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func restoreMessage(for term: ArchivedSemester) -> String {
        let contents = "恢复「\(term.displayName)」的作息、调停课和以下内容。\n\(term.restoreSummary)"
        var effect = "其他学期和纪念事件不受影响。"
        if let local = store.termContents[term.id] {
            let records = local.teachingRecords.isEmpty ? "" : "及其 \(local.teachingRecords.count) 条备课记录"
            effect = "会替换本机「\(local.name) · \(local.role.title)」\(records)。" + effect
        }
        return "\(contents)\n\n\(effect)恢复前会备份本机课表。"
    }

    private func reload() {
        do { backups = try store.recentBackups() }
        catch { message = error.localizedDescription }
    }
}
