import Foundation
import Testing
@testable import ImporterCore

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
        await Task.yield()
    }
}

@MainActor @Test
func changeLimitAndCancel() async throws {
    let slots = PlaybackSlots(limit: 4)
    var entered = 0
    var workers: [Task<Void, Error>] = []
    defer { workers.forEach { $0.cancel() } }
    for _ in 0..<12 {
        workers.append(Task {
            try await slots.withSlot {
                entered += 1
                try await Task.sleep(for: .seconds(30))
            }
        })
    }
    try await waitUntil { entered == 4 }
    #expect(slots.active == 4)
    slots.resize(8)
    try await waitUntil { entered == 8 }
    #expect(slots.active == 8)
    slots.resize(4)
    #expect(slots.active == 8)
    workers.forEach { $0.cancel() }
    for worker in workers { _ = await worker.result }
    #expect(slots.active == 0)
    #expect(entered == 8)
    let available = try await slots.withSlot { slots.active }
    #expect(available == 1)
    #expect(slots.active == 0)
}

@MainActor private final class Peak { var value = 0 }

@MainActor @Test(arguments: [4, 8, 12, 16])
func parallelLimit(_ limit: Int) async throws {
    let pool = PlaybackSlots(limit: limit)
    let peak = Peak()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<64 {
            group.addTask {
                try await pool.withSlot {
                    peak.value = max(peak.value, pool.active)
                    try await waitUntil { peak.value == limit }
                }
            }
        }
        try await group.waitForAll()
    }
    #expect(peak.value == limit)
    #expect(pool.active == 0)
}
