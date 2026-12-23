import SwiftUI
import UIKit

/// 按当前窗口判断是否正在编辑。同一台 iPad 的另一个窗口不应挡住当前窗口收件。
@MainActor final class SchedulePresentationContext {
    weak var probe: UIView?
    var hasPresentation: Bool {
        probe?.window?.rootViewController?.presentedViewController != nil
    }
}

private struct ScheduleWindowProbe: UIViewRepresentable {
    let owner: SchedulePresentationContext
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        owner.probe = view
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) { owner.probe = uiView }
}

@MainActor @Observable
final class IncomingSchedule {
    let context = SchedulePresentationContext()
    var opened: ScheduleEnvelope?
    var waiting: [ScheduleEnvelope] = []
    var deferredLink: URL?
    var failure: String?
    private var reading = 0

    var busy: Bool { context.hasPresentation || opened != nil }

    func read(_ url: URL) {
        guard reading + waiting.count < 4 else {
            failure = "还有课表未核对，请先处理，再从「文件」打开下一份。"
            return
        }
        reading += 1
        Task {
            defer { reading -= 1 }
            do {
                let document = try await Task.detached(priority: .userInitiated) {
                    try ScheduleFileReader.classmate(url)
                }.value
                let item = ScheduleEnvelope(document: document)
                if busy || !waiting.isEmpty { waiting.append(item) }
                else { opened = item }
            } catch {
                failure = "课表没有打开。\(error.localizedDescription)"
            }
        }
    }
}

struct ScheduleEntryBanner: View {
    let inbox: IncomingSchedule
    let followLink: (URL) -> Void

    var body: some View {
        Group {
            if let issue = inbox.failure {
                HStack {
                    Label(issue, systemImage: "exclamationmark.circle")
                    Spacer()
                    Button("知道了") { inbox.failure = nil }
                }
            } else if !inbox.waiting.isEmpty {
                HStack {
                    Button("收到课表，点此核对", systemImage: "tray.and.arrow.down") {
                        if !inbox.waiting.isEmpty { inbox.opened = inbox.waiting.removeFirst() }
                    }
                    Spacer()
                    Button("忽略") { if !inbox.waiting.isEmpty { inbox.waiting.removeFirst() } }
                }
            } else if let link = inbox.deferredLink {
                HStack {
                    Button("查看刚才点开的日程", systemImage: "calendar") {
                        inbox.deferredLink = nil
                        followLink(link)
                    }
                    Spacer()
                    Button("忽略") { inbox.deferredLink = nil }
                }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.regularMaterial)
    }
}

struct ScheduleEntryModifier: ViewModifier {
    @Bindable var inbox: IncomingSchedule
    let followLink: (URL) -> Void
    let onSaved: () -> Void

    func body(content: Content) -> some View {
        content
            .background { ScheduleWindowProbe(owner: inbox.context).frame(width: 0, height: 0) }
            .safeAreaInset(edge: .top, spacing: 0) {
                if inbox.failure != nil || !inbox.waiting.isEmpty || inbox.deferredLink != nil {
                    ScheduleEntryBanner(inbox: inbox, followLink: followLink)
                }
            }
            .sheet(item: $inbox.opened) { item in
                ReceiveScheduleView(document: item.document) {
                    inbox.opened = nil
                    onSaved()
                }
            }
            .task { OutgoingSchedule.cleanInterruptedShares() }
    }
}
