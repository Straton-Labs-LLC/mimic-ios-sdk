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

    init(fileURL: URL) {
        self.fileURL = fileURL
        self.buffer = EventQueue.load(from: fileURL)
    }

    /// Default location: Application Support/StrattonKit/queue.json.
    static func defaultFileURL() -> URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("StrattonKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("queue.json")
    }

    func enqueue(_ event: StrattonEvent) {
        buffer.append(QueuedEvent(id: UUID().uuidString, event: event))
        if buffer.count > maxStored { buffer.removeFirst(buffer.count - maxStored) }
        persist()
    }

    func peek(max: Int) -> [QueuedEvent] {
        // prefix(_:) traps on a negative argument — clamp defensively.
        Array(buffer.prefix(Swift.max(0, max)))
    }

    func remove(ids: [String]) {
        let set = Set(ids)
        buffer.removeAll { set.contains($0.id) }
        persist()
    }

    var count: Int { buffer.count }

    private func persist() {
        guard let data = try? JSONEncoder().encode(buffer) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private static func load(from url: URL) -> [QueuedEvent] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([QueuedEvent].self, from: data)
        else { return [] }
        return decoded
    }
}
