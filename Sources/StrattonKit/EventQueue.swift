import Foundation

struct QueuedEvent: Codable, Identifiable, Equatable {
    let id: String
    let event: StrattonEvent
}

private struct QueueJournalEntry: Codable {
    let added: [QueuedEvent]
    let removedIDs: [String]
}

/// A durable FIFO queue backed by a compact JSON snapshot plus an append-only
/// journal. Normal mutations append only their delta; occasional compaction
/// bounds journal growth without rewriting thousands of events per mutation.
actor EventQueue {
    private static let maxStored = 5_000
    private static let minimumEntriesBeforeCompaction = 1_000

    private let fileURL: URL
    private let journalURL: URL
    private var buffer: [QueuedEvent]
    private var pendingEntries: [QueueJournalEntry] = []
    private var persistedJournalEntryCount: Int

    init(fileURL: URL) {
        self.fileURL = fileURL
        self.journalURL = fileURL.appendingPathExtension("journal")
        let loaded = EventQueue.load(
            snapshotURL: fileURL,
            journalURL: fileURL.appendingPathExtension("journal")
        )
        self.buffer = loaded.events
        self.persistedJournalEntryCount = loaded.journalEntryCount
    }

    /// Default snapshot location. Mutations are appended to queue.json.journal.
    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("StrattonKit", isDirectory: true)
        return dir.appendingPathComponent("queue.json")
    }

    func enqueue(_ event: StrattonEvent) throws {
        let queued = QueuedEvent(id: UUID().uuidString, event: event)
        buffer.append(queued)

        var evictedIDs: [String] = []
        if buffer.count > Self.maxStored {
            let overflow = buffer.count - Self.maxStored
            evictedIDs = buffer.prefix(overflow).map(\.id)
            buffer.removeFirst(overflow)
        }

        pendingEntries.append(
            QueueJournalEntry(added: [queued], removedIDs: evictedIDs)
        )
        try persistIfNeeded()
    }

    func peek(max: Int) throws -> [QueuedEvent] {
        // Never expose a batch for upload until all pending mutations are durable.
        // A failed append leaves the desired state in memory and retries it here.
        try persistIfNeeded()
        return Array(buffer.prefix(Swift.max(0, max)))
    }

    func remove(ids: [String]) throws {
        let requested = Set(ids)
        let removedIDs = buffer.compactMap { requested.contains($0.id) ? $0.id : nil }
        if !removedIDs.isEmpty {
            buffer.removeAll { requested.contains($0.id) }
            pendingEntries.append(
                QueueJournalEntry(added: [], removedIDs: removedIDs)
            )
        }
        try persistIfNeeded()
    }

    var count: Int { buffer.count }

    private func persistIfNeeded() throws {
        guard !pendingEntries.isEmpty else { return }

        // Write all accumulated deltas in one append and synchronize once. If a
        // write reports failure after reaching disk, replay remains safe because
        // additions and removals are idempotent by queue ID.
        let entries = pendingEntries
        try append(entries)
        pendingEntries.removeAll(keepingCapacity: true)
        persistedJournalEntryCount += entries.count

        // Compaction is an optimization. The journal is already durable, so a
        // compaction failure must not make callers treat the mutation as lost.
        try? compactIfNeeded()
    }

    private func append(_ entries: [QueueJournalEntry]) throws {
        let encoder = JSONEncoder()
        var data = Data()
        for entry in entries {
            data.append(try encoder.encode(entry))
            data.append(0x0A)
        }

        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        guard FileManager.default.fileExists(atPath: journalURL.path) else {
            try data.write(to: journalURL, options: .atomic)
            return
        }

        let handle = try FileHandle(forUpdating: journalURL)
        defer { try? handle.close() }
        try repairIncompleteTail(on: handle)
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    /// A process interruption can leave an incomplete final record. Truncate only
    /// that tail before retrying so a subsequent valid record cannot be joined to it.
    private func repairIncompleteTail(on handle: FileHandle) throws {
        let end = try handle.seekToEnd()
        guard end > 0 else { return }

        try handle.seek(toOffset: end - 1)
        if try handle.read(upToCount: 1)?.first == 0x0A { return }

        var cursor = end
        let chunkSize: UInt64 = 4_096
        while cursor > 0 {
            let start = cursor > chunkSize ? cursor - chunkSize : 0
            try handle.seek(toOffset: start)
            let bytes = try handle.read(upToCount: Int(cursor - start)) ?? Data()
            if let newline = bytes.lastIndex(of: 0x0A) {
                let offset = start + UInt64(bytes.distance(from: bytes.startIndex, to: newline)) + 1
                try handle.truncate(atOffset: offset)
                return
            }
            cursor = start
        }
        try handle.truncate(atOffset: 0)
    }

    private func compactIfNeeded() throws {
        let threshold = Swift.max(
            Self.minimumEntriesBeforeCompaction,
            buffer.count * 2
        )
        guard persistedJournalEntryCount >= threshold else { return }

        let snapshot = try JSONEncoder().encode(buffer)
        try snapshot.write(to: fileURL, options: .atomic)
        try Data().write(to: journalURL, options: .atomic)
        persistedJournalEntryCount = 0
    }

    private static func load(
        snapshotURL: URL,
        journalURL: URL
    ) -> (events: [QueuedEvent], journalEntryCount: Int) {
        var events: [QueuedEvent]
        if let data = try? Data(contentsOf: snapshotURL),
           let decoded = try? JSONDecoder().decode([QueuedEvent].self, from: data) {
            events = decoded
        } else {
            events = []
        }
        // Apply the cap to the snapshot before journal replay. This keeps replay
        // deterministic even if an older SDK left an unexpectedly oversized file.
        if events.count > maxStored { events.removeFirst(events.count - maxStored) }

        guard let journal = try? Data(contentsOf: journalURL), !journal.isEmpty else {
            return (events, 0)
        }

        var lines = journal.split(separator: 0x0A, omittingEmptySubsequences: true)
        // Only newline-terminated records are committed. A partial tail is repaired
        // on the next append and must not influence the recovered queue.
        if journal.last != 0x0A, !lines.isEmpty { lines.removeLast() }

        var knownIDs = Set(events.map(\.id))
        var decodedCount = 0
        let decoder = JSONDecoder()
        for line in lines {
            guard let entry = try? decoder.decode(
                QueueJournalEntry.self, from: Data(line)
            ) else { continue }
            decodedCount += 1

            for event in entry.added where knownIDs.insert(event.id).inserted {
                events.append(event)
            }
            if !entry.removedIDs.isEmpty {
                let removed = Set(entry.removedIDs)
                events.removeAll { removed.contains($0.id) }
                knownIDs.subtract(removed)
            }
        }

        if events.count > maxStored { events.removeFirst(events.count - maxStored) }
        return (events, decodedCount)
    }
}
