import Foundation
import RegramCore
import SwiftSignalKit

public struct RegramTranscriptionTaskKey: Hashable {
    public let accountId: Int64
    public let messageId: RGBookmarkMessageId

    public init(accountId: Int64, messageId: RGBookmarkMessageId) {
        self.accountId = accountId
        self.messageId = messageId
    }
}

public enum RegramTranscriptionTaskState: String, Equatable {
    case running
    case completed
    case failed
    case cancelled
    case interrupted
}

public struct RegramTranscriptionTaskSnapshot: Equatable {
    public let key: RegramTranscriptionTaskKey
    public let threadId: Int64?
    public let state: RegramTranscriptionTaskState
    public let error: String?
    public let updatedAt: TimeInterval
}

public final class RegramTranscriptionTasks {
    private enum Outcome {
        case success
        case failure(RGTranscriptionError)
    }

    private final class Entry {
        let key: RegramTranscriptionTaskKey
        let token = RegramTaskToken()
        let revision: Int64
        let threadId: Int64?
        let operation: (@escaping () -> Bool) -> Signal<Void, RGTranscriptionError>
        let request = MetaDisposable()
        let outcome = Promise<Outcome>()
        var state: RegramTranscriptionTaskState = .running
        var error: String?
        var updatedAt = Date().timeIntervalSince1970

        init(key: RegramTranscriptionTaskKey, revision: Int64, threadId: Int64?, operation: @escaping (@escaping () -> Bool) -> Signal<Void, RGTranscriptionError>) {
            self.key = key
            self.revision = revision
            self.threadId = threadId
            self.operation = operation
        }

        var snapshot: RegramTranscriptionTaskSnapshot {
            RegramTranscriptionTaskSnapshot(key: key, threadId: threadId, state: state, error: error, updatedAt: updatedAt)
        }
    }

    public static let shared = RegramTranscriptionTasks()
    private let lock = NSRecursiveLock()
    private var entries: [RegramTranscriptionTaskKey: Entry] = [:]
    private let updates = ValuePromise<[RegramTranscriptionTaskSnapshot]>([], ignoreRepeated: true)
    private var suspended = false

    public init() {}

    public func signal(accountId: Int64) -> Signal<[RegramTranscriptionTaskSnapshot], NoError> {
        updates.get() |> map { $0.filter { $0.key.accountId == accountId } }
    }

