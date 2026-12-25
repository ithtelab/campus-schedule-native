import Foundation
import Testing
@testable import ScheduleCore

struct LoopbackHTTPTests {
    private let token = "0123456789abcdef0123456789abcdef"
    private let ping = #"{"jsonrpc":"2.0","method":"ping","id":"你好"}"#
    private let modern = #"{"jsonrpc":"2.0","method":"tools/call","id":7,"params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"read_settings"}}"#
    private let currentHeaders = ["MCP-Protocol-Version: 2026-07-28", "Mcp-Method: tools/call", "Mcp-Name: read_settings"]

    private func frame(
        _ body: String,
        request: String = "POST /mcp HTTP/1.1",
        replacing: [String: String] = [:],
        adding: [String] = []
    ) -> Data {
        let fields = [
            "Host: 127.0.0.1:42001", "Authorization: Bearer \(token)",
            "Content-Type: application/json", "Accept: application/json, text/event-stream",
            "Content-Length: \(body.utf8.count)"
        ].compactMap { field -> String? in
            let key = field.prefix { $0 != ":" }
            let value = replacing[String(key)] ?? field
            return value.isEmpty ? nil : value
        }
        let text = ([request] + fields + adding).joined(separator: "\r\n") + "\r\n\r\n" + body
        return Data(text.utf8)
    }

    private func exchange(
        _ request: Data, status: Int, reply: LoopbackHTTP.Reply? = nil, secret: String? = nil
    ) -> String {
        var connection = LoopbackHTTP(port: 42001, token: secret ?? token)
        var calls = 0
        let bytes = connection.feed(request, final: true) { _ in
            calls += 1
            return reply ?? .error(500)
        }
        #expect(calls == (reply == nil ? 0 : 1))
        let result = String(decoding: bytes ?? Data(), as: UTF8.self)
        #expect(result.hasPrefix("HTTP/1.1 \(status) "))
        #expect(result.contains("\r\nConnection: close\r\n"))
        #expect(result.contains("\r\nCache-Control: no-store\r\n"))
        #expect(!result.contains(token))
        #expect(!result.contains("Access-Control-Allow"))
        return result
    }

