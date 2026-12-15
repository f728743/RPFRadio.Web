import Foundation
import Testing

@testable import ImporterCore

private func snapshot(_ ids: [String]) throws -> Data {
    try JSONEncoder().encode(
        ids.map { ["stationuuid": $0, "name": " ", "url": "http://radio.example/live"] })
}

@Test func resumeRetryAndAcknowledge() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let ids = [UUID().uuidString, UUID().uuidString]
    let queue = try QueueStore(file: file)
    try await queue.replace(snapshot(ids + ids))
    let stations = try await queue.next(after: "")
    #expect(stations.count == 2)
    let good = stations[0].report(working: stations[0].candidates.first)
    #expect(good.name == "radio.example")
    try await queue.finish(good)
    let resumed = try QueueStore(file: file)
    #expect(try await resumed.counts().pending == 1)
    let rest = try await resumed.next(after: "")
    #expect(rest.map(\.stationuuid) == [stations[1].stationuuid])
    try await resumed.finish(stations[1].report(working: nil))
    let old = try await resumed.batch()
    #expect(old.count == 2)
    try await resumed.retryFailures()
    #expect(try await resumed.counts().pending == 1)
    try await resumed.finish(stations[1].report(working: stations[1].candidates.first))
    try await resumed.acknowledge(old)
    #expect(try await resumed.counts().waiting == 1)
    #expect(try await resumed.counts().good == 2)
    await #expect(throws: URLError.self) { try await resumed.replace(snapshot(["broken"])) }
    #expect(try await resumed.counts().total == 2)
    try await resumed.replace(snapshot(ids))
    #expect(try await resumed.batch().count == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["RPF_SNAPSHOT"] != nil))
func fullSnapshot() async throws {
    guard let path = ProcessInfo.processInfo.environment["RPF_SNAPSHOT"] else { return }
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let queue = try QueueStore(file: file)
    try await queue.replace(Data(contentsOf: URL(filePath: path), options: .mappedIfSafe))
    let counts = try await queue.counts()
    var ids = Set<String>()
    var cursor = ""
    while true {
        let page = try await queue.next(after: cursor, limit: 500)
        guard let last = page.last else { break }
        ids.formUnion(page.map(\.stationuuid))
        cursor = last.stationuuid.lowercased()
    }
    print("Snapshot:", counts.total, "unique IDs:", ids.count)
    #expect(ids.count == counts.total && ids.count > 60_000)
}

@Test func sendInBatchesAndResumeWithoutDuplicates() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let queue = try QueueStore(file: file)
    let ids = (0..<123).map { _ in UUID().uuidString }
    try await queue.replace(snapshot(ids))
    var cursor = ""
    var seen = Set<String>()
    while true {
        let page = try await queue.next(after: cursor, limit: 17)
        guard let last = page.last else { break }
        for station in page {
            let url = try #require(station.candidates.first)
            let result = station.report(working: url, attempts: [Attempt(url, "ok")])
            try await queue.finish(result)
            try await queue.finish(result)
        }
        cursor = last.stationuuid.lowercased()
    }
    #expect(try await queue.counts().waiting == 123)
    let unconfirmed = try await queue.batch()
    let reopened = try QueueStore(file: file)
    #expect(try await reopened.batch().map(\.id) == unconfirmed.map(\.id))
    for size in [50, 50, 23] {
        let reports = try await reopened.batch()
        #expect(reports.count == size)
        #expect(try JSONEncoder().encode(reports.map(\.report)).count <= 1_048_576)
        seen.formUnion(reports.map(\.report.stationuuid))
        try await reopened.acknowledge(reports)
    }
    #expect(seen == Set(ids))
    #expect(try await reopened.counts().waiting == 0)
    #expect(try await reopened.counts().pending == 0)
    let export = file.appendingPathExtension("jsonl")
    defer { try? FileManager.default.removeItem(at: export) }
    try await reopened.export(to: export)
    #expect(try String(contentsOf: export, encoding: .utf8).split(separator: "\n").count == 123)
}
