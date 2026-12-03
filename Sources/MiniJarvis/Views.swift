import SwiftUI
import AppKit
import AVFoundation
import MiniJarvisCore

struct PixelCharacter: View {
    @ObservedObject var model: ChatModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let shape = [
        "................", ".......##.......", "......#AA#......", ".......##.......",
        "....########....", "...#BBBBBBBB#...", "..#BBCCCCCCBB#..", "..#BCCCCCCCCB#..",
        "..#BCCECCECCB#..", "..#BCCCCCCCCB#..", "..#BCCCCCCCCB#..", "...#BBBBBBBB#...",
        "....##BB##......", "...#ABBBB A#....", "...###..###.....", "................"
    ]
    var body: some View {
        TimelineView(.periodic(from: .now, by: reduceMotion ? 3600 : (model.activity == .idle ? 1 : 0.16))) { timeline in
            let tick = Int(timeline.date.timeIntervalSinceReferenceDate * (model.activity == .idle ? 1 : 6))
            Canvas { context, size in
                let pixel: CGFloat = 4
                let origin = CGPoint(x: (size.width - 64) / 2, y: (size.height - 64) / 2 + (reduceMotion ? 0 : CGFloat(tick % 2)))
                let phase = reduceMotion ? 0 : tick % 6
                let accent: Color = model.activity == .error ? .orange : model.activity == .listening ? .green : model.activity == .thinking ? .purple : .cyan
                for (y, row) in shape.enumerated() {
                    for (x, code) in row.enumerated() {
                        let color: Color
                        switch code {
                        case "#": color = Color(red: 0.08, green: 0.15, blue: 0.19)
                        case "A": color = accent
                        case "B": color = model.activity == .listening && phase < 3 ? Color(red: 0.20, green: 0.75, blue: 0.49) : Color(red: 0.25, green: 0.57, blue: 0.62)
                        case "C": color = Color(red: 0.67, green: 0.90, blue: 0.89)
                        case "E": color = model.activity == .idle && tick % 7 == 0 ? Color(red: 0.67, green: 0.90, blue: 0.89) : (model.activity == .thinking && phase < 3 ? .purple : Color(red: 0.05, green: 0.18, blue: 0.21))
                        default: continue
                        }
                        context.fill(Path(CGRect(x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(y) * pixel, width: pixel, height: pixel)), with: .color(color))
                    }
                }
                if model.activity != .idle {
                    let mouthHeight: CGFloat = model.activity == .speaking ? (phase % 3 == 0 ? 8 : 4) : 3
                    let mouthWidth: CGFloat = model.activity == .listening ? 8 : 12
                    context.fill(Path(CGRect(x: origin.x + 32 - mouthWidth / 2, y: origin.y + 39, width: mouthWidth, height: mouthHeight)), with: .color(accent))
                    if model.activity == .thinking {
                        let x = origin.x + CGFloat(phase % 3 + 6) * pixel
                        context.fill(Path(CGRect(x: x, y: origin.y + 24, width: pixel, height: pixel)), with: .color(.purple))
                    }
                }
            }
        }
        .frame(width: 96, height: 96)
        .accessibilityLabel("Mini Jarvis. \(model.activity.rawValue)")
    }
}

