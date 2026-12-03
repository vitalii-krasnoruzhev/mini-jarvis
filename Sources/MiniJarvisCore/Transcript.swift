import Foundation

/// Joins dictation that the recogniser delivers in pieces: after a pause it starts its text again from nothing.
public struct Transcript {
    private var done: [String] = []
    private var current = ""
    private var end = 0.0
    private var closed = false
    public init() {}
    public var text: String { (done + [current]).filter { !$0.isEmpty }.joined(separator: " ") }

    /// `start` and `end` are the times of the first and last word, `closes` marks the last result of a piece.
    public mutating func add(_ new: String, start: Double, end newEnd: Double, closes: Bool) {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { closed = closed || closes; return }
        let whole = Self.letters(text), fresh = Self.letters(new)
        if !done.isEmpty, Self.sameBeginning(whole, fresh), fresh.count * 10 >= whole.count * 7 {
            done = []  // the final result repeats everything that was said
        } else if startsAgain(new, fresh, start) {
            done.append(current)
        }
        current = new; end = newEnd; closed = closes
    }
    private func startsAgain(_ new: String, _ fresh: String, _ start: Double) -> Bool {
        guard !current.isEmpty else { return false }
        if start > 0, end > 0, start >= end { return true }
        let old = Self.letters(current)
        if Self.sameBeginning(old, fresh) { return false }  // a longer or corrected version of the same piece
        return closed || (current.split(separator: " ").count > new.split(separator: " ").count && !old.contains(fresh))
    }
    private static func letters(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private static func sameBeginning(_ a: String, _ b: String) -> Bool { a.prefix(3) == b.prefix(3) }
}

/// What is read aloud: without the list of sources, reference numbers and bullets, which are only for the eyes.
public func spoken(_ text: String, limit: Int = 400) -> String {
    let clean = text.components(separatedBy: "\n\nИсточники:")[0]
        .replacingOccurrences(of: #"\s*\[\d{1,2}(\s*,\s*\d{1,2})*\]"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)^\s*[•*-]\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "**", with: "")
    guard clean.count > limit + limit / 8 else { return clean }
    let head = clean.prefix(limit)
    let cut = head.lastIndex(where: { ".!?\n".contains($0) }).map { head[...$0] } ?? head.lastIndex(of: " ").map { head[..<$0] } ?? head
    return cut.trimmingCharacters(in: .whitespacesAndNewlines) + "\nОстальное в окне."
}
