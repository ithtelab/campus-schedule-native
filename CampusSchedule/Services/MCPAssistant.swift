import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

extension PreviewStore {
    func saveAssistantReminderTimes(_ lead: Int?, _ endLead: Int?) throws {
        guard !storageReadOnly, pendingCloudConflict == nil, !needsCloudRestoreUploadConfirmation else {
            throw AcademicEditFailure("请先在「数据与同步」核对本机存储和 iCloud 状态。本次未做修改。")
        }
        guard commitBatch({
            if let lead { reminderMinutes = lead }
            if let endLead { self.endLead = endLead }
        }) else { throw AcademicEditFailure("保存失败，已保留原设置。") }
    }
}

/// 一屏一次授权。网络回调只能产生待核对的建议，无权接触 PreviewStore 或 UserDefaults。
@MainActor @Observable
final class MCPAssistant {
    enum Connection: Hashable { case local, desktop }

    private(set) var session: MCPSettingsSession?
    private(set) var connection: Connection = .local
    private(set) var port: UInt16?
    private(set) var requestCount = 0
    private(set) var checking = false
    private(set) var reading = false
    var message: String?
    var issue: String?
    @ObservationIgnored private var token = ""
    @ObservationIgnored private var listener: MCPLoopbackListener?
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var expirationTask: Task<Void, Never>?

    var address: String? { port.map { "http://127.0.0.1:\($0)/mcp" } }
    var pending: [MCPSettingsChange] { session?.pending ?? [] }

    func start(_ connection: Connection, current: MCPPreferences, display: Bool, reminders: Bool, writable: Bool) {
        guard foreground, session == nil else { return }
        self.connection = connection
        message = nil
        issue = nil
        requestCount = 0
        do {
            let new = try MCPSettingsSession(current: current, display: display, reminders: reminders, writable: writable)
            session = new
            let id = new.grant.sessionID
            expirationTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, new.expiration.timeIntervalSinceNow)))
                guard !Task.isCancelled, let self, self.session?.grant.sessionID == id else { return }
                self.stop(message: "30 分钟授权已到期，未确认的建议已清除。")
            }
            guard connection == .local else { return }
            token = UUID().uuidString + UUID().uuidString
            let server = MCPLoopbackListener()
            listener = server
            try server.start(token: token) { [weak self] port in
                guard let self, self.session?.grant.sessionID == id else { return }
                self.port = port
            } onFailure: { [weak self] in
                guard let self, self.session?.grant.sessionID == id else { return }
                self.stop()
                self.issue = "本机连接已中断，请重试或使用电脑助手。"
            } handle: { [weak self] data in
                guard let self, self.session?.grant.sessionID == id else { return .error(403) }
                return self.receive(data)
            }
        } catch {
            stop()
            issue = (error as? MCPSettingsSession.Failure)?.localizedDescription ?? "无法开启本机连接，请重试。"
        }
    }

    func stop(message: String? = nil) {
        session?.revoke()
        session = nil
        listener?.stop()
        listener = nil
        expirationTask?.cancel()
        expirationTask = nil
        token = ""
        port = nil
        checking = false
        reading = false
        self.message = message
        issue = nil
    }

    func updateActivity(active: Bool, inBackground: Bool) {
        foreground = active
        guard let session else { return }
        if connection == .local && inBackground {
            stop(message: "已随 App 进入后台关闭本机直连。")
        } else if (try? session.validate()) == nil {
            stop(message: "授权已到期，请重新开启。")
        }
    }

    func copyConnectionInfo(credential: Bool) {
        guard foreground, let session, (try? session.validate()) != nil, let address else { return }
        let validUntil = min(session.expiration, Date.now.addingTimeInterval(90))
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: credential ? token : address]],
                                      options: [.localOnly: true, .expirationDate: validUntil])
        message = credential ? "令牌已复制，仅在本机短暂保留。" : "本机地址已复制。"
    }

    func checkConnection() async {
        guard !checking, let grant = session?.grant, let port, foreground else { return }
        checking = true
        let success = await MCPLoopbackCheck.check(port: port, token: token, readable: !grant.settings.isEmpty,
                                                  writable: grant.writable)
        guard grant.sessionID == session?.grant.sessionID else { return }
        checking = false
        message = success ? "已通过本机连接读取工具清单，权限与选择一致。" : "没有收到正确的工具清单，请重新开启连接。"
    }

    private func receive(_ data: Data) -> LoopbackHTTP.Reply {
        guard foreground, let active = session, (try? active.validate()) != nil else { return .error(403) }
        requestCount += 1
        let reply = LocalMCPProtocol.respond(to: data, settings: active.grant.settings,
                                             writable: active.grant.writable) { changes in
            var updated = active
            try updated.stage(changes: changes)
            session = updated
            issue = nil
            message = nil
            return "建议已送达课间册，等待本人确认。尚未修改任何设置。"
        }
        switch reply {
        case .accepted: return .accepted
        case .json(let bytes): return .json(bytes)
        }
    }

    func importFile(_ url: URL) async {
        guard !Task.isCancelled, connection == .desktop, let id = session?.grant.sessionID, !reading else { return }
        reading = true
        defer { if id == session?.grant.sessionID { reading = false } }
        do {
            let bytes = try await Task.detached(priority: .userInitiated) {
                try ScheduleFileReader.data(from: url, limit: MCPSettingsSession.maximumProposalBytes,
                                            tooLarge: "建议文件不能超过 16 KB。")
            }.value
            guard !Task.isCancelled, id == session?.grant.sessionID else { return }
            review(bytes)
        } catch {
            guard !Task.isCancelled, id == session?.grant.sessionID else { return }
            issue = "无法读取建议。请选择已下载到本机的 JSON 文件，大小不超过 16 KB。"
        }
    }

    func review(_ data: Data) {
        guard connection == .desktop, var active = session else { return }
        do {
            try active.stage(file: data)
            session = active
            message = nil
            issue = nil
        } catch {
            issue = error.localizedDescription
        }
    }

    func approve(current: MCPPreferences) throws -> [MCPSettingsChange] {
        guard foreground, var active = session else { throw MCPSettingsSession.Failure.revoked }
        defer { stop() }
        return try active.approve(current: current)
    }
}
