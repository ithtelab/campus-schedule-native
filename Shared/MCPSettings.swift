import Foundation

/// 只允许传输有明确取值范围的偏好。这里不接受 UserDefaults 键、课表或任意配置对象。
enum MCPSettingValue: Codable, Equatable, Sendable {
    case text(String), number(Int), flag(Bool)

    init(from decoder: Decoder) throws {
        let source = try decoder.singleValueContainer()
        if let flag = try? source.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? source.decode(Int.self) { self = .number(number) }
        else { self = .text(try source.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var result = encoder.singleValueContainer()
        switch self {
        case .text(let value): try result.encode(value)
        case .number(let value): try result.encode(value)
        case .flag(let value): try result.encode(value)
        }
    }

    func isValid(for key: String) -> Bool {
        switch (key, self) {
        case ("appearance", .text(let s)): ["system", "light", "dark"].contains(s)
        case ("weekDays", .number(let n)): n == 5 || n == 7
        case ("weekLayout", .text(let s)): s == "grid" || s == "list"
        case ("courseColors", .flag): true
        case ("reminderMinutes", .number(let n)): [5, 10, 15, 30].contains(n)
        case ("endReminderMinutes", .number(let n)): [0, 1, 3, 5].contains(n)
        default: false
        }
    }
}

typealias MCPPreferences = [String: MCPSettingValue]

struct MCPSettingsChange: Sendable, Equatable, Identifiable {
    let id: String
    let before: MCPSettingValue
    let after: MCPSettingValue

    var reversed: Self { Self(id: id, before: after, after: before) }

    /// Reminders have fallible storage. Commit them first so a failed save never changes display preferences.
    static func commit(_ changes: [Self], current: MCPPreferences,
                       saveReminders: (Int?, Int?) throws -> Void,
                       saveDisplay: (MCPPreferences) -> Void) throws {
        guard !changes.isEmpty else { throw MCPSettingsSession.Failure.noChanges }
        var display = MCPPreferences()
        var lead: Int?, end: Int?
        for change in changes {
            guard change.before == current[change.id] else { throw MCPSettingsSession.Failure.stale }
            guard change.after.isValid(for: change.id) else { throw MCPSettingsSession.Failure.invalidValue }
            switch (change.id, change.after) {
            case ("reminderMinutes", .number(let value)): lead = value
            case ("endReminderMinutes", .number(let value)): end = value
            default: display[change.id] = change.after
            }
        }
        if lead != nil || end != nil { try saveReminders(lead, end) }
        if !display.isEmpty { saveDisplay(display) }
    }
}

/// 仅在本人核对后由 App 取出变更。手机直连和电脑文件共用同一授权检查。
struct MCPSettingsSession: Sendable {
    static let displayKeys = ["appearance", "weekDays", "weekLayout", "courseColors"]
    static let reminderKeys = ["reminderMinutes", "endReminderMinutes"]
    static let lifetime = 30 * 60
    static let maximumProposalBytes = 16 * 1024

    enum Failure: LocalizedError, Equatable {
        case invalidFile, wrongSession, expired, revoked, forbidden, invalidValue
        case noChanges, alreadyPending, noProposal, stale

        var errorDescription: String? {
            switch self {
            case .invalidFile: "请选择电脑助手生成的修改建议文件（JSON，最大 16 KB）。"
            case .wrongSession: "建议不属于本次授权。请用本次导出的文件重新生成。"
            case .expired: "授权已到期。请重新开启连接。"
            case .revoked: "授权已结束。请重新开启连接。"
            case .forbidden: "建议包含未授权的操作，没有更改任何设置。"
            case .invalidValue: "建议中有不支持的选项，请让助手重新生成。"
            case .noChanges: "建议和当前设置相同，无需修改。"
            case .alreadyPending: "已有一份建议等你核对。"
            case .noProposal: "还没有可应用的修改建议。"
            case .stale: "设置已经变化。为保留最新设置，请重新授权并核对。"
            }
        }
    }

    struct Grant: Encodable, Sendable {
        let format = "kejiance.mcp.session.v1"
        let sessionID: String
        let expiresAt: Int
        let writable: Bool
        let settings: MCPPreferences

        func data() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(self)
        }
    }

    private struct Proposal: Decodable {
        let format: String
        let sessionID: String
        let changes: MCPPreferences
    }

    let grant: Grant
    private(set) var pending: [MCPSettingsChange] = []
    private(set) var revoked = false

    init(current: MCPPreferences, display: Bool, reminders: Bool, writable: Bool, now: Date = .now) throws {
        let keys = (display ? Self.displayKeys : []) + (reminders ? Self.reminderKeys : [])
        var selected = MCPPreferences()
        for key in keys {
            guard let value = current[key], value.isValid(for: key) else { throw Failure.invalidValue }
            selected[key] = value
        }
        grant = Grant(sessionID: UUID().uuidString, expiresAt: Int(now.timeIntervalSince1970) + Self.lifetime,
                      writable: writable && !selected.isEmpty, settings: selected)
    }

    var expiration: Date { Date(timeIntervalSince1970: TimeInterval(grant.expiresAt)) }

    func validate(at now: Date = .now) throws {
        guard !revoked else { throw Failure.revoked }
        let remaining = expiration.timeIntervalSince(now)
        guard remaining > 0, remaining <= Double(Self.lifetime) else { throw Failure.expired }
    }

    mutating func stage(file: Data, now: Date = .now) throws {
        try validate(at: now)
        guard file.count <= Self.maximumProposalBytes,
              let json = try? MCPJSON.parse(file) as? [String: Any],
              Set(json.keys) == ["format", "sessionID", "changes"],
              let proposal = try? JSONDecoder().decode(Proposal.self, from: file),
              proposal.format == "kejiance.mcp.proposal.v1" else { throw Failure.invalidFile }
        guard proposal.sessionID == grant.sessionID else { throw Failure.wrongSession }
        try stage(changes: proposal.changes, now: now)
    }

    mutating func stage(changes: MCPPreferences, now: Date = .now) throws {
        try validate(at: now)
        guard grant.writable else { throw Failure.forbidden }
        guard pending.isEmpty else { throw Failure.alreadyPending }
        guard changes.keys.allSatisfy({ grant.settings[$0] != nil }) else { throw Failure.forbidden }
        guard changes.allSatisfy({ $0.value.isValid(for: $0.key) }) else { throw Failure.invalidValue }
        let items = (Self.displayKeys + Self.reminderKeys).compactMap { key -> MCPSettingsChange? in
            guard let before = grant.settings[key], let after = changes[key], before != after else { return nil }
            return MCPSettingsChange(id: key, before: before, after: after)
        }
        guard !items.isEmpty else { throw Failure.noChanges }
        pending = items
    }

    /// 一次授权只能确认一份。保留在预览期间发生的手动编辑或同步变更。
    mutating func approve(current: MCPPreferences, now: Date = .now) throws -> [MCPSettingsChange] {
        try validate(at: now)
        guard !pending.isEmpty else { throw Failure.noProposal }
        defer { revoke() }
        guard grant.settings.allSatisfy({ current[$0.key] == $0.value }) else { throw Failure.stale }
        return pending
    }

    mutating func revoke() {
        pending.removeAll()
        revoked = true
    }
}
