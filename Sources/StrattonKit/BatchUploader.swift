import Foundation
import OSLog

/// Drains the queue in batches of ≤50 and uploads them, signed. Stateless beyond
/// the injected config + queue; safe to call repeatedly (flush triggers).
actor BatchUploader {
    private let configuration: ConfigurationStore
    private let queue: EventQueue
    private let session: URLSession
    private let nowSeconds: () -> Int
    private let sleep: @Sendable (UInt64) async -> Void
    private var inFlight = false
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.stratton", category: "BatchUploader")

    init(
        configuration: ConfigurationStore,
        queue: EventQueue,
        session: URLSession = .shared,
        nowSeconds: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
        sleep: @escaping @Sendable (UInt64) async -> Void = {
            try? await Task.sleep(nanoseconds: $0)
        }
    ) {
        self.configuration = configuration
        self.queue = queue
        self.session = session
        self.nowSeconds = nowSeconds
        self.sleep = sleep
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

            let result = await process(batch)
            if !result.removableIDs.isEmpty {
                do {
                    try await queue.remove(ids: result.removableIDs)
                } catch {
                    Self.logger.error("Queue removal could not be persisted: \(error.localizedDescription, privacy: .public)")
                    return
                }
            }
            if !result.completed { break }
        }
    }

    private struct ProcessingResult {
        let removableIDs: [String]
        let completed: Bool
    }

    /// Split a batch-specific or validation rejection until the rejected event is
    /// isolated. Successfully delivered siblings are acknowledged independently.
    private func process(_ events: [QueuedEvent]) async -> ProcessingResult {
        switch await uploadWithRetry(events) {
        case .accepted:
            return ProcessingResult(
                removableIDs: events.map(\.id),
                completed: true
            )
        case .payloadTooLarge, .validationRejected:
            guard events.count > 1 else {
                Self.logger.error("Isolating rejected event from upload queue. event_id=\(events[0].id, privacy: .public)")
                return ProcessingResult(
                    removableIDs: [events[0].id],
                    completed: true
                )
            }

            let midpoint = events.count / 2
            let left = await process(Array(events[..<midpoint]))
            let right = await process(Array(events[midpoint...]))
            return ProcessingResult(
                removableIDs: left.removableIDs + right.removableIDs,
                completed: left.completed && right.completed
            )
        case .retryable, .permanentClientError:
            return ProcessingResult(removableIDs: [], completed: false)
        }
    }

    private func uploadWithRetry(
        _ events: [QueuedEvent],
        attempts: Int = 3
    ) async -> UploadOutcome {
        var fallbackDelay: UInt64 = 500_000_000
        for attempt in 0..<attempts {
            if Task.isCancelled { return .retryable(retryAfter: nil) }
            let outcome = await upload(events)
            guard case let .retryable(retryAfter) = outcome else { return outcome }
            guard attempt < attempts - 1 else { return outcome }

            let delay = retryDelayNanoseconds(
                retryAfter: retryAfter,
                fallback: fallbackDelay
            )
            await sleep(delay)
            if Task.isCancelled { return .retryable(retryAfter: nil) }
            fallbackDelay = fallbackDelay.multipliedReportingOverflow(by: 2).partialValue
        }
        return .retryable(retryAfter: nil)
    }

    private enum UploadOutcome {
        case accepted
        case payloadTooLarge
        case validationRejected
        case permanentClientError
        case retryable(retryAfter: String?)
    }

    private func upload(_ events: [QueuedEvent]) async -> UploadOutcome {
        guard let config = configuration.current else {
            return .retryable(retryAfter: nil)
        }
        let wireEvents = events.map(StrattonWireEvent.init)
        guard let body = try? JSONEncoder().encode(StrattonBatch(events: wireEvents)) else {
            Self.logger.error("JSON encoding failed for batch of \(events.count) events.")
            return .validationRejected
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
            guard let http = response as? HTTPURLResponse else {
                return .retryable(retryAfter: nil)
            }
            switch http.statusCode {
            case 200...299:
                return .accepted
            case 408, 425, 429, 500...599:
                return .retryable(
                    retryAfter: http.value(forHTTPHeaderField: "Retry-After")
                )
            case 413:
                return .payloadTooLarge
            case 400, 422:
                return .validationRejected
            case 400...499:
                // Authentication, routing, and other request-wide failures must
                // keep the queue intact until configuration or server state changes.
                return .permanentClientError
            default:
                return .retryable(retryAfter: nil)
            }
        } catch {
            return .retryable(retryAfter: nil)
        }
    }

    private func retryDelayNanoseconds(
        retryAfter: String?,
        fallback: UInt64
    ) -> UInt64 {
        let maximumDelay: UInt64 = 60_000_000_000
        guard let value = retryAfter?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return Swift.min(fallback, maximumDelay) }

        if let seconds = UInt64(value) {
            let result = seconds.multipliedReportingOverflow(by: 1_000_000_000)
            return result.overflow
                ? maximumDelay
                : Swift.min(result.partialValue, maximumDelay)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in [
            "EEE',' dd MMM yyyy HH':'mm':'ss zzz",
            "EEEE',' dd-MMM-yy HH':'mm':'ss zzz",
            "EEE MMM d HH':'mm':'ss yyyy",
        ] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                let seconds = Swift.max(
                    0,
                    Int(date.timeIntervalSince1970) - nowSeconds()
                )
                let result = UInt64(seconds).multipliedReportingOverflow(
                    by: 1_000_000_000
                )
                return result.overflow
                    ? maximumDelay
                    : Swift.min(result.partialValue, maximumDelay)
            }
        }
        return fallback
    }
}
