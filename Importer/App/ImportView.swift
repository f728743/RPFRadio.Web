import SwiftUI

struct ImportView: View {
    @AppStorage("nextOffset") private var offset = 0
    @State private var token = ""
    @State private var upload = false
    @State private var continuous = false
    @State private var running = false
    @State private var status = "Готов к проверке"
    @State private var tested = 0
    @State private var passed = 0
    @State private var ssl = 0
    @State private var sent = 0
    @Environment(\.scenePhase) private var phase
    private var sample: Bool {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("--sample")
        #else
        false
        #endif
    }
    private var size: Int { sample ? 6 : 20 }
    @State private var lastFile: URL?

    var body: some View {
        NavigationStack {
            Form {
                Section("Radio Browser") {
                    Toggle("До конца каталога", isOn: $continuous)
                    Toggle("Отправлять на rpfradio.ru", isOn: $upload)
                    if upload {
                        SecureField("Токен импорта", text: $token)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    LabeledContent("Начальная позиция", value: String(offset))
                    Button("Начать с первой станции") { offset = 0 }
                }.disabled(running)
                Section("Проверка HTTPS") {
                    Text(status)
                    if let lastFile {
                        ShareLink("Экспорт последней проверки", item: lastFile)
                    }
                    LabeledContent("Проверено", value: String(tested))
                    LabeledContent("Воспроизводятся", value: String(passed))
                    LabeledContent("С ошибками TLS", value: String(ssl))
                    LabeledContent("Принято сервером", value: String(sent))
                    Button(running ? "Остановить" : "Запустить") { running.toggle() }
                        .disabled(!running && upload && token.count < 32)
                }
                Text("Пакеты по 20 станций. Оставьте приложение открытым. Без отправки позиция не сохраняется.")
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("RPF Importer")
            .onAppear {
                if sample { running = true }
            }
            .onChange(of: phase) { _, value in
                if value == .background { running = false }
            }
            .task(id: running) {
                guard running else { return }
                UIApplication.shared.isIdleTimerDisabled = true
                defer { UIApplication.shared.isIdleTimerDisabled = false }
                do { try await run() }
                catch { status = Task.isCancelled ? "Остановлено" : error.localizedDescription }
                if !Task.isCancelled { running = false }
            }
        }
    }

    private func run() async throws {
        tested = 0
        passed = 0
        sent = 0
        ssl = 0
        var position = sample ? 0 : offset
        let file = URL.documentsDirectory.appending(path: "ios-checks.jsonl")
        try Data().write(to: file, options: .atomic)
        lastFile = nil
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        repeat {
            status = "Загрузка с позиции \(position)…"
            let stations = try await Transport.stations(offset: position, limit: size)
            if stations.isEmpty { status = "Конец каталога"; return }
            var batch: [Check] = []
            let valid = stations.filter {
                !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                UUID(uuidString: $0.stationuuid) != nil
            }
            try await withThrowingTaskGroup(of: Check.self) { group in
                var queue = valid.makeIterator()
                for station in valid.prefix(4) {
                    _ = queue.next()
                    group.addTask { try await Probe.check(station) }
                }
                for try await result in group {
                    try Task.checkCancellation()
                    status = result.name
                    var line = try JSONEncoder().encode(result)
                    line.append(10)
                    try handle.write(contentsOf: line)
                    lastFile = file
                    batch.append(result)
                    tested += 1
                    if result.ios_playable { passed += 1 }
                    if result.attempts.contains(where: \.sslFailure) { ssl += 1 }
                    if let station = queue.next() {
                        group.addTask { try await Probe.check(station) }
                    }
                }
            }
            try Task.checkCancellation()
            if upload && !sample && !batch.isEmpty {
                status = "Отправка результатов…"
                try await Transport.send(batch, token: token)
                sent += batch.count
            }
            position += stations.count
            if upload && !sample { offset = position }
            if stations.count < size { status = "Конец каталога"; return }
        } while continuous && !sample
        status = "Пакет проверен"
    }
}
