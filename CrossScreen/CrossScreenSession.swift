import Foundation

final class CrossScreenSession: @unchecked Sendable {
    let channel: CrossScreenSecureChannel
    let peerHello: CrossScreenHello
    let localRole: CrossScreenRole
    let metrics: CrossScreenMetrics
    let diagnostics: CrossScreenDiagnostics

    var onMessage: ((CrossScreenWireMessage) -> Void)?
    var onClosed: ((Error?) -> Void)?

    private let stateLock = NSLock()
    private var closed = false
    private var closedReported = false
    private let receiveQueue = DispatchQueue(label: "local.quintbar.crossscreen.receive", qos: .utility)
    private var pingTimer: DispatchSourceTimer?
    private var pingSequence: UInt64 = 0
    private var pendingPings: [UInt64: Double] = [:]

    init(handshake: CrossScreenHandshakeResult, localRole: CrossScreenRole,
         metrics: CrossScreenMetrics, diagnostics: CrossScreenDiagnostics) {
        self.channel = handshake.channel
        self.peerHello = handshake.peerHello
        self.localRole = localRole
        self.metrics = metrics
        self.diagnostics = diagnostics
    }

    func start() {
        metrics.connected()
        receiveQueue.async { [weak self] in self?.receiveLoop() }
        startPingTimer()
    }

    @discardableResult
    func send(_ message: CrossScreenWireMessage) throws -> Bool {
        stateLock.lock()
        let isClosed = closed
        stateLock.unlock()
        guard !isClosed else { throw CrossScreenError.notConnected }
        do {
            try channel.send(message)
            return true
        } catch {
            shutdown(error: error)
            throw error
        }
    }

    func close() {
        shutdown(error: nil)
    }

    private func startPingTimer() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.25, repeating: 2.0, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            guard !self.closed else {
                self.stateLock.unlock()
                return
            }
            self.pingSequence &+= 1
            let seq = self.pingSequence
            self.pendingPings[seq] = ProcessInfo.processInfo.systemUptime
            if self.pendingPings.count > 16 { self.pendingPings.removeAll() }
            self.stateLock.unlock()
            _ = try? self.send(.ping(seq, timestamp: 0))
        }
        stateLock.lock()
        pingTimer = timer
        stateLock.unlock()
        timer.resume()
    }

    private func receiveLoop() {
        while true {
            stateLock.lock()
            let isClosed = closed
            stateLock.unlock()
            if isClosed { return }
            do {
                let message = try channel.receive()
                handle(message)
            } catch {
                shutdown(error: error)
                return
            }
        }
    }

    private func handle(_ message: CrossScreenWireMessage) {
        switch message.kind {
        case .ping:
            if let seq = message.sequence {
                _ = try? send(.pong(seq, timestamp: message.timestamp ?? 0))
            }
            return
        case .pong:
            if let seq = message.sequence {
                stateLock.lock()
                let sentAt = pendingPings.removeValue(forKey: seq)
                stateLock.unlock()
                if let sentAt {
                    let elapsed = (ProcessInfo.processInfo.systemUptime - sentAt) * 1_000
                    metrics.recordRTT(milliseconds: elapsed)
                }
            }
            return
        default:
            onMessage?(message)
        }
    }

    private func shutdown(error: Error?) {
        stateLock.lock()
        if closed {
            stateLock.unlock()
            return
        }
        closed = true
        let timer = pingTimer
        pingTimer = nil
        pendingPings.removeAll()
        let shouldReport = !closedReported
        closedReported = true
        stateLock.unlock()
        timer?.cancel()
        channel.close()
        metrics.disconnected()
        if let error {
            if case CrossScreenError.replayRejected = error { metrics.recordRejectedFrame() }
            diagnostics.log("transport", Self.code(for: error))
        } else {
            diagnostics.log("transport", "closed")
        }
        if shouldReport {
            let callback = onClosed
            DispatchQueue.main.async { callback?(error) }
        }
    }

    private static func code(for error: Error) -> String {
        switch error {
        case CrossScreenError.transportClosed: "peer_closed"
        case CrossScreenError.authenticationFailed: "auth_failed"
        case CrossScreenError.replayRejected: "replay_rejected"
        case CrossScreenError.frameTooLarge: "frame_too_large"
        case CrossScreenError.socketFailure: "socket_error"
        case CrossScreenError.handshakeTimeout: "timeout"
        default: "transport_error"
        }
    }
}