    @Test func incrementalBytesDispatchOnceAndRespectUTF8Lengths() {
        let wire = frame(ping, replacing: [
            "Authorization": "auTHorization:\tbEaReR \(token) ",
            "Content-Type": "Content-type: application/json; charset=\"UTF-8\"",
            "Accept": "Accept: text/event-stream; q=0.5, Application/JSON"
        ], adding: ["MCP-Protocol-Version: 2025-11-25"])
        var connection = LoopbackHTTP(port: 42001, token: token)
        var bodies: [Data] = []
        var replies: [Data] = []
        let payload = Data(#"{"jsonrpc":"2.0","id":"你好","result":{}}"#.utf8)
        for byte in wire {
            let response = connection.feed(Data([byte])) { body in
                bodies.append(body)
                return .json(payload)
            }
            if let response { replies.append(response) }
        }
        #expect(bodies == [Data(ping.utf8)])
        #expect(replies.count == 1)
        let text = String(decoding: replies.first ?? Data(), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("\r\nContent-Length: \(payload.count)\r\n"))
        #expect(text.contains("\r\nContent-Type: application/json\r\n"))
        #expect(text.hasSuffix("\r\n\r\n" + String(decoding: payload, as: UTF8.self)))
        let duplicate = connection.feed(wire, final: true) { _ in
            Issue.record("A closed connection must not dispatch again")
            return .accepted
        }
        #expect(duplicate == nil)
    }

    @Test func legacyAndNotificationReplies() {
        let notify = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
        let result = exchange(frame(notify), status: 202, reply: .accepted)
        #expect(result.hasSuffix("Content-Length: 0\r\n\r\n"))
        #expect(!result.contains("Content-Type:"))
        for v in ["2025-03-26", "2025-06-18", "2025-11-25"] {
            let body = Data(#"{"jsonrpc":"2.0","id":7,"error":{"code":-32601,"message":"Unknown"}}"#.utf8)
            _ = exchange(frame(ping, adding: ["Mcp-Protocol-Version: \(v)"]), status: 200, reply: .json(body))
        }
        _ = exchange(frame(ping), status: 403, reply: .error(403))
        _ = exchange(frame(ping), status: 500, reply: .error(200))
    }

    @Test func rejectsBrowsersForeignHostsAndUntrustedTokens() {
        for host in ["", "Host: localhost:42001", "Host: 127.0.0.1", "Host: 127.0.0.1:42002",
                     "Host: 0.0.0.0:42001", "Host: [::1]:42001", "Host: 127.0.0.1:42001.evil.invalid"] {
            _ = exchange(frame(ping, replacing: ["Host": host]), status: 403)
        }
        for origin in ["Origin:", "Origin: null", "Origin: https://example.org", "ORIGIN: http://127.0.0.1:42001"] {
            _ = exchange(frame(ping, adding: [origin]), status: 403)
        }
        for field in ["", "Authorization: \(token)", "Authorization: Basic \(token)", "Authorization: Bearer \(token)1",
                      "Authorization: Bearer \(token.uppercased())", "Authorization: Bearer \(token) extra"] {
            let response = exchange(frame(ping, replacing: ["Authorization": field]), status: 401)
            #expect(response.contains("\r\nWWW-Authenticate: Bearer\r\n"))
        }
        for secret in ["", "short", token + " ", token + "\n", String(repeating: "a", count: 257)] {
            #expect(!LoopbackHTTP.validToken(secret))
        }
        _ = exchange(frame(ping, replacing: ["Authorization": "Authorization: Bearer short"]),
                     status: 401, secret: "short")
    }

    @Test func onlyAcceptsDedicatedJSONPostEndpoint() {
        for verb in ["GET", "DELETE", "HEAD", "OPTIONS"] {
            let result = exchange(frame("", request: "\(verb) /mcp HTTP/1.1"), status: 405)
            #expect(result.contains("\r\nAllow: POST\r\n"))
        }
        for target in ["/", "/mcp?token=abc", "/mcp/", "http://127.0.0.1:42001/mcp", "/file"] {
            _ = exchange(frame(ping, request: "POST \(target) HTTP/1.1"), status: 404)
        }
        for request in ["POST /mcp HTTP/1.0", "POST  /mcp HTTP/1.1", "POST /mcp", "POST\t/mcp HTTP/1.1"] {
            _ = exchange(frame(ping, request: request), status: 400)
        }
        for type in ["", "Content-Type: text/plain", "Content-Type: application/json; charset=UTF-16"] {
            _ = exchange(frame(ping, replacing: ["Content-Type": type]), status: 415)
        }
        for accept in ["", "Accept: */*", "Accept: application/json", "Accept: text/event-stream",
                       "Accept: application/json;q=0, text/event-stream"] {
            _ = exchange(frame(ping, replacing: ["Accept": accept]), status: 406)
        }
        _ = exchange(frame(ping, adding: ["Content-Encoding: gzip"]), status: 415)
    }

    @Test func rejectsAmbiguousOrMalformedHeadersBeforeDispatch() {
        for line in [
            "HOST: 127.0.0.1:42001", "aUThorization: Bearer \(token)", "content-length: \(ping.utf8.count)",
            "Transfer-Encoding: chunked", "Trailer: X-Test", "Upgrade: websocket", "Expect: 100-continue",
            " folded: field", "NoColon", "Invalid Key: x", "X:\nOrigin: null", "X: x\ry", "X: \u{0}", "X: \u{7F}"
        ] {
            _ = exchange(frame(ping, adding: [line]), status: 400)
        }
        let mixed = frame(ping, adding: ["X-Test: 1", "x-test: 2"])
        _ = exchange(mixed, status: 400)
        _ = exchange(frame(ping, replacing: ["Content-Length": ""]), status: 411)
        for length in ["", "0", "-1", "+1", "1, 1", "5.0", "1 0"] {
            _ = exchange(frame(ping, replacing: ["Content-Length": "Content-Length: \(length)"]), status: 400)
        }
    }

    @Test func rejectsTruncationExtraBytesAndInvalidUTF8() {
        let wire = frame(ping)
        for cut in [0, 1, 10, wire.count - ping.utf8.count, wire.count - 1] {
            _ = exchange(Data(wire.prefix(cut)), status: 400)
        }
        var connection = LoopbackHTTP(port: 42001, token: token)
        let partial = connection.feed(Data(wire.dropLast())) { _ in .accepted }
        #expect(partial == nil)
        let eof = connection.feed(Data(), final: true) { _ in .accepted }
        #expect(String(decoding: eof ?? Data(), as: UTF8.self).hasPrefix("HTTP/1.1 400 "))
        _ = exchange(wire + wire, status: 400)
        _ = exchange(wire + Data([32]), status: 400)
        _ = exchange(Data(wire.dropLast()) + Data([0xff]), status: 400)
        _ = exchange(frame("\u{0}{}\u{0}"), status: 400)
    }

    @Test func enforcesHeaderAndPayloadBudgetsBeforeWaitingForMoreData() {
        let maximum = LocalMCPProtocol.maxBodyBytes
        let atLimit = ping + String(repeating: " ", count: maximum - ping.utf8.count)
        _ = exchange(frame(atLimit), status: 202, reply: .accepted)
        for n in [String(maximum + 1), String(repeating: "9", count: 96)] {
            _ = exchange(frame("", replacing: ["Content-Length": "Content-Length: \(n)"]), status: 413)
        }
        _ = exchange(Data(repeating: 65, count: LoopbackHTTP.maxHeaderBytes), status: 431)
        _ = exchange(frame(ping, adding: ["X: " + String(repeating: "a", count: LoopbackHTTP.maxHeaderBytes)]), status: 431)
        _ = exchange(frame(ping, adding: (0..<65).map { "X-\($0): a" }), status: 431)
        _ = exchange(Data(repeating: 65, count: maximum + LoopbackHTTP.maxHeaderBytes + 1), status: 413)
    }

    @Test func validatesModernMetadataAndBase64NamesBeforeCallingHandler() {
        let reply = LoopbackHTTP.Reply.json(Data("{}".utf8))
        _ = exchange(frame(modern, adding: currentHeaders), status: 200, reply: reply)
        let localized = modern.replacingOccurrences(of: "read_settings", with: "读取偏好")
        let encoded = Data("读取偏好".utf8).base64EncodedString()
        var headers = currentHeaders
        headers[2] = "Mcp-Name: =?base64?\(encoded)?="
        _ = exchange(frame(localized, adding: headers), status: 200, reply: reply)

        for variant in [
            Array(currentHeaders.dropFirst()), Array(currentHeaders.dropLast()), [],
            [currentHeaders[0], currentHeaders[2]],
            ["MCP-Protocol-Version: 2025-11-25", currentHeaders[1], currentHeaders[2]],
            [currentHeaders[0], "Mcp-Method: Tools/call", currentHeaders[2]],
            [currentHeaders[0], currentHeaders[1], "Mcp-Name: propose_settings"],
            [currentHeaders[0], currentHeaders[1], "Mcp-Name: =?base64?!!!?="]
        ] {
            let response = exchange(frame(modern, adding: variant), status: 400)
            #expect(response.contains("-32020"))
            #expect(response.contains(#""id":7"#))
        }
        let badID = modern.replacingOccurrences(of: #""id":7"#, with: #""id":true"#)
        let result = exchange(frame(badID), status: 400)
        #expect(!result.contains(#""id":true"#))
        let unknown = exchange(frame(ping, adding: ["MCP-Protocol-Version: bogus"]), status: 400)
        #expect(unknown.contains("-32022"))
        #expect(unknown.contains("2026-07-28"))
    }

    @Test func preservesModernJSONRPCErrorsAlongsideHTTPStatus() {
        for (code, status) in [(-32601, 404), (-32602, 400), (-32022, 400)] {
            let json = #"{"jsonrpc":"2.0","id":7,"error":{"code":\#(code),"message":"Test"}}"#
            let result = exchange(frame(modern, adding: currentHeaders), status: status, reply: .json(Data(json.utf8)))
            #expect(result.hasSuffix("\r\n\r\n" + json))
        }
    }
}
