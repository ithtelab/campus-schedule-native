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
                        .foregroundStyle(DesignSystem.inkNote).accessibilityHidden(true)
                }
                Text(store.showsCharacter ? "\(store.appearance.persona.title) · \(store.appearance.theme.title)" : "\(store.appearance.theme.title) · 无装饰")
                    .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(DesignSystem.inkTitle)
            .multilineTextAlignment(.leading)
            if store.showsCharacter && typeSize <= .xxLarge {
                InkScene(kind: currentScene, persona: store.appearance.persona, density: store.appearance.density,
                         ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper, compact: true)
                    .frame(minWidth: 92, maxWidth: typeSize > .large ? 115 : 140)
                    .frame(height: 91)
                    .padding(.horizontal, 5)
                    .padding(.bottom, 4)
                    .background { CampusDrawingPaper(theme: store.appearance.theme) }
                    .clipShape(.rect(cornerRadius: 15, style: .continuous))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 17).padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(DesignSystem.inkCard)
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
