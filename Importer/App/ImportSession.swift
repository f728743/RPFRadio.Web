import SwiftUI

@MainActor @Observable
final class ImportSession {
    enum Mode { case resume, refresh, failed }
    let slots = PlaybackSlots(limit: UserDefaults.standard.integer(forKey: "streamLimit"))
    var streamLimit: Int {
        get { slots.limit }
        set {
            slots.resize(newValue)
            UserDefaults.standard.set(slots.limit, forKey: "streamLimit")
        }
    }

    private var store: QueueStore?
    private var scan: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var started = Date()
    private var completed = 0
    var counts = Counts()
    var status = "Подготовка…"
    var delivery = ""
    var sent = 0
    var token = ""
    var automatic = false
    var exportURL: URL?
    var exporting = false
    var checking: Bool { scan != nil }
    var sending: Bool { sender != nil }
    var ready: Bool { store != nil }
    var sample: Bool {
        #if targetEnvironment(simulator)
            ProcessInfo.processInfo.arguments.contains("--sample")
        #else
            false
        #endif
    }

    func open() async {
        guard store == nil else { return }
        do {
            var root = URL.applicationSupportDirectory.appending(
                path: "RadioBrowser", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            let queue = try QueueStore(
                file: root.appending(path: sample ? "sample.sqlite" : "catalog.sqlite"))
            store = queue
            counts = try await queue.counts()
            status = counts.total == 0 ? "Каталог ещё не загружен" : "Сохранённая очередь открыта"
            if sample { start(.refresh) }
        } catch {
            store = nil
            status = error.localizedDescription
        }
    }

    func rate(at now: Date) -> Double {
        guard completed > 0 else { return 0 }
        return Double(completed) / max(1, now.timeIntervalSince(started))
    }

    func pause() {
        scan?.cancel()
        sender?.cancel()
    }

    func stopSending() { sender?.cancel() }

    func start(_ mode: Mode) {
        guard let store, !checking else { return }
        exportURL = nil
        completed = 0
        scan = Task {
            defer {
                scan = nil
                UIApplication.shared.isIdleTimerDisabled = sending
            }
            UIApplication.shared.isIdleTimerDisabled = true
            do {
                if mode == .refresh || counts.total == 0 {
                    status = "Загружаю список Radio Browser…"
                    let data = try await Transport.snapshot(sample: sample)
                    try Task.checkCancellation()
                    status = "Сохраняю список на устройстве…"
                    try await store.replace(data)
                } else if mode == .failed {
                    try await store.retryFailures()
                }
                counts = try await store.counts()
                try Task.checkCancellation()
                started = Date()
                status = "Проверяю потоки…"
                if automatic { send() }
                try await checkQueue(store)
                try Task.checkCancellation()
                status = "Проверка завершена"
            } catch {
                status = Task.isCancelled ? "Пауза · прогресс сохранён" : error.localizedDescription
            }
            if let current = try? await store.counts() { counts = current }
        }
    }

    private func checkQueue(_ store: QueueStore) async throws {
        let pool = slots
        var cursor = ""
        var waiting: [Station] = []
        try await withThrowingTaskGroup(of: Check.self) { group in
            var active = 0
            var end = false
            while true {
                try Task.checkCancellation()
                while active < pool.limit + 8 && !end {
                    if waiting.isEmpty {
                        let page = try await store.next(after: cursor)
                        guard let last = page.last else {
                            end = true
                            break
                        }
                        cursor = last.stationuuid.lowercased()
                        waiting = page.reversed()
                    }
                    if let station = waiting.popLast() {
                        group.addTask { try await Probe.check(station, slots: pool) }
                        active += 1
                    }
                }
                guard let result = try await group.next() else { break }
                active -= 1
                counts = try await store.finish(result)
                completed += 1
                status = result.name
            }
        }
    }

    func send() {
        guard !sample, !sending, let store, token.count >= 32 else { return }
        let key = token
        sender = Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                sender = nil
                UIApplication.shared.isIdleTimerDisabled = checking
            }
            var failures = 0
            do {
                while true {
                    try Task.checkCancellation()
                    let batch = try await store.batch()
                    if batch.isEmpty {
                        if !checking { break }
                        delivery = "Ожидаю результаты"
                        try await Task.sleep(for: .seconds(5))
                        continue
                    }
                    do {
                        delivery = "Отправляю пакет · \(batch.count)"
                        try await Transport.send(batch.map(\.report), token: key)
                    } catch {
                        try Task.checkCancellation()
                        let code = (error as NSError).code
                        failures += 1
                        if failures > 3 || ((400..<500).contains(code) && code != 429) { throw error }
                        let delay = 5 * (1 << (failures - 1))
                        delivery = "Нет подтверждения · повтор через \(delay) с"
                        try await Task.sleep(for: .seconds(delay))
                        continue
                    }
                    failures = 0
                    try await store.acknowledge(batch)
                    counts = try await store.counts()
                    sent += batch.count
                    if checking { try await Task.sleep(for: .seconds(5)) }
                }
                delivery = "Все результаты отправлены"
            } catch {
                delivery =
                    Task.isCancelled
                    ? "Отправка остановлена" : error.localizedDescription + " · Очередь сохранена"
            }
        }
    }

    func export() async {
        guard let store, !exporting else { return }
        exporting = true
        defer { exporting = false }
        let file = URL.documentsDirectory.appending(
            path: sample ? "sample-checks.jsonl" : "ios-checks.jsonl")
        do {
            try await store.export(to: file)
            exportURL = file
        } catch { status = error.localizedDescription }
    }
}
