import Foundation
import Testing
@testable import ScheduleCore

struct MCPSettingsTests {
    typealias Failure = MCPSettingsSession.Failure
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let current: MCPPreferences = [
        "appearance": .text("system"), "weekDays": .number(5), "weekLayout": .text("grid"),
        "courseColors": .flag(false), "reminderMinutes": .number(10), "endReminderMinutes": .number(0)
    ]

    private func start(display: Bool = true, reminders: Bool = false, writable: Bool = true) throws -> MCPSettingsSession {
        try MCPSettingsSession(current: current, display: display, reminders: reminders, writable: writable, now: now)
    }

    private func file(_ id: String, changes: [String: Any], extra: [String: Any] = [:]) throws -> Data {
        let info: [String: Any] = ["format": "kejiance.mcp.proposal.v1", "sessionID": id, "changes": changes]
        return try JSONSerialization.data(withJSONObject: info.merging(extra) { _, new in new })
    }

    @Test func grantsContainOnlyCompleteSelectedGroupsAndNoOtherDefaults() throws {
        var prefs = current
        prefs["privateData"] = .text("do not export")
        for display in [true, false] {
            for reminders in [true, false] {
                let state = try MCPSettingsSession(current: prefs, display: display, reminders: reminders,
                                                   writable: true, now: now)
                let grant = state.grant
                #expect(UUID(uuidString: grant.sessionID) != nil)
                #expect(grant.expiresAt == 1_800_001_800)
                #expect(grant.writable == (display || reminders))
                let expected = (display ? MCPSettingsSession.displayKeys : []) +
                    (reminders ? MCPSettingsSession.reminderKeys : [])
                #expect(Set(grant.settings.keys) == Set(expected))
                let bytes = try grant.data()
                let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                #expect(Set(json.keys) == ["format", "sessionID", "expiresAt", "writable", "settings"])
                #expect(json["format"] as? String == "kejiance.mcp.session.v1")
                #expect(!String(decoding: bytes, as: UTF8.self).contains("do not export"))
                let body = try JSONSerialization.data(withJSONObject: try #require(json["settings"]))
                #expect(try JSONDecoder().decode(MCPPreferences.self, from: body) == grant.settings)
            }
        }
        #expect(throws: Failure.invalidValue) {
            try MCPSettingsSession(current: [:], display: true, reminders: false, writable: true, now: now)
        }
    }