struct ChatView: View {
    @ObservedObject var model: ChatModel
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "sparkle").foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mini Jarvis").font(.headline)
                    Text(model.activity == .idle ? "Заметки и проекты" : model.activity.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: model.listProjects) { Image(systemName: "list.bullet") }.help("Список проектов")
            }.buttonStyle(.borderless).padding(16)
            Divider()
            HStack {
                Picker("Проект", selection: $model.currentProject) {
                    Text("Определить из вопроса").tag("")
                    ForEach(model.projects) { Text($0.name).tag($0.id) }
                }.labelsHidden().disabled(model.busy)
                Button(action: model.refreshIndex) { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).disabled(model.indexLoading).help("Перечитать индекс")
            }.padding(.horizontal, 16).padding(.vertical, 9)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(model.entries) { entry in
                            VStack(alignment: .leading, spacing: 7) {
                                Text((entry.role == "user" ? "ВЫ" : "JARVIS") + (entry.channel.isEmpty ? "" : " · " + entry.channel)).font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(.secondary)
                                Text(entry.text.isEmpty ? "Готовлю ответ…" : entry.text)
                                    .font(.system(size: 13)).textSelection(.enabled)
                                    .foregroundStyle(entry.isError ? Color.orange : Color.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if !entry.sources.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(Array(entry.sources.enumerated()), id: \.element.id) { i, source in
                                            Link(destination: source.url) {
                                                Text("[\(i + 1)] \(source.url.lastPathComponent)\(source.truncated ? " · выдержка" : "")").font(.caption)
                                            }.help(source.url.path + "\nИзменён: " + source.modified.formatted())
                                        }
                                    }
                                }
                                if entry.noteID != nil, entry.noteKind != "command" {
                                    HStack(spacing: 12) {
                                        if entry.noteKind == "note" {
                                            Menu("Другой раздел") { ForEach(model.sections, id: \.self) { name in Button(name) { model.act(.move(name), on: entry) } } }.fixedSize()
                                            Button("Отменить") { model.act(.undo, on: entry) }
                                        } else { Button("Сохранить как заметку") { model.act(.asNote, on: entry) } }
                                    }.font(.caption).menuStyle(.borderlessButton).buttonStyle(.borderless)
                                }
                                if entry.role == "assistant", !entry.text.isEmpty, !entry.isError {
                                    Button { model.speak(entry) } label: { Label("Прочитать", systemImage: "speaker.wave.2") }.font(.caption).buttonStyle(.borderless).disabled(model.busy)
                                }
                            }
                            .padding(12)
                            .background(entry.role == "user" ? Color.teal.opacity(0.10) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                        }
                        if !model.candidates.isEmpty {
                            ForEach(model.candidates) { project in
                                Button { model.choose(project) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(project.name).fontWeight(.medium)
                                        Text(project.directory).font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.bordered)
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(16)
                }
                .onChange(of: model.entries.last?.text) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: model.candidates.count) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
            if model.activity == .listening {
                HStack { Image(systemName: "mic.fill").foregroundStyle(.green); Text(model.partial.isEmpty ? "Говорите. Нажмите ещё раз, чтобы отправить." : model.partial).lineLimit(3); Spacer() }
                    .font(.caption).padding(12).background(Color.green.opacity(0.08))
            }
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                Button(action: model.characterClick) { Image(systemName: model.activity == .listening ? "stop.circle.fill" : "mic") }
                    .disabled(model.requestingVoice).help("Начать / завершить запись")
                TextField("Запиши мысль или спроси…", text: $model.input, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...4).focused($focused)
                    .onSubmit { if !model.busy { model.send() } }
                if model.busy || model.activity == .speaking {
                    Button(action: model.cancel) { Image(systemName: "stop.fill") }.help("Остановить")
                } else {
                    Button { model.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }.disabled(model.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.return, modifiers: .command)
                }
            }.buttonStyle(.borderless).padding(14)
            Text(model.status).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 10)
        }
        .frame(minWidth: 380, minHeight: 450)
        .background(.regularMaterial)
        .onAppear { focused = true; model.startFeed() }
    }
}

struct SettingsView: View {
    @ObservedObject var model: ChatModel
    private func voiceLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        let kind = voice.identifier.contains("super-compact") ? "компактный" : voice.quality == .premium ? "Premium" : voice.quality == .enhanced ? "Enhanced" : "стандартный"
        return "\(voice.name) — \(voice.language) — \(kind)"
    }
    var body: some View {
        Form {
            Section("Локальная модель") {
                TextField("API", text: $model.endpoint)
                TextField("Модель", text: $model.modelID)
                HStack {
                    Button("Проверить подключение", action: model.refreshModels)
                    if !model.loadedModels.isEmpty {
                        Menu("Загруженные модели") { ForEach(model.loadedModels, id: \.self) { id in Button(id) { model.modelID = id } } }
                    }
                }
                Text("Эта модель отвечает на вопросы о проектах. Заметки ведёт отдельный сервис Jarvis Notes.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Голос") {
                Toggle("Озвучивать ответы на голосовые вопросы", isOn: $model.speakReplies)
                Toggle("Подавать голос, пока думает", isOn: $model.thinkingSounds).disabled(!model.speakReplies)
                Toggle("С Bluetooth-наушниками слушать микрофоном Mac", isOn: $model.macMicrophone)
                Picker("Голос ответа", selection: $model.voiceID) {
                    ForEach(VoiceController.qwenVoices, id: \.self) { name in Text("Qwen — \(name)").tag("qwen:" + name) }
                    ForEach(model.voice.voices, id: \.identifier) { voice in
                        Text(voiceLabel(voice)).tag(voice.identifier)
                    }
                }
                Button("Послушать голос") { model.voice.speak("Привет! Я Мини Джарвис. Расскажу, что записано о ваших проектах.", voiceID: model.voiceID) }
                Text("Голоса Qwen работают локально. Первое озвучивание может занять время. Голос macOS оставлен как запасной вариант.").font(.caption).foregroundStyle(.secondary)
                Text("Русская речь распознаётся на Mac, только во время записи. Первое нажатие начинает запись, второе отправляет вопрос. Лимит — 60 секунд.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Проекты и данные") {
                Text(model.reader.indexURL.path).font(.caption).textSelection(.enabled)
                Text("Только файлы из индекса. Диалог хранится в памяти до выхода. Для нового проекта обновите существующий индекс своим обычным способом.").font(.caption).foregroundStyle(.secondary)
                Button("Очистить диалог", action: model.clearConversation)
            }
            Text(model.status).font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped).frame(width: 470, height: 610).onAppear { model.validateVoiceSelection() }
    }
}
