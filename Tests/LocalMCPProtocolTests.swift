import Foundation
import Testing
@testable import ScheduleCore

struct LocalMCPProtocolTests {
    private typealias Object = [String: Any]
    private typealias Preferences = [String: MCPSettingValue]
    private let appearance: Preferences = ["appearance": .text("light"), "weekDays": .number(5),
                                           "weekLayout": .text("grid"), "courseColors": .flag(true)]
    private let reminders: Preferences = ["reminderMinutes": .number(10), "endReminderMinutes": .number(3)]
    private let modern: Object = ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                                  "io.modelcontextprotocol/clientCapabilities": Object()]

    private func request(_ method: String, _ params: Object = [:], settings: Preferences = [:],
                         writable: Bool = false, propose: (Preferences) throws -> String = { _ in
                             Issue.record("没有权限或参数无效的请求不应调用提议处理器")
                             return ""
                         }) throws -> Object {
        let body: Object = ["jsonrpc": "2.0", "id": "local-1", "method": method, "params": params]
        let reply = LocalMCPProtocol.respond(to: try JSONSerialization.data(withJSONObject: body),
                                             settings: settings, writable: writable, propose: propose)
        let object = try decoded(reply)
        #expect(object["id"] as? String == "local-1")
        return object
    }

    private func decoded(_ reply: LocalMCPProtocol.Reply) throws -> Object {
        guard case let .json(data) = reply else { Issue.record("请求应有 JSON-RPC 响应"); return [:] }
        let parsed = try JSONSerialization.jsonObject(with: data)
        let object = try #require(parsed as? Object)
        #expect(object["jsonrpc"] as? String == "2.0")
        #expect((object["error"] == nil) != (object["result"] == nil))
        return object
    }

    private func errorCode(_ response: Object) -> Int? { (response["error"] as? Object)?["code"] as? Int }
    private func result(_ response: Object) throws -> Object { try #require(response["result"] as? Object) }

    @Test func legacyHandshakeAndPing() throws {
        for version in ["2025-03-26", "2025-06-18", "2025-11-25", "2030-01-01"] {
            let initialized = try result(request("initialize", [
                "protocolVersion": version, "clientInfo": ["name": "client", "version": "1.0"], "capabilities": Object()
            ]))
            #expect(initialized["protocolVersion"] as? String == (version == "2030-01-01" ? "2025-11-25" : version))
            #expect((initialized["capabilities"] as? Object)?["tools"] is Object)
            #expect(initialized["serverInfo"] is Object)
        }
        #expect(try errorCode(request("initialize")) == -32602)
        #expect(try result(request("ping")).isEmpty)
        let reply = LocalMCPProtocol.respond(to: Data(#"{"jsonrpc":"2.0","id":0,"method":"ping"}"#.utf8),
                                             settings: [:], writable: false) { _ in "" }
        #expect(try decoded(reply)["id"] as? Int == 0)
    }

    @Test func notificationNeverProposes() {
        let bodies = [
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","method":"tools/call","params":{"name":"propose_settings","arguments":{"weekDays":7}}}"#
        ]
        for body in bodies {
            let reply = LocalMCPProtocol.respond(to: Data(body.utf8), settings: appearance, writable: true) { _ in
                Issue.record("通知触发了提议")
                return ""
            }
            guard case .accepted = reply else { Issue.record("通知不得返回响应体"); continue }
        }
    }

    @Test func modernRequestsAreIndependent() throws {
        let list = try result(request("tools/list", ["_meta": modern]))
        #expect(list["resultType"] as? String == "complete")
        #expect(list["cacheScope"] as? String == "private")
        #expect(list["ttlMs"] as? Int == 0)
        let discovery = try result(request("server/discover", ["_meta": modern]))
        #expect(discovery["supportedVersions"] as? [String] == LocalMCPProtocol.supportedVersions)
        #expect((discovery["_meta"] as? Object)?["io.modelcontextprotocol/serverInfo"] is Object)
        let call = try result(request("tools/call", ["_meta": modern, "name": "read_settings"], settings: reminders))
        #expect(call["resultType"] as? String == "complete")
        #expect(try errorCode(request("server/discover")) == -32602)
        var meta = modern
        meta["io.modelcontextprotocol/protocolVersion"] = "2030-01-01"
        let unsupported = try request("ping", ["_meta": meta])
        #expect(errorCode(unsupported) == -32022)
        let details = (unsupported["error"] as? Object)?["data"] as? Object
        #expect(details?["requested"] as? String == "2030-01-01")
        #expect(details?["supported"] as? [String] == LocalMCPProtocol.supportedVersions)
        meta = modern
        meta["io.modelcontextprotocol/clientCapabilities"] = nil
        #expect(try errorCode(request("tools/list", ["_meta": meta])) == -32602)
    }

    @Test func malformedRequests() throws {
        let invalid: [(String, Int, Int?)] = [
            ("{", -32700, nil), ("[]", -32600, nil), ("null", -32600, nil),
            (#"{"jsonrpc":"1.0","id":1,"method":"ping"}"#, -32600, 1),
            (#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#, -32600, nil),
            (#"{"jsonrpc":"2.0","id":true,"method":"ping"}"#, -32600, nil),
            (#"{"jsonrpc":"2.0","id":1.5,"method":"ping"}"#, -32600, nil),
            (#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":[]}"#, -32602, 2),
            (String(repeating: " ", count: LocalMCPProtocol.maxBodyBytes + 1), -32600, nil)
        ]
        for (raw, code, id) in invalid {
            let reply = LocalMCPProtocol.respond(to: Data(raw.utf8), settings: [:], writable: false) { _ in "" }
            let object = try decoded(reply)
            #expect(errorCode(object) == code)
            #expect(object["id"] as? Int == id)
        }
        #expect(try errorCode(request("courses/read")) == -32601)
        #expect(try errorCode(request("tools/list", ["cursor": "missing"])) == -32602)
        #expect(try errorCode(request("tools/call", ["name": "courses"])) == -32602)
        #expect(try errorCode(request("tools/call", ["name": "get_template", "arguments": [1]])) == -32602)
    }

    @Test func ambiguousOrOvernestedInputNeverReachesProposal() throws {
        let nested = String(repeating: "[", count: 128) + "1" + String(repeating: "]", count: 128)
        for argument in [#""weekDays":5,"weekDays":7"#, #""weekDays":5,"week\u0044ays":7"#, "\"weekDays\":\(nested)"] {
            let raw = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"propose_settings","arguments":{\#(argument)}}}"#
            let reply = LocalMCPProtocol.respond(to: Data(raw.utf8), settings: appearance, writable: true) { _ in
                Issue.record("重复键或嵌套过深的输入不能产生提议")
                return ""
            }
            #expect(try errorCode(decoded(reply)) == -32700)
        }
    }

    @Test func listAndReadUseOnlyCurrentScope() throws {
        func list(_ settings: Preferences, _ writable: Bool) throws -> [Object] {
            let response = try result(request("tools/list", settings: settings, writable: writable))
            return try #require(response["tools"] as? [Object])
        }
        let empty = try list([:], true)
        #expect(empty.compactMap { $0["name"] as? String } == ["get_template"])
        let readOnly = try list(appearance, false)
        #expect(readOnly.compactMap { $0["name"] as? String } == ["get_template", "read_settings"])
        let tools = try list(reminders, true)
        let propose = try #require(tools.first { $0["name"] as? String == "propose_settings" })
        let schema = try #require(propose["inputSchema"] as? Object)
        #expect(schema["additionalProperties"] as? Bool == false)
        #expect(schema["minProperties"] as? Int == 1)
        let properties = try #require(schema["properties"] as? Object)
        #expect(Set(properties.keys) == Set(reminders.keys))
        #expect((properties["reminderMinutes"] as? Object)?["enum"] as? [Int] == [5, 10, 15, 30])
        let end = try #require((properties["endReminderMinutes"] as? Object)?["description"] as? String)
        #expect(end.contains("0 表示下课时，不改变提醒开关"))
        let read = try result(request("tools/call", ["name": "read_settings"],
                                      settings: appearance.merging(["token": .text("private")]) { $1 }))
        let object = try #require(read["structuredContent"] as? Object)
        #expect(Set(object.keys) == Set(appearance.keys))
        let text = try #require((read["content"] as? [Object])?.first?["text"] as? String)
        #expect(try JSONDecoder().decode(Preferences.self, from: Data(text.utf8)) == appearance)
        #expect(try errorCode(request("tools/call", ["name": "read_settings"])) == -32602)
        let write: Object = ["name": "propose_settings", "arguments": ["weekDays": 7]]
        #expect(try errorCode(request("tools/call", write, settings: appearance)) == -32602)
    }

    @Test func proposalsValidateWholePatchBeforeCallback() throws {
        let invalid: [Object] = [
            [:], ["weekDays": 6], ["weekDays": "7"], ["courseColors": 0], ["appearance": "automatic"],
            ["weekLayout": "table"], ["courseColors": NSNull()], ["weekDays": 7, "reminderMinutes": 15],
            ["weekDays": 7, "token": "abc"], ["weekDays": 7, "changes": ["weekLayout": "list"]]
        ]
        for values in invalid {
            let call = try result(request("tools/call", ["name": "propose_settings", "arguments": values],
                                          settings: appearance, writable: true))
            #expect(call["isError"] as? Bool == true)
        }
        let all = appearance.merging(reminders) { $1 }
        let valid: Object = ["appearance": "dark", "weekLayout": "list", "weekDays": 7, "courseColors": false,
                             "reminderMinutes": 15, "endReminderMinutes": 0]
        var calls: [Preferences] = []
        let call = try result(request("tools/call", ["name": "propose_settings", "arguments": valid],
                                      settings: all, writable: true) { values in
            calls.append(values)
            return "等待手机确认"
        })
        #expect(calls == [["appearance": .text("dark"), "weekLayout": .text("list"), "weekDays": .number(7),
                           "courseColors": .flag(false), "reminderMinutes": .number(15), "endReminderMinutes": .number(0)]])
        #expect(call["isError"] as? Bool == false)
        #expect((call["content"] as? [Object])?.first?["text"] as? String == "等待手机确认")
        struct Pending: LocalizedError { var errorDescription: String? { "已有待确认提议" } }
        let rejected = try result(request("tools/call", ["name": "propose_settings", "arguments": valid],
                                          settings: all, writable: true) { _ in throw Pending() })
        #expect(rejected["isError"] as? Bool == true)
        #expect((rejected["content"] as? [Object])?.first?["text"] as? String == "已有待确认提议")
        #expect(rejected["structuredContent"] == nil)
    }

    @Test func proposalReportsOnlyEffectiveChangesAndNeverAutoApplies() throws {
        let unchanged = try result(request("tools/call", ["name": "propose_settings",
                                                           "arguments": ["endReminderMinutes": 3]],
                                           settings: reminders, writable: true))
        let noop = try #require(unchanged["structuredContent"] as? Object)
        #expect(unchanged["isError"] as? Bool == false)
        #expect(noop["status"] as? String == "unchanged")
        #expect(noop["applied"] as? Bool == false)
        #expect((noop["changes"] as? Object)?.isEmpty == true)

        let input: Object = ["reminderMinutes": 10, "endReminderMinutes": 0, "courseColors": false]
        var calls: [Preferences] = []
        let proposed = try result(request("tools/call", ["name": "propose_settings", "arguments": input, "_meta": modern],
                                          settings: appearance.merging(reminders) { $1 }, writable: true) { changes in
            calls.append(changes)
            return "请在手机确认"
        })
        #expect(calls == [["endReminderMinutes": .number(0), "courseColors": .flag(false)]])
        let review = try #require(proposed["structuredContent"] as? Object)
        #expect(review["status"] as? String == "needs_review")
        #expect(review["applied"] as? Bool == false)
        let changes = try #require(review["changes"] as? Object)
        let bytes = try JSONSerialization.data(withJSONObject: changes)
        #expect(try JSONDecoder().decode(Preferences.self, from: bytes) == calls.first)
        #expect((proposed["content"] as? [Object])?.first?["text"] as? String == "请在手机确认")
    }

    @Test func templatesMatchAppColumns() throws {
        for role in [ScheduleTemplate.Audience.student, .teacher] {
            let call = try result(request("tools/call", ["name": "get_template", "arguments": ["role": role.rawValue]]))
            let columns = ScheduleTemplate.header(for: role)
            let content = try #require(call["content"] as? [Object])
            #expect(content.count == 2)
            #expect(content.first?["text"] as? String == columns.joined(separator: "\t"))
            #expect((call["structuredContent"] as? Object)?["csvHeader"] as? String == columns.joined(separator: ","))
        }
        let wrong = try result(request("tools/call", ["name": "get_template", "arguments": ["role": "admin"]]))
        #expect(wrong["isError"] as? Bool == true)
    }

    @Test func loopbackRequestStagesOnceUntilPhoneApproval() throws {
        let current = appearance.merging(reminders) { $1 }
        var session = try MCPSettingsSession(current: current, display: true, reminders: true, writable: true)
        let token = String(repeating: "test", count: 10)
        func send(_ id: Int, minutes: Int) throws -> Object {
            let params: Object = ["_meta": modern, "name": "propose_settings",
                                  "arguments": ["weekDays": 7, "reminderMinutes": minutes]]
            let envelope: Object = ["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": params]
            let body = try JSONSerialization.data(withJSONObject: envelope)
            let lines = [
                "POST /mcp HTTP/1.1", "Host: 127.0.0.1:38175", "Authorization: Bearer \(token)",
                "Content-Type: application/json", "Accept: application/json, text/event-stream",
                "MCP-Protocol-Version: 2026-07-28", "Mcp-Method: tools/call", "Mcp-Name: propose_settings",
                "Content-Length: \(body.count)", "", ""
            ]
            var http = LoopbackHTTP(port: 38175, token: token)
            let bytes = Data(lines.joined(separator: "\r\n").utf8) + body
            let response = http.feed(bytes, final: true) { data in
                let rpc = LocalMCPProtocol.respond(to: data, settings: session.grant.settings,
                                                   writable: session.grant.writable) { proposed in
                    try session.stage(changes: proposed)
                    return "等待手机确认"
                }
                switch rpc {
                case .accepted: return .accepted
                case let .json(data): return .json(data)
                }
            }
            let payload = try #require(response)
            #expect(payload.starts(with: "HTTP/1.1 200 OK".utf8))
            let split = try #require(payload.range(of: Data("\r\n\r\n".utf8)))
            let data = Data(payload[split.upperBound...])
            #expect(!String(decoding: data, as: UTF8.self).contains(token))
            return try result(decoded(.json(data)))
        }
        let first = try send(1, minutes: 15)
        #expect(first["isError"] as? Bool == false)
        #expect(session.grant.settings == current)
        #expect(session.pending.map(\.id) == ["weekDays", "reminderMinutes"])
        let second = try send(2, minutes: 30)
        #expect(second["isError"] as? Bool == true)
        let approved = try session.approve(current: current)
        #expect(approved.map(\.after) == [.number(7), .number(15)])
        #expect(session.revoked && session.pending.isEmpty)
    }
}