    public func snapshot(_ key: RegramTranscriptionTaskKey) -> RegramTranscriptionTaskSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]?.snapshot
    }

    private struct SideEffects {
        var disposables: [Disposable] = []
        var outcomes: [(Promise<Outcome>, Outcome)] = []
        var starts: [Entry] = []
        var publishedSnapshots: [RegramTranscriptionTaskSnapshot]?

        func run(_ startEntry: (Entry) -> Void, publish: ([RegramTranscriptionTaskSnapshot]) -> Void) {
            for disposable in disposables { disposable.dispose() }
            for (promise, outcome) in outcomes { promise.set(.single(outcome)) }
            if let snapshots = publishedSnapshots { publish(snapshots) }
            for entry in starts { startEntry(entry) }
        }
    }

    public func perform(key: RegramTranscriptionTaskKey, revision: Int64, threadId: Int64? = nil, operation: @escaping (@escaping () -> Bool) -> Signal<Void, RGTranscriptionError>) -> Signal<Void, RGTranscriptionError> {
        Signal { subscriber in
            let entry: Entry
            var effects = SideEffects()
            self.lock.lock()
            if let existing = self.entries[key], existing.state == .running, existing.revision == revision {
                entry = existing
            } else {
                if let previous = self.entries[key], previous.state == .running {
                    self.finish(previous, state: .cancelled, outcome: .failure(.cancelled), effects: &effects)
                }
                entry = Entry(key: key, revision: revision, threadId: threadId, operation: operation)
                self.entries[key] = entry
                self.prune()
                if self.suspended {
                    self.finish(entry, state: .interrupted, outcome: .failure(.cancelled), effects: &effects)
                } else {
                    effects.publishedSnapshots = self.currentSnapshotsLocked()
                    effects.starts.append(entry)
                }
            }
            self.lock.unlock()
            effects.run({ self.start($0) }, publish: { self.updates.set($0) })
            return entry.outcome.get().start(next: { outcome in
                switch outcome {
                case .success: subscriber.putNext(()); subscriber.putCompletion()
                case let .failure(error): subscriber.putError(error)
                }
            })
        }
    }

    public func cancel(_ key: RegramTranscriptionTaskKey) {
        var effects = SideEffects()
        lock.lock()
        if let entry = entries[key], entry.state == .running {
            finish(entry, state: .cancelled, outcome: .failure(.cancelled), effects: &effects)
        }
        lock.unlock()
        effects.run({ self.start($0) }, publish: { self.updates.set($0) })
    }

    public func retry(_ key: RegramTranscriptionTaskKey) {
        var effects = SideEffects()
        lock.lock()
        if !suspended, let previous = entries[key], previous.state != .running {
            let entry = Entry(key: key, revision: previous.revision, threadId: previous.threadId, operation: previous.operation)
            entries[key] = entry
            effects.publishedSnapshots = currentSnapshotsLocked()
            effects.starts.append(entry)
        }
        lock.unlock()
        effects.run({ self.start($0) }, publish: { self.updates.set($0) })
    }

    public func cancelAccount(_ accountId: Int64) {
        var effects = SideEffects()
        lock.lock()
        let removed = entries.values.filter { $0.key.accountId == accountId }
        for entry in removed {
            if entry.state == .running { finish(entry, state: .cancelled, outcome: .failure(.cancelled), effects: &effects) }
            entries.removeValue(forKey: entry.key)
        }
        effects.publishedSnapshots = currentSnapshotsLocked()
        lock.unlock()
        effects.run({ self.start($0) }, publish: { self.updates.set($0) })
    }

    public func suspend() {
        var effects = SideEffects()
        lock.lock()
        suspended = true
        for entry in Array(entries.values) where entry.state == .running {
            finish(entry, state: .interrupted, outcome: .failure(.cancelled), effects: &effects)
        }
        lock.unlock()
        effects.run({ self.start($0) }, publish: { self.updates.set($0) })
    }

    public func resume() {
        var effects = SideEffects()
        lock.lock()
        suspended = false
        for previous in Array(entries.values) where previous.state == .interrupted {
            let entry = Entry(key: previous.key, revision: previous.revision, threadId: previous.threadId, operation: previous.operation)
            entries[previous.key] = entry
            effects.starts.append(entry)
        }
        if !effects.starts.isEmpty {
            effects.publishedSnapshots = currentSnapshotsLocked()
        }
        lock.unlock()
        effects.run({ self.start($0) }, publish: { self.updates.set($0) })
    }

    public func clearFinished(accountId: Int64) {
        lock.lock()
        entries = entries.filter { $0.key.accountId != accountId || $0.value.state == .running || $0.value.state == .interrupted }
        let snapshots = currentSnapshotsLocked()
        lock.unlock()
        updates.set(snapshots)
    }

    private func start(_ entry: Entry) {
        let isCurrent = { [weak self, weak entry] () -> Bool in
            guard let self, let entry else { return false }
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.entries[entry.key] === entry && entry.state == .running && !self.suspended
        }
        entry.request.set(entry.operation(isCurrent).start(error: { [weak self, weak entry] error in
            guard let self, let entry else { return }
            var effects = SideEffects()
            self.lock.lock()
            if self.entries[entry.key] === entry && entry.state == .running && !self.suspended {
                self.finish(entry, state: .failed, outcome: .failure(error), effects: &effects)
            }
            self.lock.unlock()
            effects.run({ self.start($0) }, publish: { self.updates.set($0) })
        }, completed: { [weak self, weak entry] in
            guard let self, let entry else { return }
            var effects = SideEffects()
            self.lock.lock()
            if self.entries[entry.key] === entry && entry.state == .running && !self.suspended {
                self.finish(entry, state: .completed, outcome: .success, effects: &effects)
            }
            self.lock.unlock()
            effects.run({ self.start($0) }, publish: { self.updates.set($0) })
        }))
    }

    private func finish(_ entry: Entry, state: RegramTranscriptionTaskState, outcome: Outcome, effects: inout SideEffects) {
        entry.state = state
        entry.updatedAt = Date().timeIntervalSince1970
        if case let .failure(error) = outcome { entry.error = error.localizedDescription }
        effects.disposables.append(entry.request)
        effects.outcomes.append((entry.outcome, outcome))
        prune()
        effects.publishedSnapshots = currentSnapshotsLocked()
    }

    private func prune() {
        guard entries.count > 100 else { return }
        let finished = entries.values.filter { $0.state != .running && $0.state != .interrupted }.sorted { $0.updatedAt < $1.updatedAt }
        for entry in finished.prefix(max(0, entries.count - 100)) { entries.removeValue(forKey: entry.key) }
    }

    private func currentSnapshotsLocked() -> [RegramTranscriptionTaskSnapshot] {
        entries.values.map(\.snapshot).sorted { $0.updatedAt > $1.updatedAt }
    }
}
