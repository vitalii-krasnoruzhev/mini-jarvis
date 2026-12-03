import Foundation

public enum SpeechFrame: Equatable, Sendable { case ready(Int), sound(Int, Data), end(Int), failed(Int) }

/// Reads the stream of the local speech process: JSON lines, some followed by raw sound.
public struct SpeechFrames {
    private var buffer = Data()
    public init() {}
    public mutating func add(_ data: Data) throws -> [SpeechFrame] {
        buffer.append(data)
        var frames: [SpeechFrame] = []
        while let line = buffer.firstIndex(of: 10) {
            guard let header = try JSONSerialization.jsonObject(with: buffer[buffer.startIndex..<line]) as? [String: Any] else { throw Self.broken }
            let body = line + 1
            if let rate = header["ready"] as? Int { frames.append(.ready(rate)); buffer = Data(buffer[body...]); continue }
            guard let id = header["id"] as? Int else { throw Self.broken }
            if let count = header["bytes"] as? Int {
                guard count >= 0, count % 4 == 0, count <= 4_000_000 else { throw Self.broken }
                guard buffer.endIndex - body >= count else { break }
                frames.append(.sound(id, Data(buffer[body..<(body + count)])))
                buffer = Data(buffer[(body + count)...])
            } else {
                frames.append(header["end"] != nil ? .end(id) : .failed(id))
                buffer = Data(buffer[body...])
            }
        }
        guard buffer.count <= 8_000_000 else { throw Self.broken }
        return frames
    }
    private static let broken = MiniError.message("Неверные данные голоса.")
}

/// What Mini Jarvis does while the person waits: a sound at once, a word soon, then quiet signs of life.
public enum ThinkingCue: Equatable { case tone, words(String) }
public struct ThinkingPlan {
    private static let early = ["Секунду.", "Так, сейчас посмотрю.", "Хм, дай подумать."]
    private static let late = ["Ещё думаю.", "Почти готово.", "Всё ещё думаю, подожди немного."]
    private let turn: Int
    private var early = false, late = 0
    public init(turn: Int) { self.turn = turn }
    /// `second` counts whole seconds of waiting.
    public mutating func cue(second: Int) -> ThinkingCue? {
        if second >= 2, !early { early = true; return .words(Self.early[turn % Self.early.count]) }
        if second >= 9 + late * 12 { late += 1; return .words(Self.late[min(late - 1, 1) + (late > 2 ? 1 : 0)]) }
        return second % 3 == 0 ? .tone : nil
    }
}
