import Foundation
import Network

/// Exercise the real local listener and permissions without reading any settings.
enum MCPLoopbackCheck {
    static func check(port: UInt16, token: String, readable: Bool, writable: Bool) async -> Bool {
        guard !Task.isCancelled, port > 0, LoopbackHTTP.validToken(token),
              let endpoint = NWEndpoint.Port(rawValue: port) else { return false }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.preferNoProxies = true
        let connection = NWConnection(host: .ipv4(.loopback), port: endpoint, using: parameters)
        let id = UUID().uuidString
        let body = #"{"jsonrpc":"2.0","id":"\#(id)","method":"tools/list","params":{}}"#
        let request = [
            "POST /mcp HTTP/1.1", "Host: 127.0.0.1:\(port)", "Authorization: Bearer \(token)",
            "MCP-Protocol-Version: 2025-11-25", "Accept: application/json, text/event-stream",
            "Content-Type: application/json", "Content-Length: \(body.utf8.count)", "Connection: close", "", body
        ].joined(separator: "\r\n")

        let (chunks, sink) = AsyncStream<Data>.makeStream()
        let timeout = Task {
            try await Task.sleep(for: .seconds(4))
            sink.finish()
        }
        defer {
            timeout.cancel()
            sink.finish()
            connection.cancel()
        }
        connection.start(queue: DispatchQueue(label: "kejiance.mcp.check"))
        connection.send(content: Data(request.utf8), completion: .contentProcessed { error in
            if error != nil { sink.finish() }
        })

        let limit = LoopbackHTTP.maxHeaderBytes + LocalMCPProtocol.maxBodyBytes
        var iterator = chunks.makeAsyncIterator()
        var response = Data()
        while response.count < limit && !Task.isCancelled {
            connection.receive(minimumIncompleteLength: 1, maximumLength: limit - response.count) { bytes, _, eof, error in
                guard error == nil, let bytes, !bytes.isEmpty else { return sink.finish() }
                sink.yield(bytes)
                if eof { sink.finish() }
            }
            guard let bytes = await iterator.next(), !Task.isCancelled else { return false }
            response.append(bytes)
            guard let split = response.range(of: Data([13, 10, 13, 10])) else { continue }
            let headers = String(decoding: response[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            guard headers.first == "HTTP/1.1 200 OK", headers.contains("Content-Type: application/json") else { return false }
            let data = response[split.upperBound...]
            guard headers.contains("Content-Length: \(data.count)") else { continue }
            guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
                  reply.jsonrpc == "2.0", reply.id == id else { return false }
            var expected: Set = ["get_template"]
            if readable { expected.insert("read_settings") }
            if readable && writable { expected.insert("propose_settings") }
            let names = reply.result.tools.map(\.name)
            return names.count == expected.count && Set(names) == expected
        }
        return false
    }

    private struct Reply: Decodable {
        struct Listing: Decodable {
            struct Tool: Decodable { let name: String }
            let tools: [Tool]
        }
        let jsonrpc, id: String
        let result: Listing
    }
}
