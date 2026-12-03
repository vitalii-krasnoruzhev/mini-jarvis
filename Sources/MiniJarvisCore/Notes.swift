import Foundation

/// Client of the local Jarvis Notes service: the same core that answers in Telegram.
public struct NotesReply: Decodable, Equatable, Sendable { public let reply: String; public let kind: String; public let id: Int }
public struct NotesMessage: Decodable, Equatable, Sendable {
    public let id: Int; public let source: String; public let raw: String; public let reply: String; public let kind: String
}
public struct NotesFeed: Decodable, Sendable { public let messages: [NotesMessage]; public let sections: [String] }
public enum NotesAction: Sendable { case undo, move(String), asNote }

public final class NotesClient: Sendable {
    private let home: URL
    private let session: URLSession
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Jarvis Notes")) {
        self.home = home
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 150; config.urlCache = nil; config.httpCookieStorage = nil
        session = URLSession(configuration: config)
    }
    deinit { session.invalidateAndCancel() }
    public func send(_ text: String, id: UUID, projects: [String]) async throws -> NotesReply {
        try await call("message", ["text": text, "source": "mac", "id": id.uuidString, "projects": projects])
    }
    public func act(_ action: NotesAction, id: Int) async throws -> String {
        struct Answer: Decodable { let reply: String }
        var body: [String: Any] = ["id": id]
        switch action {
        case .undo: body["action"] = "undo"
        case .asNote: body["action"] = "note"
        case let .move(section): body["action"] = "move"; body["section"] = section
        }
        let answer: Answer = try await call("action", body)
        return answer.reply
    }
    /// The project answer given here joins the shared history (and Telegram).
    public func report(_ text: String, id: Int) async {
        struct Answer: Decodable { let reply: String }
        let _: Answer? = try? await call("answer", ["id": id, "text": text])
    }
    public func recent(after id: Int) async throws -> NotesFeed { try await call("recent?after=\(id)", nil) }

    /// Port and token come from the service's private files; the host is always this Mac.
    public func request(_ path: String, _ body: [String: Any]?) throws -> URLRequest {
        guard let token = try? String(contentsOf: home.appendingPathComponent("http_token"), encoding: .utf8) else { throw Self.offline }
        let data = try? Data(contentsOf: home.appendingPathComponent("config.json"))
        let config = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let port = config?["port"] as? Int ?? 8765
        guard (1...65_535).contains(port), let url = URL(string: "http://127.0.0.1:\(port)/\(path)") else { throw Self.offline }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization")
        if let body { request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return request
    }
    private static let offline = MiniError.message("Сервис заметок не запущен, поэтому ничего не записано. Текст остался в поле ввода.")
    private func call<T: Decodable>(_ path: String, _ body: [String: Any]?) async throws -> T {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request(path, body)) }
        catch let error as URLError where error.code == .cannotConnectToHost { throw Self.offline }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MiniError.message("Сервис заметок не принял запрос.") }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
