import Foundation
import MiniJarvisCore

struct NotesTests {
    func requestsGoOnlyToThisMacWithThePrivateToken() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let client = NotesClient(home: home)
        try expectThrows { try client.request("message", nil) }
        try "secret\n".write(to: home.appendingPathComponent("http_token"), atomically: true, encoding: .utf8)
        let request = try client.request("message", ["text": "мысль"])
        try expect(request.url?.absoluteString == "http://127.0.0.1:8765/message" && request.httpMethod == "POST")
        try expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        try "{\"port\": 8799}".write(to: home.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try expect(try client.request("recent?after=1", nil).url?.port == 8799)
        try "{\"port\": 99999999}".write(to: home.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try expectThrows { try client.request("message", nil) }
    }
    /// Against a running service with disposable data: --notes HOME
    static func live(home: String) async throws {
        let real = URL.applicationSupportDirectory.appendingPathComponent("Jarvis Notes").resolvingSymlinksInPath().path
        guard URL(fileURLWithPath: home).resolvingSymlinksInPath().path != real else {
            throw CheckFailure(description: "refused: this is the owner's real notes folder")
        }
        let client = NotesClient(home: URL(fileURLWithPath: home)); let id = UUID()
        let note = try await client.send("запиши купить струны", id: id, projects: ["job-agent"])
        try expect(note.kind == "note" && note.reply.contains("Дела"))
        let again = try await client.send("запиши купить струны", id: id, projects: ["job-agent"])
        try expect(again == note)
        let project = try await client.send("что сейчас с job-agent", id: UUID(), projects: ["job-agent"])
        try expect(project.kind == "project")
        let question = try await client.send("что я записывал про струны", id: UUID(), projects: ["job-agent"])
        try expect(question.kind == "question" && question.reply.contains("струны"))
        let moved = try await client.act(.move("Личное"), id: note.id)
        try expect(moved.contains("Личное"))
        let undone = try await client.act(.undo, id: note.id)
        try expect(undone.contains("Корзину"))
        do { _ = try await client.act(.move("../x"), id: note.id); throw CheckFailure(description: "bad section accepted") }
        catch is CheckFailure { throw CheckFailure(description: "bad section accepted") } catch {}
        let feed = try await client.recent(after: 0)
        try expect(feed.messages.first?.raw == "запиши купить струны" && feed.sections.contains("Идеи"))
    }
}
