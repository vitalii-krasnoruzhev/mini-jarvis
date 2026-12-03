import AVFoundation
import MiniJarvisCore

/// Keeps the local Qwen voice loaded and plays its sound while it is still being generated.
@MainActor final class SpeechWorker {
    private var process: Process?
    private var input: FileHandle?
    private var token = UUID()
    private var rate = 24_000.0
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var attached = false
    private var last = 0
    private var active: [Int: Job] = [:]
    private var unplayed: [(number: Int, id: Int, buffer: AVAudioPCMBuffer)] = []
    private var counter = 0
    private var epoch = 0  // sound scheduled before a device change must not count as played
    private var rebuild: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    init() {
        // Headphones connected, removed or switched between call and music mode: macOS stops the engine.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deviceChanged() }
        }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    private struct Job { var waiting = 0; var ended = false; var started = false; let onStart: () -> Void; let onEnd: (Error?) -> Void }
    private static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Mini Jarvis")

    func warmUp() { if process?.isRunning != true { try? launch() } }
    func say(_ text: String, voice: String, onStart: @escaping () -> Void, onEnd: @escaping (Error?) -> Void) {
        do {
            if process?.isRunning != true { try launch() }
            last += 1
            let id = last
            let line = try JSONSerialization.data(withJSONObject: ["id": id, "text": String(text.prefix(4_000)), "voice": voice]) + Data([10])
            active[id] = Job(onStart: onStart, onEnd: onEnd)
            try input?.write(contentsOf: line)
            Task { [weak self] in  // a silent process must not leave the character thinking for ever
                try? await Task.sleep(for: .seconds(45))
                if let self, let job = self.active[id], !job.started { self.fail() }
            }
        } catch { shutDown(); onEnd(Self.failure) }
    }
    func cancel() {
        active = [:]; silence()
        if process?.isRunning == true { try? input?.write(contentsOf: Data("{\"cancel\": true}\n".utf8)) }
    }
    private static let failure = MiniError.message("Не удалось создать речь Qwen. Проверьте локальную модель.")
    private func launch() throws {
        shutDown()
        guard let script = Bundle.main.url(forResource: "qwen_speech", withExtension: "py") else { throw Self.failure }
        let task = Process(), stdin = Pipe(), stdout = Pipe(), mine = UUID()
        token = mine
        task.executableURL = Self.root.appendingPathComponent("qwen-tts-venv/bin/python")
        task.arguments = [script.path]
        task.standardInput = stdin; task.standardOutput = stdout; task.standardError = FileHandle.nullDevice
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let reader = FrameReader()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            let frames = data.isEmpty ? nil : reader.add(data)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.token == mine else { return }
                if let frames { frames.forEach(self.handle) } else { self.fail() }
            } }
        }
        try task.run()
        process = task; input = stdin.fileHandleForWriting
    }
    private func handle(_ frame: SpeechFrame) {
        switch frame {
        case let .ready(value): rate = Double(value)
        case let .sound(id, data): play(id, data)
        case let .end(id): active[id]?.ended = true; finishIfDone(id)
        case let .failed(id): if let job = active.removeValue(forKey: id) { job.onEnd(Self.failure) }
        }
    }
    private func play(_ id: Int, _ data: Data) {
        guard active[id] != nil, !data.isEmpty else { return }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(data.count / 4)), let channel = buffer.floatChannelData?[0] else { return fail() }
        buffer.frameLength = buffer.frameCapacity
        data.withUnsafeBytes { _ = memcpy(channel, $0.baseAddress!, data.count) }
        active[id]?.waiting += 1
        counter += 1
        unplayed.append((counter, id, buffer))
        if rebuild == nil {  // otherwise it is scheduled when the device is ready again
            do { try startEngine(format) } catch { return fail() }
            schedule(counter, id, buffer)
            if !player.isPlaying { player.play() }
        }
        if active[id]?.started == false { active[id]?.started = true; active[id]?.onStart() }
    }
    private func startEngine(_ format: AVAudioFormat) throws {
        quiet?.cancel()
        if !attached { engine.attach(player); attached = true; engine.connect(player, to: engine.mainMixerNode, format: format) }
        if !engine.isRunning { try engine.start() }
    }
    private func schedule(_ number: Int, _ id: Int, _ buffer: AVAudioPCMBuffer) {
        let mine = epoch
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.epoch == mine, self.unplayed.contains(where: { $0.number == number }) else { return }
                self.unplayed.removeAll { $0.number == number }
                self.active[id]?.waiting -= 1; self.finishIfDone(id)
            } }
        }
    }
    private func deviceChanged() {
        guard attached else { return }
        epoch += 1; player.stop()
        guard !unplayed.isEmpty else { return }
        rebuild?.cancel()
        rebuild = Task { [weak self] in  // the change comes in several steps; continue after the last one
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.rebuild = nil
            guard let format = self.unplayed.first?.buffer.format else { return }
            do {
                self.engine.connect(self.player, to: self.engine.mainMixerNode, format: format)
                try self.startEngine(format)
            } catch { return self.fail() }
            self.unplayed.forEach { self.schedule($0.number, $0.id, $0.buffer) }
            self.player.play()
        }
    }
    private func silence() {
        epoch += 1; unplayed = []; rebuild?.cancel(); rebuild = nil
        if attached { player.stop() }
        rest()
    }
    /// The sound device is released a little later, so a word and the reply after it are not cut apart.
    private func rest() {
        quiet?.cancel()
        quiet = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.attached, self.unplayed.isEmpty else { return }
            self.player.stop(); self.engine.stop()
        }
    }
    private func finishIfDone(_ id: Int) {
        guard let job = active[id], job.ended, job.waiting <= 0 else { return }
        active[id] = nil; job.onEnd(nil)
        if active.isEmpty { rest() }
    }
    /// The process also leaves by itself after ten idle minutes; that is not an error.
    private func fail() {
        let jobs = active; active = [:]
        shutDown()
        jobs.values.forEach { $0.onEnd(Self.failure) }
    }
    func shutDown() {
        token = UUID()
        try? input?.close(); input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        silence()
    }
}
private final class FrameReader: @unchecked Sendable {  // used only by one file handle, one call at a time
    private var frames = SpeechFrames()
    func add(_ data: Data) -> [SpeechFrame]? { try? frames.add(data) }
}
