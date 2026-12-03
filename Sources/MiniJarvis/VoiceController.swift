import AppKit
import AVFoundation
import Speech
import MiniJarvisCore

@MainActor final class VoiceController: NSObject, AVSpeechSynthesizerDelegate {
    private let microphone = Microphone()
    private var capturing = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var transcript = Transcript()
    private var heard = false
    private var finalRecognized = false
    private var currentUtterance: AVSpeechUtterance?
    private var generation = UUID()
    private var timeout: Task<Void, Never>?
    private var finalTimeout: Task<Void, Never>?
    private var completion: ((Result<String, Error>) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    static let qwenVoices = ["Aiden", "Dylan", "Eric", "Ono_anna", "Ryan", "Serena", "Sohee", "Uncle_fu", "Vivian"]
    private let qwen = SpeechWorker()
    private var speechToken = UUID()
    private var cueToken = UUID()
    private var cueSpeaking = false
    private var replyWaiting = false
    private var cueUtterance: AVSpeechUtterance?
    private let tone: AVAudioPlayer? = {
        let player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: "/System/Library/Sounds/Pop.aiff"))
        player?.volume = 0.35; player?.prepareToPlay()
        return player
    }()
    var onSpeaking: ((Bool) -> Void)?
    var onPreparingSpeech: (() -> Void)?
    var onSpeechError: ((Error) -> Void)?
    var onPartial: ((String) -> Void)?
    var isRecording: Bool { capturing }
    var preferMacMicrophone = true
    var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ru") }.sorted { a, b in
            let ar = a.language.hasPrefix("ru"), br = b.language.hasPrefix("ru")
            if ar != br { return ar }
            if a.language != b.language { return a.language < b.language }
            if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return a.identifier < b.identifier
        }
    }
    override init() { super.init(); synthesizer.delegate = self }

    func start(completion: @escaping (Result<String, Error>) -> Void) async throws {
        cancelRecording(); stopSpeaking()
        let token = generation
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard token == generation else { throw CancellationError() }
        guard speechStatus == .authorized else { throw MiniError.message("Разрешите распознавание речи в Настройках системы → Конфиденциальность и безопасность → Распознавание речи. Текстовый чат доступен.") }
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        guard token == generation else { throw CancellationError() }
        guard allowed else { throw MiniError.message("Разрешите микрофон в Настройках системы → Конфиденциальность и безопасность → Микрофон. Текстовый чат доступен.") }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ru-RU")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw MiniError.message("Локальное распознавание русского сейчас недоступно. Используйте текстовый чат; аудио в облако не отправляется.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = true
        self.request = request; self.completion = completion; transcript = Transcript(); finalRecognized = false; heard = false
        guard let device = Microphone.choose(preferMac: preferMacMicrophone) else { cancelRecording(); throw MiniError.message("Нет доступного микрофона.") }
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, token == self.generation else { return }
                if let result {
                    let words = result.bestTranscription.segments
                    self.transcript.add(result.bestTranscription.formattedString, start: words.first?.timestamp ?? 0,
                                        end: words.last.map { $0.timestamp + $0.duration } ?? 0,
                                        closes: result.speechRecognitionMetadata != nil)
                    self.onPartial?(self.transcript.text)
                    if result.isFinal {
                        self.finalRecognized = true
                        if !self.capturing { self.complete(token: token, error: nil) }
                    }
                }
                if let error, token == self.generation {
                    if self.capturing, self.transcript.text.isEmpty {
                        let callback = self.completion
                        self.cancelRecording()
                        callback?(.failure(MiniError.message("Речь не распознана. Микрофон выключен. Нажмите ещё раз или используйте текстовый чат.")))
                    } else { self.complete(token: token, error: error) }
                }
            }
        }
        do {
            try microphone.start(device, request: request) { [weak self] in
                Task { @MainActor [weak self] in if let self, token == self.generation { self.heard = true } }
            }
            capturing = true
        } catch { cancelRecording(); throw MiniError.message("Не удалось запустить микрофон: \(error.localizedDescription)") }
        // A microphone, Bluetooth above all, may need a moment; show "listening" only when sound really arrives.
        for _ in 0..<60 where !heard && token == generation && capturing { try? await Task.sleep(for: .milliseconds(50)) }
        // A second click during the wait already ended the recording and will deliver its own result.
        guard token == generation, capturing else { throw CancellationError() }
        guard heard else { cancelRecording(); throw MiniError.message("Микрофон не передаёт звук. Попробуйте ещё раз или используйте текстовый чат.") }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.finishRecording()
        }
    }
    func finishRecording() {
        guard request != nil else { return }
        stopCapture(); timeout?.cancel()
        let token = generation
        if finalRecognized { complete(token: token, error: nil); return }
        finalTimeout?.cancel()
        finalTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.complete(token: token, error: nil)
        }
    }
    private func stopCapture() {
        if capturing { capturing = false; microphone.stop() }
    }
    private func complete(token: UUID, error: Error?) {
        guard token == generation else { return }
        let text = transcript.text
        let callback = completion
        cancelRecording()
        if !text.isEmpty { callback?(.success(text)) }
        else { callback?(.failure(MiniError.message("Речь не распознана. Микрофон выключен. Нажмите персонажа и попробуйте ещё раз."))) }
    }
    func cancelRecording() {
        generation = UUID(); timeout?.cancel(); finalTimeout?.cancel()
        timeout = nil; finalTimeout = nil
        stopCapture(); recognition?.cancel()
        request = nil; recognition = nil; completion = nil; transcript = Transcript(); finalRecognized = false
    }
    /// A reply waits for a thinking word that is being said; anything else is interrupted.
    func speak(_ text: String, voiceID: String, limit: Int = 400) {
        if cueSpeaking { tone?.stop() } else { stopSpeaking() }
        let text = spoken(text, limit: limit), token = UUID()
        speechToken = token; replyWaiting = true
        if voiceID.hasPrefix("qwen:") {
            let speaker = String(voiceID.dropFirst(5))
            guard Self.qwenVoices.contains(speaker) else { onSpeechError?(MiniError.message("Голос Qwen недоступен.")); return }
            onPreparingSpeech?()
            qwen.say(text, voice: speaker, onStart: { [weak self] in
                guard let self, self.speechToken == token else { return }
                self.replyWaiting = false; self.onSpeaking?(true)
            }, onEnd: { [weak self] error in
                guard let self, self.speechToken == token else { return }
                self.replyWaiting = false
                if let error { self.onSpeechError?(error) } else { self.onSpeaking?(false) }
            })
            return
        }
        let utterance = Self.utterance(text, voiceID: voiceID)
        currentUtterance = utterance
        synthesizer.speak(utterance)
    }
    private static func utterance(_ text: String, voiceID: String) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: String(text.prefix(4_000)))
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceID) ?? AVSpeechSynthesisVoice(language: "ru-RU")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        return utterance
    }
    /// Loads the voice while the person is still speaking.
    func prepare(voiceID: String) { if voiceID.hasPrefix("qwen:") { qwen.warmUp() } }
    func cue(_ cue: ThinkingCue, voiceID: String) {
        guard !cueSpeaking else { return }
        guard case let .words(text) = cue, !replyWaiting else { tone?.stop(); tone?.currentTime = 0; tone?.play(); return }
        if voiceID.hasPrefix("qwen:") {
            cueSpeaking = true
            let token = cueToken
            qwen.say(text, voice: String(voiceID.dropFirst(5)), onStart: {}, onEnd: { [weak self] _ in
                guard let self, self.cueToken == token else { return }
                self.cueSpeaking = false
            })
        } else {
            let utterance = Self.utterance(text, voiceID: voiceID)
            cueUtterance = utterance; cueSpeaking = true
            synthesizer.speak(utterance)
        }
    }
    func stopSpeaking() {
        speechToken = UUID(); cueToken = UUID(); cueSpeaking = false; cueUtterance = nil; replyWaiting = false
        tone?.stop(); qwen.cancel()
        currentUtterance = nil; synthesizer.stopSpeaking(at: .immediate); onSpeaking?(false)
    }
    func shutDown() { stopSpeaking(); qwen.shutDown() }
    private func cueEnded(_ utterance: AVSpeechUtterance) {
        if cueUtterance === utterance { cueUtterance = nil; cueSpeaking = false }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in guard let self, self.currentUtterance === utterance else { return }; self.onSpeaking?(true) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.cueEnded(utterance); guard let self, self.currentUtterance === utterance else { return }; self.currentUtterance = nil; self.onSpeaking?(false) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.cueEnded(utterance); guard let self, self.currentUtterance === utterance else { return }; self.currentUtterance = nil; self.onSpeaking?(false) }
    }
}
