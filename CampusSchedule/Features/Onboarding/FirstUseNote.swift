import SwiftUI

/// Inline, contextual help. Fresh setup opts in once. Skips, migrations, a
/// background launch or opening a widget alone never opt somebody in.
enum FirstUseMoment: String, CaseIterable {
    case week, lesson, changes
    var preference: String { "campus.firstUse.pending." + rawValue }

    @MainActor static func enable() {
        for moment in allCases {
            UserDefaults.standard.set(true, forKey: moment.preference)
        }
    }
}

struct FirstUseNote: View {
    let moment: FirstUseMoment
    let text: String
    @Environment(PreviewStore.self) private var store
    @State private var visible: Bool

    init(_ moment: FirstUseMoment, _ text: String) {
        self.moment = moment
        self.text = text
        _visible = State(initialValue: UserDefaults.standard.bool(forKey: moment.preference))
    }

    var body: some View {
        Group {
            if visible, !store.isPreview, !store.storageReadOnly {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "lightbulb").font(.footnote).accessibilityHidden(true)
                    Text(text)
                        .font(.footnote).foregroundStyle(DesignSystem.inkNote)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { visible = false } label: {
                        Text("知道了")
                            .font(.footnote.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                        .buttonStyle(.plain)
                        .layoutPriority(1)
                        .accessibilityIdentifier("firstUse.\(moment.rawValue).dismiss")
                }
                .foregroundStyle(DesignSystem.inkTitle)
                .padding(.horizontal, 12).padding(.vertical, 3)
                .background(DesignSystem.inkSelected, in: .rect(cornerRadius: 14))
                .padding(.bottom, 6)
                .accessibilityElement(children: .contain)
                .onAppear { UserDefaults.standard.removeObject(forKey: moment.preference) }
            }
        }
    }
}
