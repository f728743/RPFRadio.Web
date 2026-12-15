import SwiftUI

struct ImportView: View {
    @Environment(\.scenePhase) private var phase
    @Bindable var session: ImportSession
    @State private var refresh = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Одновременные потоки", selection: $session.streamLimit) {
                        ForEach(PlaybackSlots.options, id: \.self) { value in
                            Text(String(value)).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                    if session.checking {
                        LabeledContent("Активных плееров", value: String(session.slots.active))
                    }
                } header: {
                    Text("Одновременные потоки")
                } footer: {
                    Text("Можно менять во время проверки. Если растёт число ошибок или устройство греется, уменьшите число потоков.")
                }
                progress
                actions
                if !session.sample { upload }
                if session.counts.done > 0 && !session.checking {
                    Section("Отчёт за текущий обход") {
                        if let file = session.exportURL {
                            ShareLink("Поделиться JSONL", item: file)
                        } else {
                            Button("Подготовить JSONL") { Task { await session.export() } }
                                .disabled(session.exporting)
                        }
                    }
                }
            }
            .navigationTitle("RPF Importer")
            .task { await session.open() }
            .onChange(of: phase) { _, value in
                if value == .background { session.pause() }
            }
            .confirmationDialog("Загрузить новый список и начать проверку заново?", isPresented: $refresh) {
                Button("Обновить весь каталог", role: .destructive) { session.start(.refresh) }
            } message: {
                Text(
                    "Текущий прогресс заменится после загрузки. Неотправленные результаты останутся в очереди до отправки или повторной проверки."
                )
            }
        }
    }

    private var progress: some View {
        let c = session.counts
        return Section("Radio Browser") {
            if c.total > 0 {
                let fraction = Double(c.done) / Double(c.total)
                ProgressView(value: fraction) {
                    Text("\(c.done) из \(c.total)").monospacedDigit()
                } currentValueLabel: {
                    Text(fraction.formatted(.percent.precision(.fractionLength(2))))
                }
                LabeledContent("Работают на iOS", value: String(c.good))
                LabeledContent("Не открылись", value: String(c.done - c.good))
                LabeledContent("Была ошибка TLS", value: String(c.tls))
                if session.checking {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let speed = session.rate(at: context.date)
                        if speed > 0 {
                            LabeledContent("Станций в минуту", value: String(Int(speed * 60)))
                            let seconds = Int(Double(c.pending) / speed)
                            LabeledContent(
                                "Осталось примерно", value: "\(seconds/3600) ч \(seconds%3600/60) мин")
                        }
                    }
                }
            } else if session.checking {
                ProgressView()
            }
            Text(session.status).foregroundStyle(.secondary).lineLimit(3)
        }
    }

    private var actions: some View {
        Section {
            if session.checking {
                Button("Пауза", role: .cancel) { session.pause() }
            } else {
                if session.counts.total == 0 || session.counts.pending > 0 {
                    Button(session.counts.total == 0 ? "Загрузить и проверить все" : "Продолжить проверку") {
                        session.start(.resume)
                    }
                }
                if session.counts.total > 0 {
                    if session.counts.pending == 0 && session.counts.done > session.counts.good {
                        Button("Перепроверить только недоступные") { session.start(.failed) }
                    }
                    Button("Загрузить каталог заново") { refresh = true }
                }
            }
        } footer: {
            Text(
                "Оставьте приложение открытым на Wi-Fi. При сворачивании проверка приостановится. Каждая завершённая проверка сохраняется."
            )
        }.disabled(!session.ready || session.exporting)
    }

    private var upload: some View {
        Section("Отправка на rpfradio.ru") {
            LabeledContent("В очереди", value: String(session.counts.waiting))
            LabeledContent("Принято за сеанс", value: String(session.sent))
            SecureField("Токен импорта", text: $session.token)
                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(session.sending)
            Toggle("Отправлять при запуске проверки", isOn: $session.automatic)
                .disabled(session.checking || session.token.count < 32)
            if session.sending {
                Button("Остановить отправку") { session.stopSending() }
            } else {
                Button("Отправить очередь") { session.send() }
                    .disabled(session.token.count < 32 || (session.counts.waiting == 0 && !session.checking))
            }
            if !session.delivery.isEmpty { Text(session.delivery).foregroundStyle(.secondary) }
        }
    }
}
