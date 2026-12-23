import SwiftUI

extension AcademicRefreshService.Connection {
    @MainActor func orderedChanges(in store: PreviewStore) -> [AcademicRefreshChange] {
        guard let id = termID, let term = store.termContents[id], term.role == .student else {
            return diff.changes(totalWeeks: totalWeeks)
        }
        return diff.reviewQueue(totalWeeks: totalWeeks, firstMonday: term.startDate,
                                periods: term.bellTimes, now: store.now)
    }
}

private extension PreviewStore.TermContent {
    var bellTimes: [ArchivedPeriod] {
        periods.map { ArchivedPeriod(index: $0.id, start: $0.start, end: $0.end) }
    }
}

/// 使用保存的偏好和当前的写入条件，避免把「允许」误显示为「正在自动更新」。
@MainActor struct AcademicConnectionHealth {
    let title: String
    let symbol: String
    let detail: String?
    let needsAttention: Bool

    private init(_ title: String, _ symbol: String, _ detail: String? = nil, attention: Bool = true) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.needsAttention = attention
    }

    static func current(_ connection: AcademicRefreshService.Connection, refresh: AcademicRefreshService,
                        store: PreviewStore) -> Self {
        if store.storageReadOnly || store.pendingCloudConflict != nil {
            return Self("教务写入已暂停", "icloud", "先在「数据与同步」核对本机和 iCloud 的课表。")
        }
        if refresh.requiresReconnect(connection) {
            return Self("教务检查已暂停", "calendar.badge.exclamationmark", "请核对绑定的学生学期和作息。")
        }
        if connection.needsLogin || connection.expires <= store.now {
            return Self("需要重新登录教务系统", "person.badge.key", "原来的课程会继续保留。")
        }
        if connection.pending != nil {
            return Self("上次更新还需核对", "arrow.triangle.2.circlepath", "打开教务连接，核对中断的更新。")
        }
        if refresh.busy {
            return Self("正在检查课表", "arrow.clockwise", attention: false)
        }
        if !connection.diff.isEmpty {
            let rows = connection.orderedChanges(in: store)
            let periods = connection.termID.flatMap { store.termContents[$0]?.bellTimes } ?? []
            let summary = rows.first?.shortDescription(periods: periods)
            return Self("\(rows.count) 条变更待核对", "calendar.badge.clock", summary)
        }
        if let warning = connection.warning {
            let title = (connection.failures ?? 0) > 0 ? "本次检查未成功" : "教务检查需要核对"
            return Self(title, "exclamationmark.circle", warning)
        }
        if connection.mode == .classrooms {
            guard !connection.scope.usesHTTP, let id = connection.termID, let term = store.termContents[id],
                  connection.review?.allowsRoomUpdates(for: term) == true else {
                return Self("自动换教室已暂停", "pause.circle", "本机安排、作息或教务来源已变化。仍会检查，变更由你核对。")
            }
        }
        if let receipt = refresh.receipt(in: store), receipt.automatic, !receipt.roomChanges.isEmpty,
           receipt.date >= connection.checkedAt {
            let move = receipt.roomChanges[0]
            return Self("已更新 \(receipt.roomChanges.count) 次上课地点", "checkmark.circle",
                        "\(move.title) · \(move.from) → \(move.to)", attention: false)
        }
        return Self("已连接，暂无待核对变更", "checkmark.circle", attention: false)
    }
}

struct AcademicConnectionSummary: View {
    let connection: AcademicRefreshService.Connection
    let refresh: AcademicRefreshService
    @Environment(PreviewStore.self) private var store

    var body: some View {
        let status = AcademicConnectionHealth.current(connection, refresh: refresh, store: store)
        VStack(alignment: .leading, spacing: 6) {
            Label(status.title, systemImage: status.symbol).font(.headline)
            if let detail = status.detail {
                Text(detail).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Text("最近成功检查")
                Text(connection.checkedAt, format: .dateTime.month().day().hour().minute())
            }
            .font(.footnote).foregroundStyle(DesignSystem.inkNote)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("academic.connection.summary")
    }
}

struct AcademicNextCheck: View {
    let connection: AcademicRefreshService.Connection
    let refresh: AcademicRefreshService
    @Environment(PreviewStore.self) private var store

    @ViewBuilder var body: some View {
        let now = store.now
        if !refresh.busy, !refresh.requiresReconnect(connection), let date = connection.nextCheck(at: now) {
            if date >= connection.expires {
                Text("登录将在下次自动检查前到期，可先手动检查或重新登录。")
                    .font(.footnote).foregroundStyle(DesignSystem.inkNote)
            } else if date > now {
                LabeledContent((connection.failures ?? 0) > 0 ? "最早重试" : "下次最早可检查") {
                    Text(date, format: .dateTime.month().day().hour().minute())
                }
            }
        }
    }
}
