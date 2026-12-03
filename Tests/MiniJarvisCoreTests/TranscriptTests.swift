import Foundation
import MiniJarvisCore

struct TranscriptTests {
    private func heard(_ parts: [(String, Double, Double, Bool)]) -> String {
        var transcript = Transcript()
        for part in parts { transcript.add(part.0, start: part.1, end: part.2, closes: part.3) }
        return transcript.text
    }
    func pausesLoseNothing() throws {
        // the recogniser marks the end of a piece
        try expect(heard([("Запиши", 0, 0, false), ("Запиши купить", 0, 0, true), ("Бата", 0, 0, false), ("Батарейки", 0, 0, true)]) == "Запиши купить Батарейки")
        // it only restarts the clock or the text
        try expect(heard([("Привет", 0.2, 0.7, false), ("Как", 2.4, 2.6, false), ("Как дела", 2.4, 3.0, false)]) == "Привет Как дела")
        try expect(heard([("Запиши купить", 0, 0, false), ("Батарейки", 0, 0, false)]) == "Запиши купить Батарейки")
        // the same word may be said twice on purpose
        try expect(heard([("Купить молоко", 0.2, 1, true), ("Купить хлеб", 3, 4, true)]) == "Купить молоко Купить хлеб")
        // an empty final result keeps the words, a full one replaces the pieces
        try expect(heard([("Привет", 0, 0, true), ("Как дела", 0, 0, true), ("", 0, 0, true)]) == "Привет Как дела")
        try expect(heard([("Привет", 0, 0, true), ("Как дела", 0, 0, true), ("Привет, как дела?", 0, 0, true)]) == "Привет, как дела?")
    }
    func correctionsAreNotDoubled() throws {
        try expect(heard([("За", 0, 0, false), ("Запиши", 0, 0, false), ("Запиши, купить батарейки", 0, 0, true)]) == "Запиши, купить батарейки")
        try expect(heard([("При вет как", 0.1, 0.9, false), ("Привет как", 0.1, 1.1, false), ("Привет, как дела", 0.1, 1.4, true)]) == "Привет, как дела")
        try expect(heard([("Верни", 0, 0, true), ("Верни", 0, 0, true)]) == "Верни")
    }
    func referencesAreNotReadAloud() throws {
        try expect(spoken("Сегодня записано: купить батарейки [1].\n\nИсточники:\n[1] Дела / Батарейки") == "Сегодня записано: купить батарейки.")
        let long = spoken(String(repeating: "Одна строка списка\n", count: 40))
        try expect(long.count <= 420 && long.hasSuffix("списка\nОстальное в окне."))
        try expect(spoken(String(repeating: "а", count: 900)).count < 450 && spoken(String(repeating: "а", count: 450)).count == 450)
        try expect(spoken("Есть **две** [1][2]:\n• хлеб [1, 2]\n• [важно] -5") == "Есть две:\nхлеб\n[важно] -5")
    }
    func speechArrivesInAnyPieces() throws {
        let sound = Data([10, 123, 10, 0, 1, 2, 3, 10])  // sound may contain line ends
        let stream = Data("{\"ready\": 24000}\n{\"id\": 1, \"bytes\": 8}\n".utf8) + sound + Data("{\"id\": 1, \"end\": true}\n{\"id\": 2, \"error\": \"x\"}\n".utf8)
        for size in 1...stream.count {
            var parser = SpeechFrames(); var frames: [SpeechFrame] = []
            for start in stride(from: 0, to: stream.count, by: size) { frames += try parser.add(Data(stream[start..<min(start + size, stream.count)])) }
            try expect(frames == [.ready(24_000), .sound(1, sound), .end(1), .failed(2)])
        }
        for bad in ["nonsense\n", "[]\n", "{\"id\": 1, \"bytes\": 3}\n", "{\"id\": 1, \"bytes\": -4}\n", "{\"id\": 1, \"bytes\": 900000000}\n"] {
            var parser = SpeechFrames()
            try expectThrows { try parser.add(Data(bad.utf8)) }
        }
    }
    func waitingIsNeverSilent() throws {
        for turn in 0..<4 {
            var plan = ThinkingPlan(turn: turn); var cues: [Int] = []; var words: [Int] = []
            for second in 0..<120 {
                guard let cue = plan.cue(second: second) else { continue }
                cues.append(second)
                if case .words = cue { words.append(second) }
            }
            try expect(cues.first == 0 && zip(cues, cues.dropFirst()).allSatisfy { $1 - $0 <= 3 })
            try expect(words.first == 2 && words[1] == 9 && zip(words, words.dropFirst()).allSatisfy { $1 - $0 >= 7 })
        }
        var fast = ThinkingPlan(turn: 0)
        try expect(fast.cue(second: 0) == .tone)  // a quick answer gets only the sound
    }
}
