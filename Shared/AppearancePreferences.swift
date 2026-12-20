import Foundation

/// 只展示拥有完整姿态的形象。保留历史原始值以便读取旧偏好和活动。
public enum CampusPersona: String, Codable, Sendable, CaseIterable, Identifiable {
    case girl
    case boy
    case teacher
    case cat

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .girl: "棒球帽女生"
        case .boy: "耳机男生"
        case .teacher: "手持讲义的教师"
        case .cat: "校园小猫"
        }
    }

    public var isAvailable: Bool {
        switch self {
        case .girl, .boy, .cat: true
        case .teacher: false
        }
    }

    /// 缺省形象。与历史版本的行为一致，老用户升级后画面不跳变。
    public static var fallback: CampusPersona { .girl }
}

/// 墨间的纸面纹理与 App 的浅色、深色、跟随系统设置彼此独立。
public enum CampusTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case paper
    case notebook
    case chalkboard

    public var id: String { rawValue }
    public static let collectionName = "墨间"

    public var title: String {
        switch self {
        case .paper: "简洁纸面"
        case .notebook: "校园手账"
        case .chalkboard: "黑板笔记"
        }
    }

    public static var fallback: CampusTheme { .paper }
}

/// 装饰密度。任何密度下都不遮挡课程名、教室、时间与按钮。
public enum DecorationDensity: String, Codable, Sendable, CaseIterable, Identifiable {
    case off
    case light
    case rich

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "关闭"
        case .light: "少量"
        case .rich: "丰富"
        }
    }

    /// 是否显示人物。
    public var showsCharacter: Bool { self != .off }
    public var showsStats: Bool { self == .rich }
    var showsExtras: Bool { self == .rich }
}

/// 互动效果：静态或跟随课表。
public enum InteractionEffects: String, Codable, Sendable, CaseIterable, Identifiable {
    case followSchedule
    case staticOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .followSchedule: "跟随课表"
        case .staticOnly: "静态"
        }
    }
}

/// 外观偏好。不随切换学期丢失。
public struct AppearancePreferences: Codable, Equatable, Sendable {
    public var persona: CampusPersona
    public var theme: CampusTheme
    public var density: DecorationDensity
    public var effects: InteractionEffects
    var allowsCharacterInteraction: Bool { density.showsCharacter && effects == .followSchedule }

    #if targetEnvironment(simulator) || SWIFT_PACKAGE
    static func preview(environment: [String: String]) -> Self {
        .init(
            persona: environment["CAMPUS_PREVIEW_PERSONA"].flatMap(CampusPersona.init(rawValue:)) ?? .fallback,
            theme: environment["CAMPUS_PREVIEW_THEME"].flatMap(CampusTheme.init(rawValue:)) ?? .fallback,
            density: environment["CAMPUS_PREVIEW_DENSITY"].flatMap(DecorationDensity.init(rawValue:)) ?? .light,
            effects: environment["CAMPUS_PREVIEW_EFFECTS"].flatMap(InteractionEffects.init(rawValue:)) ?? .followSchedule
        )
    }
    #endif

    #if targetEnvironment(simulator)
    static var simulatorPreview: Self {
        preview(environment: ProcessInfo.processInfo.environment)
    }
    #endif

    public init(persona: CampusPersona = .fallback,
                theme: CampusTheme = .fallback,
                density: DecorationDensity = .light,
                effects: InteractionEffects = .followSchedule) {
        self.persona = persona.isAvailable ? persona : .fallback
        self.theme = theme
        self.density = density
        self.effects = effects
    }

    private enum LegacyKeys: String, CodingKey { case monochromeTexture }

    /// 只在迁移旧贴纸主题时读上次保存的纸面。再次编码仅保留四个当前字段。
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawTheme = try? container.decode(String.self, forKey: .theme)
        let texture: CampusTheme
        if rawTheme == "blueStickers" {
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            texture = (try? legacy.decode(CampusTheme.self, forKey: .monochromeTexture)) ?? .fallback
        } else {
            texture = rawTheme.flatMap(CampusTheme.init(rawValue:)) ?? .fallback
        }
        self.init(
            persona: (try? container.decode(CampusPersona.self, forKey: .persona)) ?? .fallback,
            theme: texture,
            density: (try? container.decode(DecorationDensity.self, forKey: .density)) ?? .light,
            effects: (try? container.decode(InteractionEffects.self, forKey: .effects)) ?? .followSchedule
        )
    }
}
