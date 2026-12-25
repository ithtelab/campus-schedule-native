import Foundation

/// One HTTP/1.1 message per connection. No keep-alive, pipelining, chunked
/// bodies, browser access, redirects, file routes or session cookies.
struct LoopbackHTTP: Sendable {
    enum Reply: Sendable, Equatable {
        case json(Data)
        case accepted
        case error(Int)
    }

    private struct Head: Sendable {
        let length: Int
        let version: String?
        let method: String?
        let name: String?
    }

    private struct Rejection: Error {
        let status: Int
        init(_ status: Int = 400) { self.status = status }
    }

    static let maxHeaderBytes = 8 * 1024
    private static let separator = Data([13, 10, 13, 10])
    private static let ows = CharacterSet(charactersIn: " \t")
    private let port: UInt16
    private let token: String
    private var buffer = Data()
    private var head: Head?
    private var finished = false

    init(port: UInt16, token: String) {
        self.port = port
        self.token = token
    }

    static func validToken(_ value: String) -> Bool {
        guard (32...256).contains(value.utf8.count) else { return false }
        return value.utf8.allSatisfy { isAlphanumeric($0) || "-._~+/".utf8.contains($0) }
    }

    private static func isAlphanumeric(_ c: UInt8) -> Bool {
        (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
    }

    /// Returns a complete wire response once. A nil result before EOF needs more bytes.
    mutating func feed(_ bytes: Data, final: Bool = false, handle: (Data) -> Reply) -> Data? {
        guard !finished else { return nil }
        do {
            let limit = Self.maxHeaderBytes + LocalMCPProtocol.maxBodyBytes
            guard bytes.count <= limit - buffer.count else { throw Rejection(413) }
            let previousCount = buffer.count
            buffer.append(bytes)
            if head == nil {
                // A CRLF separator can straddle reads. Never rescan a partial header.
                let start = max(0, previousCount - (Self.separator.count - 1))
                guard let split = buffer.range(of: Self.separator, in: start..<buffer.count) else {
                    guard buffer.count < Self.maxHeaderBytes else { throw Rejection(431) }
                    guard !final else { throw Rejection() }
                    return nil
                }
                guard split.upperBound <= Self.maxHeaderBytes else { throw Rejection(431) }
                head = try parseHead(buffer.prefix(split.lowerBound))
                buffer = Data(buffer[split.upperBound...])
            }
            guard let head, buffer.count <= head.length else { throw Rejection() }
            guard buffer.count == head.length else {
                guard !final else { throw Rejection() }
                return nil
            }
            finished = true
            let body = buffer
            buffer = Data()
            return Self.dispatch(head, body: body, handle: handle)
        } catch {
            finished = true
            buffer = Data()
            return Self.response((error as? Rejection)?.status ?? 400)
        }
    }

    private func parseHead(_ bytes: Data) throws -> Head {
        guard let text = String(data: bytes, encoding: .ascii) else { throw Rejection() }
        let lines = text.components(separatedBy: "\r\n")
        guard lines.count <= 65 else { throw Rejection(431) }
        let request = lines[0].components(separatedBy: " ")
        guard request.count == 3, request[2] == "HTTP/1.1",
              !request[0].isEmpty, request[0].utf8.allSatisfy({ (65...90).contains($0) })
        else { throw Rejection() }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                  line[..<colon].utf8.allSatisfy({
                      Self.isAlphanumeric($0) || "!#$%&'*+-.^_\u{60}|~".utf8.contains($0)
                  }) else { throw Rejection() }
            let key = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...]
            guard fields[key] == nil, value.utf8.allSatisfy({ $0 == 9 || (32...126).contains($0) })
            else { throw Rejection() }
            fields[key] = value.trimmingCharacters(in: Self.ows)
        }
        guard fields["origin"] == nil, port != 0, fields["host"] == "127.0.0.1:\(port)"
        else { throw Rejection(403) }
        guard let auth = fields["authorization"], Self.validToken(token),
              auth.prefix(7).lowercased() == "bearer ", auth.dropFirst(7) == token
        else { throw Rejection(401) }
        guard request[1] == "/mcp" else { throw Rejection(404) }
        guard request[0] == "POST" else { throw Rejection(405) }
        guard fields["transfer-encoding"] == nil, fields["trailer"] == nil,
              fields["upgrade"] == nil, fields["expect"] == nil else { throw Rejection() }
        guard fields["content-encoding"] == nil || fields["content-encoding"]?.lowercased() == "identity",
              let type = fields["content-type"], Self.isJSON(type) else { throw Rejection(415) }
        guard let accept = fields["accept"], Self.acceptsMCP(accept) else { throw Rejection(406) }
        guard let raw = fields["content-length"] else { throw Rejection(411) }
        guard !raw.isEmpty, raw.utf8.allSatisfy({ (48...57).contains($0) }) else { throw Rejection() }
        guard let length = Int(raw), length <= LocalMCPProtocol.maxBodyBytes else { throw Rejection(413) }
        guard length > 0 else { throw Rejection() }
        return Head(length: length, version: fields["mcp-protocol-version"],
                    method: fields["mcp-method"], name: fields["mcp-name"])
    }

    private static func isJSON(_ type: String) -> Bool {
        let parts = type.lowercased().components(separatedBy: ";").map { $0.trimmingCharacters(in: ows) }
        guard parts.first == "application/json" else { return false }
        if parts.count == 1 { return true }
        guard parts.count == 2 else { return false }
        let charset = parts[1].components(separatedBy: "=").map { $0.trimmingCharacters(in: ows) }
        return charset == ["charset", "utf-8"] || charset == ["charset", "\"utf-8\""]
    }

    private static func acceptsMCP(_ header: String) -> Bool {
        var required: Set = ["application/json", "text/event-stream"]
        for item in header.lowercased().components(separatedBy: ",") {
            let parts = item.components(separatedBy: ";").map { $0.trimmingCharacters(in: ows) }
            guard required.contains(parts[0]) else { continue }
            for part in parts.dropFirst() {
                let pair = part.components(separatedBy: "=").map { $0.trimmingCharacters(in: ows) }
                if pair[0] == "q" {
                    guard pair.count == 2, let q = Double(pair[1]), q > 0, q <= 1 else { return false }
                }
            }
            required.remove(parts[0])
        }
        return required.isEmpty
    }

    /// 2025 clients negotiate by initialize. 2026 clients must also mirror their
    /// per-request metadata in HTTP headers before a tool can be invoked.
    private static func dispatch(_ head: Head, body: Data, handle: (Data) -> Reply) -> Data {
        typealias Object = [String: Any]
        guard !body.contains(0), String(data: body, encoding: .utf8) != nil else { return response(400) }
        let request = (try? JSONSerialization.jsonObject(with: body)) as? Object
        let method = request?["method"] as? String
        let params = request?["params"] as? Object
        let meta = params?["_meta"] as? Object
        let version = meta?["io.modelcontextprotocol/protocolVersion"] as? String
        let supported = LocalMCPProtocol.supportedVersions
        let modern = head.version == "2026-07-28" || method == "server/discover"
            || meta?["io.modelcontextprotocol/protocolVersion"] != nil
            || meta?["io.modelcontextprotocol/clientCapabilities"] != nil

        func reject(_ code: Int, _ message: String, data: Object? = nil) -> Data {
            var error: Object = ["code": code, "message": message]
            error["data"] = data
            var result: Object = ["jsonrpc": "2.0", "error": error]
            if let id = request?["id"], LocalMCPProtocol.isValidID(id) { result["id"] = id }
            return response(400, json: try? JSONSerialization.data(withJSONObject: result))
        }
        if let value = head.version, !supported.contains(value) {
            return reject(-32022, "Unsupported protocol version", data: ["requested": value, "supported": supported])
        }
        if modern || head.method != nil || head.name != nil {
            guard !modern || (head.version != nil && head.version == version),
                  let method, method == head.method else { return reject(-32020, "Header mismatch") }
            if ["tools/call", "prompts/get", "resources/read"].contains(method) {
                let key = method == "resources/read" ? "uri" : "name"
                guard let name = params?[key] as? String, let header = head.name,
                      let value = decodedName(header), name.utf8.elementsEqual(value.utf8)
                else { return reject(-32020, "Header mismatch") }
            } else if head.name != nil {
                return reject(-32020, "Header mismatch")
            }
        }
        switch handle(body) {
        case .accepted: return response(202)
        case .error(let status): return response((400...599).contains(status) ? status : 500)
        case .json(let data):
            if modern, let result = (try? JSONSerialization.jsonObject(with: data)) as? Object,
               let error = result["error"] as? Object, let code = error["code"] as? Int {
                if code == -32601 { return response(404, json: data) }
                if [-32700, -32600, -32602, -32020, -32022].contains(code) { return response(400, json: data) }
            }
            return response(200, json: data)
        }
    }

    private static func decodedName(_ header: String) -> String? {
        let prefix = "=?base64?"
        guard header.hasPrefix(prefix), header.hasSuffix("?=") else { return header }
        let encoded = String(header.dropFirst(prefix.count).dropLast(2))
        guard let data = Data(base64Encoded: encoded), data.base64EncodedString() == encoded else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func response(_ status: Int, json: Data? = nil) -> Data {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 202: reason = "Accepted"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 406: reason = "Not Acceptable"
        case 411: reason = "Length Required"
        case 413: reason = "Content Too Large"
        case 415: reason = "Unsupported Media Type"
        case 431: reason = "Request Header Fields Too Large"
        case 500: reason = "Internal Server Error"
        case 503: reason = "Service Unavailable"
        default: reason = "Error"
        }
        var fields = ["HTTP/1.1 \(status) \(reason)", "Connection: close", "Cache-Control: no-store",
                      "X-Content-Type-Options: nosniff", "Content-Length: \(json?.count ?? 0)"]
        if json != nil { fields.append("Content-Type: application/json") }
        if status == 401 { fields.append("WWW-Authenticate: Bearer") }
        if status == 405 { fields.append("Allow: POST") }
        var response = Data((fields.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let json { response.append(json) }
        return response
    }
}
