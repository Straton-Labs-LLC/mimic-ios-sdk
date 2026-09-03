import Foundation
import OSLog

/// Drains the queue in batches of ≤50 and uploads them, signed. Stateless beyond
/// the injected config + queue; safe to call repeatedly (flush triggers).
actor BatchUploader {
    private let configuration: ConfigurationStore
    private let queue: EventQueue
    private let session: URLSession
    private let nowSeconds: () -> Int
    private var inFlight = false
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.stratton", category: "BatchUploader")

    init(
        configuration: ConfigurationStore,
        queue: EventQueue,
        session: URLSession = .shared,
        nowSeconds: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }
    ) {
        self.configuration = configuration
        self.queue = queue
        self.session = session
        self.nowSeconds = nowSeconds
    }

    /// Flush all currently-queued events in batches. Re-entrant-safe.
    func flush() async {
        if inFlight { return }
        inFlight = true
        defer { inFlight = false }

        while true {
            if Task.isCancelled { return }
            let batch: [QueuedEvent]
            do {
                batch = try await queue.peek(max: 50)
            } catch {
                Self.logger.error("Queue persistence failed before upload: \(error.localizedDescription, privacy: .public)")
                return
            }
            if batch.isEmpty { break }
            let ok = await uploadWithRetry(batch)
            if ok {
                do {
                    try await queue.remove(ids: batch.map { $0.id })
                } catch {
                    Self.logger.error("Queue removal could not be persisted: \(error.localizedDescription, privacy: .public)")
                    return
                }
            } else {
                break // leave for the next trigger; avoid hot-looping while offline
            }
        }
    }

    private func uploadWithRetry(_ events: [QueuedEvent], attempts: Int = 3) async -> Bool {
        var delayNs: UInt64 = 500_000_000 // 0.5s
        for attempt in 0..<attempts {
            if Task.isCancelled { return false } // don't sleep/retry a cancelled flush
            switch await upload(events) {
            case .accepted:
                return true
            case .clientError:
                // 4xx (bad signature/validation) won't fix itself by retrying the
                // same bytes — drop the batch so it doesn't block the queue forever.
                Self.logger.error("Batch upload client error (dropping batch). events=\(events.count), attempt=\(attempt + 1)/\(attempts)")
                return true
            case .retryable:
                if attempt < attempts - 1 {
                    try? await Task.sleep(nanoseconds: delayNs)
                    delayNs *= 2
                }
            }
        }
        return false
    }

    private enum UploadOutcome { case accepted, clientError, retryable }

    private func upload(_ events: [QueuedEvent]) async -> UploadOutcome {
        guard let config = configuration.current else { return .retryable }
        let wireEvents = events.map(StrattonWireEvent.init)
        guard let body = try? JSONEncoder().encode(StrattonBatch(events: wireEvents)) else {
            Self.logger.error("JSON encoding failed for batch of \(events.count) events; dropping batch.")
            return .clientError
        }
        let bodyString = String(data: body, encoding: .utf8) ?? ""
        let ts = nowSeconds()

        var req = URLRequest(url: config.endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.publicKey, forHTTPHeaderField: "X-Stratton-Pixel")
        req.setValue(
            HMACSigner.header(secret: config.secret, timestamp: ts, body: bodyString),
            forHTTPHeaderField: "X-Stratton-Signature"
        )
        req.setValue("StrattonKit/0.1.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = body

        do {
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .retryable }
            switch http.statusCode {
            case 200...299: return .accepted
            case 429, 500...599: return .retryable
            default: return .clientError // 4xx
            }
        } catch {
            return .retryable // network error
        }
    }
}
