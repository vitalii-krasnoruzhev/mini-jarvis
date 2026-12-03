import AppKit
import AVFoundation
import SwiftUI
import MiniJarvisCore

enum Activity: String { case idle = "Ожидание", listening = "Слушаю…", thinking = "Думаю…", speaking = "Говорю…", error = "Ошибка" }
struct ChatEntry: Identifiable {
    let id = UUID()
    let role: String
    var text: String
    var sources: [SourceExcerpt] = []
    var projectID: String? = nil
    var isError = false
    var channel = ""
    var noteID: Int? = nil
    var noteKind = ""
}

@MainActor final class ChatModel: ObservableObject {
    @Published var activity: Activity = .idle
    @Published var entries: [ChatEntry] = []
    @Published var input = ""
    @Published var projects: [Project] = []
    @Published var currentProject = ""
    @Published var candidates: [Project] = []
    @Published var status = "Только чтение · локальный AI"
    @Published var partial = ""
    @Published var requestingVoice = false
    @Published var indexLoading = false
    @Published var loadedModels: [String] = []
    @Published var endpoint: String { didSet { UserDefaults.standard.set(endpoint, forKey: "endpoint") } }
    @Published var modelID: String { didSet { UserDefaults.standard.set(modelID, forKey: "modelID") } }
    @Published var voiceID: String { didSet { UserDefaults.standard.set(voiceID, forKey: "voiceID") } }
    @Published var speakReplies: Bool { didSet { UserDefaults.standard.set(speakReplies, forKey: "speakReplies") } }
    @Published var thinkingSounds: Bool { didSet { UserDefaults.standard.set(thinkingSounds, forKey: "thinkingSounds") } }
    @Published var macMicrophone: Bool { didSet { UserDefaults.standard.set(macMicrophone, forKey: "macMicrophone"); voice.preferMacMicrophone = macMicrophone } }
    @Published var sections: [String] = []
    let voice = VoiceController()
    private let notes = NotesClient()
    private var lastNote = -1
    private var feedTask: Task<Void, Never>?
    let reader: ProjectReader
    private var requestTask: Task<Void, Never>?
    private var requestID = UUID()
    private var streamingMessageID: UUID?
    private var pendingQuestion: String?
    private var pendingVoice = false
    private var pendingID: Int?
    private var cueTask: Task<Void, Never>?
    private var turns = 0
    private var aboutAll = false  // the last answer was about all projects
    private static let overviewSpeech = 900
    var showChat: (() -> Void)?
    var busy: Bool { requestTask != nil || requestingVoice || activity == .listening }

