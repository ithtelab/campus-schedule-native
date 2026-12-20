import SwiftUI

struct AppearanceSettingsView: View {
    @Environment(PreviewStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var rehearsal: Rehearsal = .reading
    @State private var responding = false
    @State private var didRespond = false

    /// 场景选择只改变本页的预览。今日页和组件由真实课表决定。
    private enum Rehearsal: String, CaseIterable, Identifiable {
        case reading = "自习"
        case preparing = "去上课"
        case moving = "换教室"
        case studying = "上课中"
        case homework = "写作业"
        case exam = "考试"
        case finished = "下课后"

        var id: Self { self }
        var scene: InkSceneKind {
            switch self {
            case .reading: .reading
            case .preparing: .corridor
            case .moving: .stairs
            case .studying: .desk
            case .homework: .homework
            case .exam: .exam
            case .finished: .bench
            }
        }
        var action: String {
            switch self {
            case .reading: "翻一页"
            case .preparing: "往前走"
            case .moving: "上台阶"
            case .studying: "记笔记"
            case .homework: "写一行"
            case .exam: "动笔"
            case .finished: "歇一会儿"
            }
        }
    }

    private var interactive: Bool {
        store.appearance.allowsCharacterInteraction && !suppressMotion && !reduceMotion
    }

    private var responseTitle: String {
        guard didRespond else { return "轻点画面" }
        if store.appearance.persona == .cat && rehearsal == .finished { return "刚刚 · 摇摇尾巴" }
        return "刚刚 · \(rehearsal.action)"
    }

    var body: some View {
        Form {
            // Expanding the preview must not push its density selector off screen.
            density
                .disabled(store.storageReadOnly)

            Section {
                stage
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                if store.showsCharacter {
                    Picker("动作场景", selection: $rehearsal) {
                        ForEach(Rehearsal.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("appearance.rehearsal")
                }
            }

            Section("人物形象") {
                personaChoices
                    .disabled(store.storageReadOnly)
                    .listRowInsets(EdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9))
            }

            Section("纸面纹理") {
                ForEach(CampusTheme.allCases) { texture in
                    textureRow(texture)
                        .disabled(store.storageReadOnly)
                }
            }

            effects
                .disabled(store.storageReadOnly)

            if store.storageReadOnly {
                Section {
                    Label("课表恢复后可保存外观设置。", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DesignSystem.inkCanvas)
        .tint(DesignSystem.accent)
        .navigationTitle("人物与主题")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: rehearsal) { _, _ in resetResponse() }
        .onChange(of: store.appearance) { _, _ in resetResponse() }
        .onChange(of: interactive) { _, enabled in if !enabled { resetResponse() } }
        .onDisappear { resetResponse() }
        .sensoryFeedback(.selection, trigger: store.appearance)
    }

    private var stage: some View {
        VStack(spacing: 8) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
            layout {
                Text(CampusTheme.collectionName)
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("appearance.preview.theme")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(store.showsCharacter ? store.appearance.persona.title : "人物已隐藏")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("appearance.preview.scene")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if interactive {
                Button {
                    guard !responding else { return }
                    didRespond = true
                    responding = true
                } label: {
                    scene
                }
                .buttonStyle(CampusPressStyle())
                .accessibilityIdentifier("appearance.preview.character")
                .accessibilityLabel("\(store.appearance.persona.title)，\(rehearsal.rawValue)")
                .accessibilityHint("轻点预览动作")
                .sensoryFeedback(.selection, trigger: responding) { _, value in value }
                .task(id: responding) {
                    guard responding else { return }
                    do { try await Task.sleep(for: .milliseconds(950)) }
                    catch { return }
                    responding = false
                }
                Text(responseTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("appearance.preview.response")
            } else if store.showsCharacter {
                scene
            } else {
                Text("只显示日程。选择「少量」或「丰富」可恢复人物。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .background { CampusThemeSurface(theme: store.appearance.theme, density: store.appearance.density) }
    }

    private var scene: some View {
        // InkScene 本身不参与命中测试，给整个预览区域一个稳定的触摸范围。
        Color.clear
            .frame(height: 112)
            .overlay {
                InkScene(kind: rehearsal.scene, persona: store.appearance.persona, density: store.appearance.density,
                         ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper, response: responding)
                    .frame(maxWidth: 460)
                    .id("\(rehearsal.rawValue)-\(store.appearance.persona.rawValue)-\(responding)")
                    .transition(.opacity)
            }
            .background { CampusDrawingPaper(theme: store.appearance.theme) }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .animation(interactive ? .easeInOut(duration: 0.22) : nil, value: responding)
            .animation(interactive ? .easeInOut(duration: 0.22) : nil, value: rehearsal)
            .contentShape(Rectangle())
    }

    private func resetResponse() {
        responding = false
        didRespond = false
    }

    private var personaChoices: some View {
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(CampusPersona.allCases.filter(\.isAvailable)) { persona in
                personaButton(persona, stacked: stacked)
            }
        }
    }

    private func personaButton(_ persona: CampusPersona, stacked: Bool) -> some View {
        let selected = persona == store.appearance.persona
        let plate = selected ? DesignSystem.inkSelected : DesignSystem.inkCard
        let layout = stacked ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 6))
        return Button {
            store.appearance.persona = persona
        } label: {
            layout {
                InkFigure(persona: persona, pose: persona == .cat ? .seated : .walk,
                          ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper)
                    .frame(width: 52, height: 80)
                    .padding(4)
                    .background(DesignSystem.drawingPaper, in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(persona.title)
                    .font(stacked ? .body : .footnote.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if stacked { Spacer(minLength: 20) }
            }
            .padding(.horizontal, stacked ? 12 : 3)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(plate, in: .rect(cornerRadius: 15))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .padding(7)
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 15).strokeBorder(
                    selected ? DesignSystem.inkTitle : DesignSystem.rule, lineWidth: selected ? 1.65 : 0.8)
            }
            .foregroundStyle(DesignSystem.inkTitle)
            .contentShape(Rectangle())
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityLabel(persona.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("appearance.persona.\(persona.rawValue)")
    }

    private func textureRow(_ texture: CampusTheme) -> some View {
        let selected = texture == store.appearance.theme
        return Button {
            store.appearance.theme = texture
        } label: {
            HStack(spacing: 12) {
                CampusThemeSurface(theme: texture, isSwatch: true)
                    .frame(width: 48, height: 36)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(DesignSystem.rule) }
                Text(texture.title)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.primary : Color.secondary.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(texture == .paper ? "appearance.texture.paper" : "appearance.theme.\(texture.rawValue)")
    }

    private var density: some View {
        @Bindable var settings = store
        return Section {
            Picker("装饰密度", selection: $settings.appearance.density) {
                ForEach(DecorationDensity.allCases) { Text($0.title).tag($0) }
            }
            .inkPickerStyle(largeText: typeSize.isAccessibilitySize)
            .accessibilityIdentifier("appearance.density")
        } header: {
            Text("装饰密度")
        }
    }

    @ViewBuilder private var effects: some View {
        @Bindable var settings = store
        if store.showsCharacter {
            Section {
                Picker("互动效果", selection: $settings.appearance.effects) {
                    ForEach(InteractionEffects.allCases) { Text($0.title).tag($0) }
                }
                .inkPickerStyle(largeText: typeSize.isAccessibilitySize)
                .accessibilityIdentifier("appearance.effects")
            } header: {
                Text("互动效果")
            } footer: {
                if store.appearance.effects == .staticOnly {
                    Text("保留当前场景，关闭动作和点按回应。")
                } else if reduceMotion || suppressMotion {
                    Text("已启用减弱动态效果，人物保持静止。")
                } else {
                    Text("人物会随日程切换动作。预览场景只在本页生效。")
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder func inkPickerStyle(largeText: Bool) -> some View {
        if largeText {
            self.pickerStyle(.inline).labelsHidden()
        } else {
            self.pickerStyle(.segmented)
        }
    }
}
