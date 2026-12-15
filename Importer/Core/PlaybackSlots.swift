import Foundation
import Observation

/// Keep AVPlayer creation and slot ownership on the same actor.
@MainActor @Observable
final class PlaybackSlots {
    static let options = [4, 8, 12, 16]
    private(set) var active = 0
    private(set) var limit: Int
    @ObservationIgnored private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

    init(limit: Int) {
        self.limit = Self.options.contains(limit) ? limit : 8
    }

    func resize(_ value: Int) {
        guard Self.options.contains(value) else { return }
        limit = value
        drain()
    }

    func withSlot<T: Sendable>(_ operation: @MainActor () async throws -> T) async throws -> T {
        try Task.checkCancellation()
        if active < limit {
            active += 1
        } else {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiters.append((id, continuation))
                }
            } onCancel: {
                Task { @MainActor in
                    if let index = self.waiters.firstIndex(where: { $0.0 == id }) {
                        self.waiters.remove(at: index).1.resume(throwing: CancellationError())
                    }
                }
            }
        }
        defer {
            active -= 1
            drain()
        }
        try Task.checkCancellation()
        return try await operation()
    }

    private func drain() {
        while active < limit && !waiters.isEmpty {
            active += 1
            waiters.removeFirst().1.resume()
        }
    }
}
