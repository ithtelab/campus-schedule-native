import SwiftUI

/// 整行进入「人物与主题」。缩略画面取自今日的真实时间及课表，不播放预演动作。
struct SettingsCampusHeader: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 6) {
                Text("人物与主题")
                    .font(.headline)
                Text("\(CampusTheme.collectionName) · \(store.showsCharacter ? store.appearance.persona.title : "人物已隐藏")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if store.showsCharacter {
                InkScene(kind: currentScene, persona: store.appearance.persona, density: store.appearance.density,
                         ink: .primary, paper: DesignSystem.inkCard, compact: !stacked)
                    .frame(width: stacked ? nil : 103, height: 75)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, store.showsCharacter ? 3 : 10)
        .contentShape(Rectangle())
    }

    private var currentScene: InkSceneKind {
        let now = store.now
        let day = store.inkDay(on: now)
        switch day.focus {
        case .course(let course): return .course(course, now: now)
        case .exam: return .exam
        case .task: return .homework
        case nil: return day.finished.isEmpty ? .reading : .bench
        }
    }
}
