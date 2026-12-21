import SwiftUI

/// The existing import sheet is also the entry point for review and reconnect.
/// Keep the route alive if the notice disappears while the sheet is presented.
enum AcademicImportDestination: String, Identifiable {
    case sources, changes
    var id: String { rawValue }
}

struct AcademicStatusNotice: View {
    let termID: String
    @Binding var destination: AcademicImportDestination?
    var spacingBelow: CGFloat = 0
    @Environment(PreviewStore.self) private var store

    private struct Notice {
        let symbol: InkSymbol
        let title: String
        let detail: String?
        let hint: String
        let route: AcademicImportDestination
    }

    private var notice: Notice? {
        guard !store.isPreview, !store.storageReadOnly,
              store.termContents[termID]?.role == .student else { return nil }
        let refresh = AcademicRefreshService.shared
        guard let connection = refresh.connection, connection.termID == termID else { return nil }
        if refresh.requiresReconnect(connection) {
            return Notice(symbol: .classroom, title: "请重新核对教务学期", detail: nil,
                          hint: "查看连接的学校和学期", route: .sources)
        }
        if connection.needsLogin || connection.expires <= store.now {
            return Notice(symbol: .classroom, title: "教务检查需要重新登录", detail: nil,
                          hint: "打开教务连接，重新登录学校系统", route: .sources)
        }
        if connection.latest != connection.baseline {
            return Notice(symbol: .moved, title: "有教务变更待核对", detail: nil,
                          hint: "逐项比较学校和本机安排", route: .changes)
        }
        if connection.warning != nil {
            return Notice(symbol: .task, title: "教务检查结果需要核对", detail: nil,
                          hint: "查看检查详情", route: .changes)
        }
        guard let receipt = refresh.receipt(in: store), receipt.automatic,
              (0.0..<86_400.0).contains(store.now.timeIntervalSince(receipt.date)),
              let first = receipt.roomChanges.first else { return nil }
        let count = receipt.roomChanges.count
        let detail = count == 1 ? "\(first.title) · \(first.from) → \(first.to)" : nil
        return Notice(symbol: .moved, title: count == 1 ? "上课地点已自动更新" : "\(count) 次课已自动换教室", detail: detail,
                      hint: refresh.canUndo(in: store) ? "查看换教室记录或撤销" : "查看换教室记录",
                      route: .changes)
    }

    var body: some View {
        if let notice {
            Button { destination = notice.route } label: {
                HStack(spacing: 10) {
                    InkBadge(symbol: notice.symbol, size: 24, ink: DesignSystem.inkTitle)
                    Group {
                        if let detail = notice.detail {
                            ViewThatFits(in: .horizontal) {
                                Text(detail).fixedSize()
                                Text(notice.title).fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text(notice.title).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DesignSystem.inkNote)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(DesignSystem.inkTitle)
                .padding(.vertical, 8).padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 15))
                .contentShape(.rect)
            }
            .buttonStyle(CampusPressStyle())
            .accessibilityIdentifier("academic.status.notice")
            .accessibilityLabel([notice.title, notice.detail].compactMap { $0 }.joined(separator: "，"))
            .accessibilityHint(notice.hint)
            .padding(.bottom, spacingBelow)
        }
    }
}

/// A connection belongs to this device. The last student semester may have
/// been removed or replaced, so its controls must also work while teaching.
struct AcademicDisconnectButton: View {
    @Environment(PreviewStore.self) private var store
    let refresh: AcademicRefreshService
    @State private var confirmation: Request?
    @State private var problem: String?

    private struct Request: Identifiable, Equatable {
        let id: UUID?
        let expires: Date?
        let school: String?
    }

    private var request: Request? {
        if let connection = refresh.connection {
            return Request(id: connection.id, expires: connection.expires, school: connection.school)
        }
        return refresh.unreadableConnection ? Request(id: nil, expires: nil, school: nil) : nil
    }

    var body: some View {
        if let current = request {
            Button(current.id == nil ? "清除无法读取的教务会话" : "关闭检查并清除会话",
                   systemImage: "trash", role: .destructive) {
                problem = nil
                confirmation = current
            }
            .accessibilityIdentifier("academic.disconnect")
            .alert(item: $confirmation) { chosen in
                let title = chosen.school.map { "关闭「\($0)」的教务检查？" } ?? "清除无法读取的教务会话？"
                return Alert(title: Text(title),
                    message: Text("本机的登录会话、比对记录和待核对变更都会清除。不能再撤销上次教务更新，已导入的课程会保留。"),
                    primaryButton: .destructive(Text("关闭并清除会话")) {
                        guard request == chosen else {
                            problem = "教务连接已变更，请重新确认。"
                            return
                        }
                        refresh.disconnect(in: store)
                        if request != nil { problem = refresh.message ?? "未能清除教务会话，请重试。" }
                    }, secondaryButton: .cancel(Text("取消")))
            }
            if let problem {
                Text(problem).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
