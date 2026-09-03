import Foundation

struct QueuedEvent: Codable, Identifiable, Equatable {
    let id: String
    let event: StrattonEvent
}

/// A durable FIFO queue persisted as a JSON array on disk. Thread-safe via actor.
/// Events are only removed after a successful upload (peek → upload → remove).
actor EventQueue {
    private let fileURL: URL
    private let maxStored = 5_000 // hard cap so a permanently-offline device can't grow unbounded
    private var buffer: [QueuedEvent]
    private var needsPersistence = false

    init(fileURL: URL) {
        self.fileURL = fileURL
        self.buffer = EventQueue.load(from: fileURL)
    }

    /// Default location: Application Support/StrattonKit/queue.json.
    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("StrattonKit", isDirectory: true)
        return dir.appendingPathComponent("queue.json")
    }

    func enqueue(_ event: StrattonEvent) throws {
        buffer.append(QueuedEvent(id: UUID().uuidString, event: event))
        if buffer.count > maxStored { buffer.removeFirst(buffer.count - maxStored) }
        needsPersistence = true
        try persistIfNeeded()
    }

    func peek(max: Int) throws -> [QueuedEvent] {
        // Never expose a batch for upload until all pending mutations are durable.
        // A failed write leaves the desired state in memory and this retries it.
        try persistIfNeeded()
        // prefix(_:) traps on a negative argument — clamp defensively.
        return Array(buffer.prefix(Swift.max(0, max)))
    }

    func remove(ids: [String]) throws {
        let set = Set(ids)
        buffer.removeAll { set.contains($0.id) }
        needsPersistence = true
        try persistIfNeeded()
    }

    var count: Int { buffer.count }

    private func persistIfNeeded() throws {
        guard needsPersistence else { return }

        let data = try JSONEncoder().encode(buffer)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
        needsPersistence = false
    }

    private static func load(from url: URL) -> [QueuedEvent] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([QueuedEvent].self, from: data)
        else { return [] }
        return decoded
    }
}
