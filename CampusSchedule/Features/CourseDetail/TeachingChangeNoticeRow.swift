import SwiftUI

/// 行标题只供老师辨别教学班。系统分享始终只传用户在下方看到的通知正文。
struct TeachingChangeNoticeRow: View {
    let notice: TeachingChangeNotice
    var label: String? = nil
    var identifier = "teacher.notice"

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: notice.text)
                    .font(.callout).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier(identifier + ".text")
                ShareLink(item: notice.text, preview: SharePreview(Text(notice.heading))) {
                    Label("分享这份通知", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(identifier + ".share")
            }
            .padding(.vertical, 6)
        } label: {
            Label(label ?? "预览\(notice.heading)", systemImage: "text.bubble")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(identifier + ".preview")
        }
        .tint(DesignSystem.inkTitle)
    }
}
