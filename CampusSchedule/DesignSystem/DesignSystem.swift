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
    /// Keep text on paper and use a keyline for emphasis. A selected class never
    /// changes the polarity of its title, room, or course symbol.
    static let inkCanvas = monochrome(light: 0.947, dark: 0.048)
    static let inkCard = monochrome(light: 1, dark: 0.138)
    static let inkFocus = monochrome(light: 1, dark: 0.19)
    static let inkSelected = monochrome(light: 0.912, dark: 0.245)
    static let inkTitle = monochrome(light: 0.075, dark: 0.975)
    static let inkNote = monochrome(light: 0.295, dark: 0.82)

    /// Hair, the cap and the cut-outs of the ink figure retain their original
    /// polarity at night. Only the drawing gets this dimmed paper, never the text.
    static let drawingPaper = monochrome(light: 1, dark: 0.646)
    static let drawingInk = monochrome(light: 0.085, dark: 0.045)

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

/// The paper is opaque so the paper colour used for paths matches their surroundings.
struct CampusDrawingPaper: View {
    var theme: CampusTheme? = nil

    var body: some View {
        ZStack {
            DesignSystem.drawingPaper
            if let theme {
                CampusTexture(theme: theme, ink: DesignSystem.drawingInk)
                    .opacity(0.6)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Keep the drawing and its background together, including in nested sheets.
/// Text, controls and system widget rendering retain their own appearance.
struct CampusPaperScene: View {
    let kind: InkSceneKind
    let appearance: AppearancePreferences
    var response = false
    var cornerRadius: CGFloat = 15

    var body: some View {
        InkScene(kind: kind, persona: appearance.persona, density: appearance.density,
                 ink: DesignSystem.drawingInk, paper: DesignSystem.drawingPaper, response: response)
            .background { CampusDrawingPaper(theme: appearance.theme) }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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

/// 课程颜色一直保存在课表里。切换墨间的配色显示偏好不会覆盖用户选过的颜色。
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

    /// 选色盘和开启配色后的识别标记。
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
                if let room = CourseDisplay.room(course.room) {
                    Label(room, systemImage: "mappin.and.ellipse")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text(CourseDisplay.details(["第 \(course.startPeriod)–\(course.endPeriod) 节", CourseDisplay.teacher(course.teacher)]))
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
