import Foundation

final class CrossScreenMetrics {
    private let lock = NSLock()
    private var lastRTT: Double = 0
    private var reconnects = 0
    private var rejectedFrames = 0
    private var wakeSent = 0
    private var wakeReceived = 0
    private var connectedAt: Date?

    func connected() {
        lock.lock()
        connectedAt = Date()
        lock.unlock()
    }

    func disconnected() {
        lock.lock()
        connectedAt = nil
        lock.unlock()
    }

    func recordReconnect() {
        lock.lock()
        reconnects += 1
        lock.unlock()
    }

    func recordRTT(milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0, milliseconds < 60_000 else { return }
        lock.lock()
        lastRTT = milliseconds
        lock.unlock()
    }

    func recordRejectedFrame() {
        lock.lock()
        rejectedFrames += 1
        lock.unlock()
    }

    func recordWakeSent() {
        lock.lock()
        wakeSent += 1
        lock.unlock()
    }

    func recordWakeReceived() {
        lock.lock()
        wakeReceived += 1
        lock.unlock()
    }

    func snapshot() -> CrossScreenMetricsSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return CrossScreenMetricsSnapshot(
            rttMilliseconds: lastRTT,
            reconnects: reconnects,
            rejectedFrames: rejectedFrames,
            wakeSent: wakeSent,
            wakeReceived: wakeReceived,
            connectedSeconds: connectedAt.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        )
    }
}

final class CrossScreenDiagnostics {
    private let lock = NSLock()
    private var records: [CrossScreenDiagnosticRecord] = []
    private let capacity: Int

    init(capacity: Int = 300) {
        self.capacity = max(16, capacity)
    }

    func log(_ category: String, _ code: String, number: Double? = nil) {
        let record = CrossScreenDiagnosticRecord(time: Date(), category: category, code: code, number: number)
        lock.lock()
        records.append(record)
        if records.count > capacity { records.removeFirst(records.count - capacity) }
        lock.unlock()
    }

    func snapshot() -> [CrossScreenDiagnosticRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    func clear() {
        lock.lock()
        records.removeAll()
        lock.unlock()
    }

    func exportText() -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let rows = snapshot().map { record -> String in
            var line = "\(iso.string(from: record.time))\t\(record.category)\t\(record.code)"
            if let number = record.number { line += "\t\(String(format: "%.2f", number))" }
            return line
        }
        return (["QuintBar 通用控制增强诊断日志（仅状态码与数值，无隐私数据）"] + rows).joined(separator: "\n") + "\n"
    }
}