    init() {
        let defaults = UserDefaults.standard
        endpoint = defaults.string(forKey: "endpoint") ?? "http://127.0.0.1:1234"
        modelID = defaults.string(forKey: "modelID") ?? "google/gemma-4-26b-a4b-qat"
        let savedVoice = defaults.string(forKey: "voiceID")
        let systemVoices = AVSpeechSynthesisVoice.speechVoices()
        voiceID = savedVoice.flatMap { id in systemVoices.contains(where: { $0.identifier == id }) || VoiceController.qwenVoices.contains(where: { id == "qwen:" + $0 }) ? id : nil } ?? systemVoices.first(where: { $0.language.hasPrefix("ru") })?.identifier ?? systemVoices.first?.identifier ?? ""
        speakReplies = defaults.object(forKey: "speakReplies") as? Bool ?? true
        macMicrophone = defaults.object(forKey: "macMicrophone") as? Bool ?? true
        thinkingSounds = defaults.object(forKey: "thinkingSounds") as? Bool ?? true
        reader = ProjectReader(indexURL: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/CODE's/PROJECTS_INDEX.md"))
        voice.preferMacMicrophone = macMicrophone
        voice.onSpeaking = { [weak self] speaking in
            guard let self else { return }
            if speaking { self.activity = .speaking }
            else if self.activity == .speaking { self.activity = .idle }
        }
        voice.onPartial = { [weak self] text in self?.partial = text }
        voice.onPreparingSpeech = { [weak self] in self?.activity = .thinking }
        voice.onSpeechError = { [weak self] error in self?.report(error) }
        entries.append(ChatEntry(role: "assistant", text: "Привет! Скажи мысль, и я запишу её. Можно спросить о заметках или о проекте, а можно просто поговорить. Нажми на персонажа, чтобы начать и завершить запись."))
    }
    /// One feed for every channel: what was written in Telegram appears here too.
    func startFeed() {
        guard feedTask == nil else { return }
        feedTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pullFeed()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
    private func pullFeed() async {
        guard !busy, let feed = try? await notes.recent(after: max(lastNote, 0)), !busy else { return }
        sections = feed.sections
        let first = lastNote < 0
        for message in (first ? Array(feed.messages.suffix(10)) : feed.messages) where message.id > lastNote {
            guard message.kind != "project", first || message.source != "mac" else { continue }
            let channel = ["telegram": "Telegram", "watch": "Часы"][message.source] ?? ""
            entries.append(ChatEntry(role: "user", text: message.raw, channel: channel))
            entries.append(ChatEntry(role: "assistant", text: message.reply, channel: channel, noteID: message.id, noteKind: message.kind))
        }
        lastNote = max(lastNote, feed.messages.last?.id ?? 0)
        if entries.count > 60 { entries.removeFirst(entries.count - 60) }
    }
    func act(_ action: NotesAction, on entry: ChatEntry) {
        guard let id = entry.noteID else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await self.notes.act(action, id: id)
                guard let i = self.entries.firstIndex(where: { $0.id == entry.id }) else { return }
                self.entries[i].text = text
                if case .move = action {} else { self.entries[i].noteID = nil }
            } catch { self.report(error) }
        }
    }
    func refreshIndex() {
        guard !indexLoading else { return }
        indexLoading = true
        status = "Читаю индекс… Если macOS запрашивает доступ к Документам, разрешите чтение."
        let reader = self.reader
        Task { [weak self] in
            do {
                let index = try await Task.detached { try reader.loadIndex() }.value
                guard let self else { return }
                self.indexLoading = false
                self.projects = index.projects
                if !self.currentProject.isEmpty && !self.projects.contains(where: { $0.id == self.currentProject }) { self.currentProject = "" }
                self.status = "\(self.projects.count) проектов · только чтение"
            } catch { self?.indexLoading = false; self?.report(error) }
        }
    }
    func listProjects() {
        cancel()
        let text = projects.map { "• \($0.name) — \($0.purpose == "Unknown" ? "назначение не указано" : $0.purpose)\n  \($0.directory)" }.joined(separator: "\n\n")
        entries.append(ChatEntry(role: "assistant", text: text.isEmpty ? "Индекс проектов ещё не прочитан." : text))
    }
    func send(voiceQuestion: Bool = false, forced: ProjectResolution? = nil, answering: Int? = nil) {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard question.count <= 6_000 else { report(MiniError.message("Сократите вопрос до 6000 символов.")); return }
        cancel(); candidates = []; pendingQuestion = nil; input = ""
        let forcedID: String? = if case let .project(id)? = forced { id } else { forced == .overview ? ProjectResolver.all : nil }
        // A project picked by hand wins over the previous overview.
        if !currentProject.isEmpty { aboutAll = false }
        let previousProject = forcedID ?? (aboutAll ? ProjectResolver.all : currentProject.isEmpty ? nil : currentProject)
        entries.append(ChatEntry(role: "user", text: question, projectID: previousProject ?? ""))
        let asked = entries[entries.count - 1].id
        if entries.count > 60 { entries.removeFirst(entries.count - 60) }
        let token = UUID(); requestID = token; activity = .thinking
        if voiceQuestion { startCues() }
        let chosenModel = modelID
        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                // The shared notes core decides first; only project questions continue below.
                var sharedID = answering
                if forced == nil {
                    let answer = try await self.notes.send(question, id: token, projects: self.projects.map(\.name))
                    guard token == self.requestID else { return }
                    if self.lastNote < 0 { self.lastNote = answer.id }  // the feed must not show it twice
                    if answer.kind != "project" {
                        self.aboutAll = false
                        self.entries.append(ChatEntry(role: "assistant", text: answer.reply, noteID: answer.id, noteKind: answer.kind))
                        self.done(token)
                        if voiceQuestion && self.speakReplies { self.voice.speak(answer.reply, voiceID: self.voiceID) }
                        return
                    }
                    sharedID = answer.id
                }
                let notes = self.notes
                let share: (String) -> Void = { text in if let id = sharedID { Task { await notes.report(text, id: id) } } }
                let reader = self.reader
                let index = try await Task.detached { try reader.loadIndex() }.value
                try Task.checkCancellation()
                self.projects = index.projects
                var resolution = forced ?? ProjectResolver.resolve(question, projects: index.projects, current: previousProject)
                if resolution == .list {
                    let text = index.projects.map { "• \($0.name) — \($0.purpose == "Unknown" ? "назначение не указано" : $0.purpose)\n  \($0.directory)" }.joined(separator: "\n\n")
                    self.entries.append(ChatEntry(role: "assistant", text: text))
                    share(text); self.done(token); if voiceQuestion && self.speakReplies { self.voice.speak("Всего проектов: \(index.projects.count). " + index.projects.map(ProjectResolver.title).joined(separator: ", ") + ".", voiceID: self.voiceID) }; return
                }
                let client = LLMClient(endpoint: try LocalEndpoint(self.endpoint))
                if resolution == .semantic {
                    try await client.ensureLoaded(chosenModel)
                    resolution = try await client.route(question: question, projects: index.projects, current: previousProject, model: chosenModel)
                    try Task.checkCancellation()
                }
                if case let .clarify(ids) = resolution {
                    self.done(token)
                    self.askToChoose(question, projects: index.projects.filter { ids.contains($0.id) }, voice: voiceQuestion, id: sharedID)
                    return
                }
                let aboutAll = resolution == .overview
                self.aboutAll = aboutAll
                if let i = self.entries.firstIndex(where: { $0.id == asked }) {
                    if aboutAll { self.entries[i].projectID = ProjectResolver.all } else if case let .project(id) = resolution { self.entries[i].projectID = id }
                }
                if aboutAll {
                    self.currentProject = ""
                    let overview = await Task.detached(priority: .userInitiated) { reader.overview(index: index) }.value
                    try await self.answer(question, id: ProjectResolver.all, sources: [], warnings: [], client: client, model: chosenModel,
                                          token: token, voice: voiceQuestion, share: share) { history, onText in
                        try await client.answer(question: question, overview: overview, history: history, model: chosenModel, onText: onText)
                    }
                    return
                }
                guard case let .project(id) = resolution, let project = index.projects.first(where: { $0.id == id }) else {
                    self.done(token); self.askToChoose(question, projects: index.projects, voice: voiceQuestion, id: sharedID); return
                }
                self.currentProject = id
                let context = try await Task.detached(priority: .userInitiated) { try self.reader.context(project: project, index: index, question: question) }.value
                try Task.checkCancellation()
                guard token == self.requestID else { return }
                if context.sources.isEmpty {
                    let message = "Для «\(project.name)» недостаточно данных: " + context.warnings.joined(separator: " ") + " Неподдерживаемые форматы планов не разбираются."
                    self.entries.append(ChatEntry(role: "assistant", text: message, projectID: id)); share(message); self.done(token)
                    if voiceQuestion && self.speakReplies { self.voice.speak(message, voiceID: self.voiceID) }; return
                }
                try await self.answer(question, id: id, sources: context.sources, warnings: context.warnings, client: client, model: chosenModel,
                                      token: token, voice: voiceQuestion, share: share) { history, onText in
                    try await client.answer(question: question, context: context, history: history, model: chosenModel, onText: onText)
                }
            } catch {
                guard token == self.requestID else { return }
                self.markStreamInterrupted()
                self.requestTask = nil
                if self.input.isEmpty { self.input = question }  // nothing typed or spoken is lost
                if error is CancellationError || (error as? URLError)?.code == .cancelled { self.activity = .idle }
                else { self.report(error) }
            }
        }
    }
    /// Streams one answer about a project, or about all of them, into a new chat entry.
    private func answer(_ question: String, id: String, sources: [SourceExcerpt], warnings: [String], client: LLMClient, model: String,
                        token: UUID, voice: Bool, share: (String) -> Void,
                        ask: ([ConversationTurn], @escaping (String) async -> Void) async throws -> Bool) async throws {
        guard token == requestID else { return }
        let history = entries.dropLast().filter { $0.projectID == id && !$0.isError }.suffix(6).map { ConversationTurn(role: $0.role, content: $0.text) }
        try await client.ensureLoaded(model)
        try Task.checkCancellation()
        let entry = ChatEntry(role: "assistant", text: "", sources: sources, projectID: id)
        self.entries.append(entry)
        let offset = self.entries.count - 1
        // Stable message identity + request token keep late stream events out of newer conversations.
        let messageID = self.entries[offset].id
        self.streamingMessageID = messageID
        let clipped = try await ask(history) { [weak self] text in
            await MainActor.run {
                guard let self, token == self.requestID, let i = self.entries.firstIndex(where: { $0.id == messageID }) else { return }
                self.entries[i].text += text
            }
        }
        try Task.checkCancellation()
        guard token == self.requestID else { return }
        if let i = self.entries.firstIndex(where: { $0.id == messageID }) {
            if clipped { self.entries[i].text += "\n\nОтвет сокращён лимитом длины." }
            if !warnings.isEmpty { self.entries[i].text += "\n\n" + warnings.joined(separator: "\n") }
            let answer = self.entries[i].text
            share(answer)
            self.done(token)
            if voice && self.speakReplies { self.voice.speak(answer, voiceID: self.voiceID, limit: id == ProjectResolver.all ? Self.overviewSpeech : 400) }
        } else { self.done(token) }
    }
    /// Signs of life from the end of the question to the first word of the answer.
    private func startCues() {
        cueTask?.cancel()
        guard thinkingSounds, speakReplies else { return }
        var plan = ThinkingPlan(turn: turns)
        turns += 1
        cueTask = Task { [weak self] in
            var second = 1  // the tone was already heard when the question ended
            while !Task.isCancelled, let self, self.activity == .thinking {
                if let cue = plan.cue(second: second) { self.voice.cue(cue, voiceID: self.voiceID) }
                second += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    private func done(_ token: UUID) { guard token == requestID else { return }; requestTask = nil; streamingMessageID = nil; activity = .idle }
    private func askToChoose(_ question: String, projects: [Project], voice: Bool, id: Int?) {
        pendingID = id; pendingQuestion = question; pendingVoice = voice; candidates = projects
        let names = projects.map(\.name).joined(separator: ", ")
        let message = names.isEmpty ? "Не удалось найти подходящий проект. Уточните вопрос." : "Какой проект вы имеете в виду: \(names)? Назовите его."
        entries.append(ChatEntry(role: "assistant", text: message))
        if voice {
            // a long list is for the eyes
            let short = projects.count > 3 ? "Какой проект ты имеешь в виду? Назови его, список в окне." : message
            if speakReplies { self.voice.speak(short, voiceID: voiceID) }
        }
    }
    func choose(_ project: Project) {
        currentProject = project.id; aboutAll = false
        guard let question = pendingQuestion else { candidates = []; return }
        input = question
        send(voiceQuestion: pendingVoice, forced: .project(project.id), answering: pendingID)
    }
    private func submitVoice(_ text: String) {
        guard let question = pendingQuestion, !candidates.isEmpty else {
            input = text; send(voiceQuestion: true); return
        }
        let choices = candidates
        pendingVoice = true
        entries.append(ChatEntry(role: "user", text: text))
        let token = UUID(); requestID = token; activity = .thinking
        startCues()
        let chosenModel = modelID
        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                var result = ProjectResolver.resolve(text, projects: choices, current: nil)
                if ProjectResolver.choosesAll(text) { result = .overview }
                else if case .project = result {} else {
                    let client = LLMClient(endpoint: try LocalEndpoint(self.endpoint))
                    try await client.ensureLoaded(chosenModel)
                    result = try await client.route(question: text, projects: choices, current: nil, model: chosenModel)
                }
                try Task.checkCancellation()
                guard token == self.requestID else { return }
                self.done(token)
                if result == .overview {
                    self.currentProject = ""; self.input = question
                    self.send(voiceQuestion: true, forced: .overview, answering: self.pendingID)
                } else if case let .project(id) = result, let project = choices.first(where: { $0.id == id }) {
                    self.choose(project)
                } else {
                    self.askToChoose(question, projects: choices, voice: true, id: self.pendingID)
                }
            } catch {
                guard token == self.requestID else { return }
                self.requestTask = nil
                if error is CancellationError { self.activity = .idle } else { self.report(error) }
            }
        }
    }
    private func markStreamInterrupted() {
        if let id = streamingMessageID, let i = entries.firstIndex(where: { $0.id == id }) {
            entries[i].text += "\n\nОтвет прерван."
            entries[i].isError = true
        }
        streamingMessageID = nil
    }
    func cancel() {
        markStreamInterrupted()
        requestID = UUID(); requestTask?.cancel(); requestTask = nil; cueTask?.cancel()
        voice.cancelRecording(); voice.stopSpeaking(); requestingVoice = false; partial = ""; activity = .idle
    }
    func characterClick() {
        if voice.isRecording {
            activity = .thinking
            if thinkingSounds { voice.cue(.tone, voiceID: voiceID) }
            voice.finishRecording(); return
        }
        if requestingVoice { return }
        cancel(); requestingVoice = true
        if speakReplies { voice.prepare(voiceID: voiceID) }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.voice.start { [weak self] result in
                    guard let self else { return }
                    self.requestingVoice = false; self.partial = ""
                    switch result {
                    case let .success(text): self.submitVoice(text)
                    case let .failure(error): self.report(error)
                    }
                }
                self.requestingVoice = false; self.activity = .listening
            } catch is CancellationError { self.requestingVoice = false }
            catch { self.requestingVoice = false; self.report(error) }
        }
    }
    func validateVoiceSelection() {
        if !voice.voices.contains(where: { $0.identifier == voiceID }) && !VoiceController.qwenVoices.contains(where: { voiceID == "qwen:" + $0 }), let first = voice.voices.first { voiceID = first.identifier }
    }
    func refreshModels() {
        Task { [weak self] in
            guard let self else { return }
            do { self.loadedModels = try await LLMClient(endpoint: LocalEndpoint(self.endpoint)).loadedModels(); self.status = self.loadedModels.isEmpty ? "Нет загруженных моделей" : "LM Studio подключён" }
            catch { self.loadedModels = []; self.status = error.localizedDescription }
        }
    }
    func report(_ error: Error) {
        activity = .error; status = error.localizedDescription
        entries.append(ChatEntry(role: "assistant", text: error.localizedDescription, isError: true)); showChat?()
    }
    func speak(_ entry: ChatEntry) { voice.speak(entry.text, voiceID: voiceID, limit: entry.projectID == ProjectResolver.all ? Self.overviewSpeech : 400) }
    func clearConversation() { cancel(); entries = []; candidates = []; currentProject = ""; aboutAll = false; pendingQuestion = nil }
}
