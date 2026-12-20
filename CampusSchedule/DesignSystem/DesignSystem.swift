import SwiftUI

enum DesignSystem {
    static let accent = Color.primary
    // Keep the native white switch thumb visible in both appearances.
    static let switchTint = Color(uiColor: UIColor { traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 0.58 : 0.12, alpha: 1)
    })
    static let toolbarTint = Color.primary
    static let background = Color(uiColor: .systemBackground)
    static let surface = Color(uiColor: .secondarySystemBackground)
    static let paper = Color(uiColor: .systemBackground)
    /// 墨间以灰阶分开画布、纸面和焦点卡。焦点卡在两种模式中都使用白字。
    static let inkCanvas = monochrome(light: 0.947, dark: 0)
    static let inkCard = monochrome(light: 1, dark: 0.106)
    static let inkFocus = monochrome(light: 0.118, dark: 0.133)

    private static func monochrome(light: CGFloat, dark: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(white: traits.userInterfaceStyle == .dark ? dark : light, alpha: 1)
        })
    }
    static let inverse = Color(uiColor: .systemBackground)
    static let rule = Color.primary.opacity(0.16)
    static let muted = Color.secondary
    static let spacing: CGFloat = 20
    static let cornerRadius: CGFloat = 18
    static func hand(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
        .custom("MaShanZheng-Regular", size: size, relativeTo: style)
    }
}

/// 透明纹理层，深底上的线条可单独换成白色。
struct CampusTexture: View {
    let theme: CampusTheme
    var ink: Color = .primary
    var isSwatch = false

    var body: some View {
        if theme != .paper {
            Canvas { context, size in
                guard size.width >= 24, size.height >= 24 else { return }
                var lines = Path()
                switch theme {
                case .paper:
                    return
                case .notebook:
                    let step: CGFloat = isSwatch ? 7 : 22
                    for y in stride(from: step, to: size.height, by: step) {
                        lines.move(to: CGPoint(x: 0, y: y))
                        lines.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    let margin: CGFloat = isSwatch ? 9 : 16
                    lines.move(to: CGPoint(x: margin, y: 0))
                    lines.addLine(to: CGPoint(x: margin, y: size.height))
                case .chalkboard:
                    let inset: CGFloat = isSwatch ? 4 : 7
                    let radius: CGFloat = isSwatch ? 5 : 15
                    lines.addRoundedRect(in: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset),
                                         cornerSize: CGSize(width: radius, height: radius))
                    let y = size.height - inset - 4
                    lines.move(to: CGPoint(x: size.width * 0.54, y: y))
                    lines.addLine(to: CGPoint(x: size.width * 0.76, y: y))
                }
                context.stroke(lines, with: .color(ink), lineWidth: 0.85)
            }
            .opacity(isSwatch ? 0.48 : theme == .notebook ? 0.075 : 0.22)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }
}

struct CampusThemeSurface: View {
    let theme: CampusTheme
    var density: DecorationDensity = .light
    var isSwatch = false

    var body: some View {
        let darkSample = isSwatch && theme == .chalkboard
        ZStack {
            if isSwatch {
                if darkSample { Color(white: 0.18) } else { Color(white: 0.96) }
            } else {
                DesignSystem.inkCard
                if theme == .chalkboard { Color.primary.opacity(0.055) }
            }
            CampusTexture(theme: theme, ink: isSwatch ? (darkSample ? .white : .black) : .primary,
                          isSwatch: isSwatch)
                .opacity(isSwatch || density.showsCharacter ? 1 : 0.65)
            if isSwatch && theme == .paper {
                InkBadge(symbol: .classroom, size: 22)
                    .environment(\.colorScheme, .light)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 课程配色。
///
/// 课表整体是黑白手绘风格，因此颜色只作为**识别辅助**而不是主色：
/// 卡片用很低的透明度着色，左侧一条窄色条承担区分，正文始终用主文字色。
/// 这样深浅色模式下对比度都够，也不会把界面变成色块拼贴。
enum CourseColor: String, CaseIterable, Codable {
    case blue, purple, orange, green, pink, indigo, brown, teal

    var name: String {
        switch self {
        case .blue: "海蓝"
        case .purple: "鸢紫"
        case .orange: "暖橙"
        case .green: "青绿"
        case .pink: "玫粉"
        case .indigo: "靛蓝"
        case .brown: "赭石"
        case .teal: "湖蓝"
        }
    }

    /// 左侧色条与进行中状态使用的高饱和色。
    var accentColor: Color {
        switch self {
        case .blue: Color(red: 0.29, green: 0.56, blue: 0.89)
        case .purple: Color(red: 0.58, green: 0.44, blue: 0.86)
        case .orange: Color(red: 0.91, green: 0.58, blue: 0.24)
        case .green: Color(red: 0.35, green: 0.71, blue: 0.46)
        case .pink: Color(red: 0.89, green: 0.48, blue: 0.60)
        case .indigo: Color(red: 0.42, green: 0.47, blue: 0.85)
        case .brown: Color(red: 0.69, green: 0.54, blue: 0.42)
        case .teal: Color(red: 0.28, green: 0.68, blue: 0.70)
        }
    }

    /// 卡片底色。透明度按外观调整：浅色下需要更淡，深色下需要更亮才看得出。
    func fill(for scheme: ColorScheme) -> Color {
        accentColor.opacity(scheme == .dark ? 0.26 : 0.14)
    }

    /// 卡片描边，跟随底色但稍强一点。
    func border(for scheme: ColorScheme) -> Color {
        accentColor.opacity(scheme == .dark ? 0.42 : 0.30)
    }

    /// 已结束课程的底色：进一步压暗，弱化但不消失。
    func endedFill(for scheme: ColorScheme) -> Color {
        accentColor.opacity(scheme == .dark ? 0.12 : 0.06)
    }

    /// 兼容旧调用点。
    var tint: Color { accentColor }
}

struct CourseCard: View {
    let course: DemoCourse

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(course.startTime).font(.headline.monospacedDigit())
                Text(course.endTime).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(minWidth: 48, alignment: .leading)

            RoundedRectangle(cornerRadius: 2)
                .fill(Color.primary)
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 9) {
                Text(course.title).font(.headline).foregroundStyle(.primary)
                Label(course.room, systemImage: "mappin.and.ellipse")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("第 \(course.startPeriod)–\(course.endPeriod) 节 · \(course.teacher)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(18)
        .fixedSize(horizontal: false, vertical: true)
        .background(DesignSystem.surface, in: RoundedRectangle(cornerRadius: DesignSystem.cornerRadius))
        .contentShape(Rectangle())
    }
}
