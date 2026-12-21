import SwiftUI

/// 首次使用与帮助页共用。由展示此页的父层在弹层关闭后继续原有的导入、恢复或课程编辑流程。
struct FirstRunView: View {
    enum Action: Equatable {
        case skip, restore, importSchedule, addManually, startTeaching, startLearning
    }

    let supportsTeaching: Bool
    let initialCalibration: Bool
    let teaching: Bool
    let preferredAction: Action?
    let onAction: (Action) -> Void

    @Environment(PreviewStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.campusSuppressMotion) private var suppressMotion
    @State private var showingCalibration = false

    init(supportsTeaching: Bool = false, initialCalibration: Bool = false, teaching: Bool = false,
         preferredAction: Action? = nil, onAction: @escaping (Action) -> Void) {
        self.supportsTeaching = supportsTeaching
        self.initialCalibration = initialCalibration
        self.teaching = teaching
        self.preferredAction = preferredAction
        self.onAction = onAction
    }

    private var calibrating: Bool { initialCalibration || showingCalibration }

    var body: some View {
        NavigationStack {
            Group {
                if calibrating {
                    if let term = store.termContents[store.activeTermID] {
                        FirstRunCalibration(termID: store.activeTermID, term: term, teaching: teaching,
                                            preferredAction: preferredAction, onAction: onAction)
                    } else {
                        ContentUnavailableView("暂时无法读取学期", systemImage: "calendar.badge.exclamationmark",
                            description: Text("请返回课表，先检查「设置」里的学期信息。"))
                    }
                } else {
                    welcome
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DesignSystem.inkCanvas)
            .navigationTitle(calibrating ? (teaching ? "授课安排" : "上课安排") : "课间册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showingCalibration && !initialCalibration {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("返回", systemImage: "chevron.backward") { setCalibration(false) }
                            .accessibilityIdentifier("firstRun.back")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(initialCalibration ? "取消" : "先看看") { onAction(.skip) }
                        .accessibilityIdentifier("firstRun.skip")
                }
            }
        }
        .environment(\.timeZone, ScheduleRules.calendar.timeZone)
        .environment(\.calendar, ScheduleRules.calendar)
        .tint(DesignSystem.toolbarTint)
        .interactiveDismissDisabled()
    }

    private func setCalibration(_ value: Bool) {
        withAnimation(reduceMotion || suppressMotion ? nil : .easeInOut(duration: 0.2)) {
            showingCalibration = value
        }
    }

    private var welcome: some View {
        let hasCourses = !store.courses.isEmpty
        return ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 0) {
                    if store.showsCharacter {
                        FirstRunScene(appearance: store.appearance)
                    }
                    VStack(spacing: 8) {
                        Text(hasCourses ? "安排你的课表" : "你的第一张课表")
                            .font(.title2.bold()).foregroundStyle(DesignSystem.inkTitle)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("firstRun.title")
                        Text(supportsTeaching ? "上课和授课分开记，随时可以切换。" : "先对好教学周，再把课程装进课表。")
                            .font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 23)
                    .frame(maxWidth: .infinity)
                }
                .background(DesignSystem.inkCard)
                .clipShape(.rect(cornerRadius: 24, style: .continuous))

                VStack(spacing: 0) {
                    role(title: supportsTeaching ? "我上课" : "设置课表", symbol: .graduation,
                         caption: "看课程、记作业、查考试", identifier: "firstRun.student") {
                        if teaching { onAction(.startLearning) }
                        if store.activeRole == .student { setCalibration(true) }
                    }
                    if supportsTeaching {
                        Divider().padding(.leading, 50)
                        role(title: "我授课", symbol: .classroom,
                             caption: "看教学班、备课和批改", identifier: "firstRun.teacher") {
                            if !teaching { onAction(.startTeaching) }
                            if store.activeRole == .teacher { setCalibration(true) }
                        }
                    }
                }
                .padding(.horizontal, 17)
                .background(DesignSystem.inkCard, in: .rect(cornerRadius: 23, style: .continuous))

                Button { onAction(.restore) } label: {
                    Label("恢复已有课表", systemImage: "icloud.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DesignSystem.inkTitle)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(.rect)
                }
                .buttonStyle(CampusPressStyle())
                .accessibilityIdentifier("firstRun.restore")
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
            .frame(maxWidth: 530)
            .frame(maxWidth: .infinity)
        }
    }

    private func role(title: String, symbol: InkSymbol, caption: String, identifier: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                InkBadge(symbol: symbol, size: 36, ink: DesignSystem.inkTitle)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(DesignSystem.inkTitle)
                    Text(caption).font(.subheadline).foregroundStyle(DesignSystem.inkNote)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(DesignSystem.inkNote)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 18)
            .contentShape(.rect)
        }
        .buttonStyle(CampusPressStyle())
        .accessibilityLabel(title)
        .accessibilityHint(caption)
        .accessibilityIdentifier(identifier)
    }
}
