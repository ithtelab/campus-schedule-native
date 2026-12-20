import SwiftUI

/// 整行进入「人物与主题」。缩略画面取自今日的真实时间及课表，不播放预演动作。
struct SettingsCampusHeader: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("人物与主题").font(.title3.weight(.semibold))
                    Image(systemName: "chevron.right").font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.7)).accessibilityHidden(true)
                }
                Text(store.showsCharacter ? "\(store.appearance.persona.title) · \(store.appearance.theme.title)" : "\(store.appearance.theme.title) · 无装饰")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            if store.showsCharacter && typeSize <= .xxLarge {
                InkScene(kind: currentScene, persona: store.appearance.persona, density: store.appearance.density,
                         ink: .white, paper: DesignSystem.inkFocus, compact: true)
                    .frame(width: 105, height: 67)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 14)
        .background {
            DesignSystem.inkFocus
            if store.showsCharacter { CampusTexture(theme: store.appearance.theme, ink: .white) }
        }
        .contentShape(.rect)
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