    @Test func typedSettingsOnlyAllowTheUIValues() throws {
        for lead in [5, 10, 15, 30] { #expect(MCPSettingValue.number(lead).isValid(for: "reminderMinutes")) }
        for end in [0, 1, 3, 5] { #expect(MCPSettingValue.number(end).isValid(for: "endReminderMinutes")) }
        var session = try start(reminders: true)
        for (key, bad) in [
            ("appearance", MCPSettingValue.text("other")), ("weekDays", .text("7")), ("weekDays", .number(6)),
            ("weekLayout", .text("calendar")), ("courseColors", .number(1)),
            ("reminderMinutes", .number(0)), ("endReminderMinutes", .number(15))
        ] {
            #expect(throws: Failure.invalidValue) { try session.stage(changes: [key: bad], now: now) }
        }
        #expect(session.pending.isEmpty)
    }

    @Test func readOnlyAndMixedRequestsCannotSneakInAdditionalPreferences() throws {
        var readOnly = try start(writable: false)
        #expect(throws: Failure.forbidden) { try readOnly.stage(changes: ["weekDays": .number(7)], now: now) }
        var session = try start()
        for key in ["reminderMinutes", "remindersEnabled", "termID", "token", "liveEnabled", "cloudSync"] {
            let data = try file(session.grant.sessionID, changes: ["weekDays": 7, key: 15])
            #expect(throws: Failure.forbidden) { try session.stage(file: data, now: now) }
        }
        #expect(throws: Failure.noChanges) { try session.stage(changes: ["weekDays": .number(5)], now: now) }
        #expect(throws: Failure.noChanges) { try session.stage(changes: [:], now: now) }
        #expect(session.pending.isEmpty)
    }

    @Test func unrelatedMalformedAndOversizedFilesFailClosed() throws {
        var state = try start()
        let id = state.grant.sessionID
        let wrong = try file(try start().grant.sessionID, changes: ["weekDays": 7])
        #expect(throws: Failure.wrongSession) { try state.stage(file: wrong, now: now) }
        for data in [Data(), Data("{}".utf8), Data(repeating: 32, count: MCPSettingsSession.maximumProposalBytes + 1),
                     try state.grant.data(), try file(id, changes: ["weekDays": 7], extra: ["approve": true]),
                     try file(id, changes: ["weekDays": 7], extra: ["format": "kejiance.mcp.proposal.v2"]),
                     try file(id, changes: ["courseColors": NSNull()]), try file(id, changes: ["weekLayout": [1, 2]])] {
            #expect(throws: Failure.invalidFile) { try state.stage(file: data, now: now) }
        }
        #expect(state.pending.isEmpty)
        #expect(throws: Failure.noProposal) { try state.approve(current: current, now: now) }
    }

    @Test func duplicateAndEscapedKeysCannotHideAnAdditionalSetting() throws {
        var state = try start()
        let id = state.grant.sessionID
        for changes in [#"{"weekDays":5,"weekDays":7}"#, #"{"weekDays":5,"week\u0044ays":7}"#] {
            let input = #"{"format":"kejiance.mcp.proposal.v1","sessionID":"\#(id)","changes":\#(changes)}"#
            #expect(throws: Failure.invalidFile) { try state.stage(file: Data(input.utf8), now: now) }
        }
        #expect(state.pending.isEmpty)
        let nested = String(repeating: "[", count: 33) + String(repeating: "]", count: 33)
        #expect(throws: MCPJSON.Invalid.self) { try MCPJSON.parse(Data(nested.utf8)) }
        let valid = #"{"name":"a:\":b","meta":[{"flag":true},{"flag":false}]}"#
        #expect(try MCPJSON.parse(Data(valid.utf8)) is [String: Any])
    }

    @Test func proposalIsVisibleOrderedAndSingleUseWithExplicitApproval() throws {
        var session = try start(reminders: true)
        let data = try file(session.grant.sessionID, changes: ["reminderMinutes": 15, "weekDays": 7,
                                                               "appearance": "system", "courseColors": true])
        try session.stage(file: data, now: now)
        let preview = session.pending
        #expect(preview.map(\.id) == ["weekDays", "courseColors", "reminderMinutes"])
        #expect(preview.map(\.before) == [.number(5), .flag(false), .number(10)])
        #expect(preview.map(\.after) == [.number(7), .flag(true), .number(15)])
        #expect(session.grant.settings == current)
        #expect(throws: Failure.alreadyPending) { try session.stage(changes: ["appearance": .text("dark")], now: now) }
        #expect(try session.approve(current: current, now: now.addingTimeInterval(1799)) == preview)
        #expect(session.pending.isEmpty && session.revoked)
        #expect(throws: Failure.revoked) { try session.stage(file: data, now: now) }
        #expect(throws: Failure.revoked) { try session.approve(current: current, now: now) }
    }

    @Test func checksTimeAndRevocationBeforeBothPreviewAndConfirmation() throws {
        var state = try start()
        let request: MCPPreferences = ["weekLayout": .text("list")]
        let deadline = state.expiration
        #expect(throws: Failure.expired) { try state.stage(changes: request, now: deadline) }
        #expect(throws: Failure.expired) { try state.stage(changes: request, now: now.addingTimeInterval(-2)) }
        try state.stage(changes: request, now: now)
        #expect(throws: Failure.expired) { try state.approve(current: current, now: deadline) }
        state.revoke()
        #expect(state.pending.isEmpty)
        #expect(throws: Failure.revoked) { try state.approve(current: current, now: now) }
    }

    @Test func scopedChangesInvalidateStaleProposalButUnrelatedChangesAreKept() throws {
        for scoped in [true, false] {
            var session = try start()
            try session.stage(changes: ["weekLayout": .text("list")], now: now)
            var live = current
            if scoped { live["weekDays"] = .number(7) }
            else { live["endReminderMinutes"] = .number(1) }
            if scoped {
                #expect(throws: Failure.stale) { try session.approve(current: live, now: now) }
            } else {
                #expect(try session.approve(current: live, now: now).map(\.id) == ["weekLayout"])
            }
            #expect(session.revoked)
        }
    }

    @Test func failedReminderWriteStopsDisplayChangesAndUndoPreservesLaterEdits() throws {
        var session = try start(reminders: true)
        try session.stage(changes: ["weekDays": .number(7), "endReminderMinutes": .number(3)], now: now)
        let authorized = try session.approve(current: current, now: now)
        var prefs = current
        var calls: [String] = []
        func apply(_ items: [MCPSettingsChange], failing: Bool = false) throws {
            try MCPSettingsChange.commit(items, current: prefs) { lead, end in
                calls.append("reminders")
                #expect(lead == nil)
                if failing { throw CocoaError(.fileWriteNoPermission) }
                if let end { prefs["endReminderMinutes"] = .number(end) }
            } saveDisplay: { display in
                calls.append("display")
                #expect(Set(display.keys) == ["weekDays"])
                prefs.merge(display) { _, value in value }
            }
        }
        #expect(throws: CocoaError.self) { try apply(authorized, failing: true) }
        #expect(prefs == current)
        #expect(calls == ["reminders"])
        try apply(authorized)
        #expect(calls == ["reminders", "reminders", "display"])
        #expect(prefs["weekDays"] == .number(7) && prefs["endReminderMinutes"] == .number(3))
        let undo = authorized.map(\.reversed)
        prefs["endReminderMinutes"] = .number(5)
        #expect(throws: Failure.stale) { try apply(undo) }
        #expect(prefs["weekDays"] == .number(7) && prefs["endReminderMinutes"] == .number(5))
        prefs["endReminderMinutes"] = .number(3)
        try apply(undo)
        #expect(prefs == current)
    }
}
