import Foundation
import Network

/// MCPAssistant owns authorization, foreground checks and the session expiry.
/// All network callbacks run on the main queue, serializing requests with revocation.
@MainActor
final class MCPLoopbackListener {
    private enum StartupError: Error { case invalidToken }

    @MainActor
    private final class Peer {
        let connection: NWConnection
        var decoder: LoopbackHTTP
        var deadline: Task<Void, Never>?

        init(connection: NWConnection, port: UInt16, token: String) {
            self.connection = connection
            decoder = LoopbackHTTP(port: port, token: token)
        }

        deinit {
            deadline?.cancel()
            connection.cancel()
        }
    }

    private var listener: NWListener?
    private var startupDeadline: Task<Void, Never>?
    private var peers: [ObjectIdentifier: Peer] = [:]
    private var token = ""
    private var port: UInt16?
    private var failure: (@MainActor () -> Void)?
    private var handler: (@MainActor (Data) -> LoopbackHTTP.Reply)?

    deinit {
        startupDeadline?.cancel()
        listener?.cancel()
    }

    func start(
        token: String,
        onReady: @escaping @MainActor (UInt16) -> Void,
        onFailure: @escaping @MainActor () -> Void,
        handle: @escaping @MainActor (Data) -> LoopbackHTTP.Reply
    ) throws {
        stop()
        guard LoopbackHTTP.validToken(token) else { throw StartupError.invalidToken }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        // Do not advertise via Bonjour or retry with an unrestricted interface.
        let server = try NWListener(using: parameters)
        listener = server
        self.token = token
        failure = onFailure
        handler = handle

        server.stateUpdateHandler = { [weak self, weak server] state in
            MainActor.assumeIsolated {
                guard let self, let server, self.listener === server else { return }
                switch state {
                case .ready:
                    guard self.port == nil else { return }
                    guard let port = server.port?.rawValue, port != 0 else { return self.fail() }
                    self.startupDeadline?.cancel()
                    self.startupDeadline = nil
                    self.port = port
                    onReady(port)
                case .setup: break
                case .failed, .waiting, .cancelled: self.fail()
                @unknown default: self.fail()
                }
            }
        }
        server.newConnectionHandler = { [weak self, weak server] connection in
            MainActor.assumeIsolated {
                guard let self, let server, self.listener === server else { return connection.cancel() }
                self.accept(connection)
            }
        }
        startupDeadline = Task { [weak self, weak server] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, let server, self.listener === server, self.port == nil else { return }
            self.fail()
        }
        server.start(queue: .main)
    }

    func stop() {
        let previous = listener
        listener = nil
        startupDeadline?.cancel()
        startupDeadline = nil
        failure = nil
        handler = nil
        token = ""
        port = nil
        previous?.cancel()
        for peer in peers.values {
            peer.deadline?.cancel()
            peer.connection.cancel()
        }
        peers.removeAll()
    }

    private func fail() {
        let callback = failure
        stop()
        callback?()
    }

    private func accept(_ connection: NWConnection) {
        guard let port, peers.count < 4,
              case .hostPort(.ipv4(let remote), _) = connection.endpoint,
              remote.rawValue == IPv4Address.loopback.rawValue
        else { return connection.cancel() }

        let peer = Peer(connection: connection, port: port, token: token)
        peers[ObjectIdentifier(peer)] = peer
        // One absolute deadline through the last response byte, never reset on a partial read.
        peer.deadline = Task { [weak self, weak peer] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            if let peer { self?.close(peer) }
        }
        connection.stateUpdateHandler = { [weak self, weak peer] state in
            MainActor.assumeIsolated {
                guard let self, let peer else { return }
                switch state {
                case .failed, .waiting, .cancelled: self.close(peer)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive(peer)
    }

    private func receive(_ peer: Peer) {
        peer.connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self, weak peer] bytes, _, final, error in
            MainActor.assumeIsolated {
                guard let self, let peer, self.peers[ObjectIdentifier(peer)] === peer,
                      let handler = self.handler else { return }
                guard error == nil, final || bytes?.isEmpty == false else { return self.close(peer) }
                let response = peer.decoder.feed(bytes ?? Data(), final: final) { handler($0) }
                guard self.peers[ObjectIdentifier(peer)] === peer else { return }
                guard let response else { return self.receive(peer) }
                peer.connection.send(content: response, contentContext: .finalMessage, isComplete: true,
                                     completion: .contentProcessed { [weak self, weak peer] _ in
                    MainActor.assumeIsolated {
                        if let peer { self?.close(peer) }
                    }
                })
            }
        }
    }

    private func close(_ peer: Peer) {
        guard peers.removeValue(forKey: ObjectIdentifier(peer)) != nil else { return }
        peer.deadline?.cancel()
        peer.connection.cancel()
    }
}
