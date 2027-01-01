import Foundation

/// Shares one piece of work between everyone who asks for the same key at
/// once. It's cancelled only when everyone waiting for it has been cancelled.
actor SharedWork<Key: Hashable & Sendable, Value: Sendable> {
    private struct Work {
        let id: UUID
        let task: Task<Value, Error>
        var waiters: Int
    }

    private var ongoing: [Key: Work] = [:]

    /// Runs `perform` for `key`, or joins what's already running for it.
    func value(for key: Key, _ perform: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let work: Work
        if var existing = ongoing[key] {
            existing.waiters += 1
            work = existing
        } else {
            work = Work(id: UUID(), task: Task { try await perform() }, waiters: 1)
        }
        ongoing[key] = work

        let id = work.id
        defer {
            if ongoing[key]?.id == id { ongoing[key] = nil }
        }
        return try await withTaskCancellationHandler {
            try await work.task.value
        } onCancel: {
            Task { await self.leave(key, id: id) }
        }
    }

    private func leave(_ key: Key, id: UUID) {
        guard var work = ongoing[key], work.id == id else { return }
        work.waiters -= 1
        if work.waiters > 0 {
            ongoing[key] = work
        } else {
            work.task.cancel()
            ongoing[key] = nil
        }
    }
}
