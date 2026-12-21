import SwiftUI

struct WidgetGuideView: View {
    private enum Location: String {
        case home, lock
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var location = Location.home

    var body: some View {
        VStack(spacing: 0) {
            Picker("添加位置", selection: $location) {
                Text("桌面").tag(Location.home)
                Text("锁屏").tag(Location.lock)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.widgets.location")
            .padding(.horizontal, DesignSystem.spacing)
            .padding(.vertical, 10)
            .frame(maxWidth: 620)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    instructions
                    catalog
                    liveActivityNote
                }
                .padding(.horizontal, DesignSystem.spacing)
                .padding(.top, 6)
                .padding(.bottom, 26)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(location)
        }
        .background(DesignSystem.inkCanvas)
        .navigationTitle("桌面与锁屏")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(location == .home ? "添加到主屏幕" : "添加到锁定屏幕")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !typeSize.isAccessibilitySize { silhouettes }
            }
            if location == .home {
                step(1, "长按主屏幕空白处，轻点左上角的「编辑」。")
                step(2, "选择「添加小组件」，搜索「课间册」。")
                step(3, "左右滑动选择样式，轻点「添加小组件」，再点「完成」。")
            } else {
                step(1, "长按锁定屏幕，轻点「自定义」，选择锁定屏幕。")
                step(2, "点时钟上方的日期可添加行内组件。想放圆形或矩形，点时钟下方的组件区。")
                step(3, "找到「课间册」，轻点要添加的组件，收起列表后点「完成」。")
            }
        }
        .padding(16)
        .background(DesignSystem.inkCard, in: .rect(cornerRadius: DesignSystem.cornerRadius))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings.widgets.steps.\(location.rawValue)")
    }

    /// 只画系统提供的三种外形，避免把示例内容误认为用户的真实日程。
    private var silhouettes: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if location == .home {
                RoundedRectangle(cornerRadius: 3).frame(width: 11, height: 11)
                RoundedRectangle(cornerRadius: 3).frame(width: 23, height: 11)
                RoundedRectangle(cornerRadius: 5).frame(width: 23, height: 23)
            } else {
                Capsule().frame(width: 19, height: 4)
                Circle().frame(width: 14, height: 14)
                RoundedRectangle(cornerRadius: 4).frame(width: 28, height: 14)
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func step(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(index)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .accessibilityLabel("第 \(index) 步")
            Text(text).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var catalog: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选哪种小组件").font(.headline).accessibilityAddTraits(.isHeader)
            Text(location == .home ? "都支持小号和中号，课表还可选大号。" : "都支持行内、圆形和矩形。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                row("course", .classroom, "当前与下一节课", location == .home
                    ? "查看时间和教室。中号最多再显示一节课，大号最多再显示三节。"
                    : "圆形看上下课时间，矩形还显示课名和教室。")
                Divider()
                row("smart", .task, "智能课间", location == .home
                    ? "从课程、考试、待办和纪念事件中选出眼下最重要的一项。可跟随当前身份，也可固定一份课表。"
                    : "默认只显示课程和考试。编辑组件后，可加入待办和纪念事件。")
                Divider()
                row("role", .graduation, "指定身份课表", location == .home
                    ? "长按编辑，指定「我上课」或「我授课」，单独看课程或最近考试。切换身份时这张组件保持不变。"
                    : "在自定义锁屏时轻点组件，选择要看的身份与内容。教学班和备课备注仅在 App 内显示。")
                Divider()
                row("exam", .exam, "最近考试", location == .home
                    ? "查看开考时间、考场和座位。开考后显示结束时间。"
                    : "圆形看开考或结束时间。要看考场和座位，请选矩形。")
                Divider()
                row("milestone", .milestone, "纪念事件", location == .home
                    ? "看还剩几天，或已经过去多久。长按组件，选「编辑小组件」可指定事件。"
                    : "圆形看天数，矩形还能看日期。在自定义锁屏时轻点已添加的组件，可指定事件。")
            }
            .padding(.horizontal, 16)
            .background(DesignSystem.inkCard, in: .rect(cornerRadius: DesignSystem.cornerRadius))
        }
    }

    private func row(_ id: String, _ symbol: InkSymbol, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            InkBadge(symbol: symbol, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.widgets.\(id)")
    }

    private var liveActivityNote: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("课程实时活动").font(.subheadline.weight(.semibold))
            Text("回到「设置」，在「提醒与实时活动」中单独开启。无需添加小组件就能在锁屏上看上课进度。支持灵动岛的机型还会同步显示。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.widgets.activities")
    }
}
