import Foundation
import MiniJarvisCore

struct BoundaryTests {
    func jarvisAmbiguityAndExplicitProjectOverrideContext() throws {
        let projects = [Project(name: "jarvis", directory: "jarvis", documents: []), Project(name: "vibe coding helper", directory: "utility/helper", documents: [], purpose: "Jarvis developer"), Project(name: "job-agent", directory: "job", documents: [])]
        try expect(ProjectResolver.resolve("Что сейчас с Джарвисом?", projects: projects, current: nil) == .clarify(["jarvis", "utility/helper"]))
        try expect(ProjectResolver.resolve("Какие следующие задачи?", projects: projects, current: "utility/helper") == .project("utility/helper"))
        try expect(ProjectResolver.resolve("Расскажи подробнее про первый пункт", projects: projects, current: "utility/helper") == .project("utility/helper"))
        try expect(ProjectResolver.resolve("Что с job-agent?", projects: projects, current: "utility/helper") == .project("job"))
        try expect(ProjectResolver.resolve("Какие у меня вообще есть проекты?", projects: projects, current: nil) == .list)
        try expect(ProjectResolver.resolve("А как с поиском вакансий?", projects: projects, current: "utility/helper") == .semantic)
        try expect(ProjectResolver.resolve("Что сейчас с финансами?", projects: projects, current: "utility/helper") == .semantic)
        try expect(ProjectResolver.resolve("Какие задачи у другого проекта?", projects: projects, current: "utility/helper") == .semantic)
    }
    func readOnlyContextExcludesUnrequestedAndRejectsEscapes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = root.appendingPathComponent("a/PROJECT_STATE.md")
        try "Current state".write(to: state, atomically: true, encoding: .utf8)
        try "Next task".write(to: root.appendingPathComponent("a/NEXT_STEPS.md"), atomically: true, encoding: .utf8)
        let text = "Root: `\(root.path)`\n| a | [a](<a>) | [s](<a/PROJECT_STATE.md>), [n](<a/NEXT_STEPS.md>) | test |"
        let index = try ProjectIndex(markdown: text)
        let reader = ProjectReader(indexURL: root.appendingPathComponent("PROJECTS_INDEX.md"))
        let context = try reader.context(project: index.projects[0], index: index, question: "Текущий статус")
        try expect(context.sources.count == 1)
        try expect(context.sources.first?.text == "Current state")
        try expect(try String(contentsOf: state, encoding: .utf8) == "Current state")
        try expectThrows { try reader.allowedURL(document: "../secret.md", project: index.projects[0], root: root) }
        try "outside".write(to: root.appendingPathComponent("outside.md"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: state)
        try FileManager.default.createSymbolicLink(at: state, withDestinationURL: root.appendingPathComponent("outside.md"))
        try expectThrows { try reader.context(project: index.projects[0], index: index, question: "Статус") }
    }
    func newestDatedLogWinsAndContextIsBounded() throws {
        let log = "# History\n## 2026-01-01\nOLD\n## 2026-10-29\nNEW\n## 2026-06-01\nMIDDLE"
        let result = ProjectReader.recentSections(log)
        try expect(result.hasPrefix("## 2026-10-29"))
        try expect(!result.contains("OLD"))
    }
    func rejectsRemoteEndpointAndCredentials() throws {
        try expectThrows { try LocalEndpoint("https://example.com") }
        try expectThrows { try LocalEndpoint("http://127.0.0.1.evil.com:1234") }
        try expectThrows { try LocalEndpoint("http://name:secret@localhost:1234") }
        try expect(try LocalEndpoint("http://127.0.0.1:1234/v1").base.absoluteString == "http://127.0.0.1:1234")
    }
    func streamExposesContentButNeverReasoningAndReportsTruncation() throws {
        var parser = CompletionStream()
        try expect(try parser.consume(#"data: {"choices":[{"delta":{"reasoning_content":"secret"}}]}"#) == nil)
        try expect(try parser.consume(#"data: {"choices":[{"delta":{"content":"Привет"}}]}"#) == .text("Привет"))
        try expect(try parser.consume(#"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#) == .finished(truncated: true))
        try expect(try parser.consume("data: [DONE]") == .done)
        try expectThrows { try parser.consume(#"data: {"error":{"message":"server issue"}}"#) }
    }
    func routingCannotInventProjectOrFile() throws {
        let projects = [Project(name: "a", directory: "a", documents: [])]
        try expect(try LLMClient.parseRoute(#"{"project":"a"}"#, projects: projects) == .project("a"))
        try expect(try LLMClient.parseRoute(#"{"project":"/etc/passwd"}"#, projects: projects) == .semantic)
        try expect(try LLMClient.parseRoute(#"{"project":null}"#, projects: projects) == .semantic)
        let choices = [Project(name: "vibe coding helper", directory: "utility/helper", documents: [])]
        try expect(try LLMClient.parseRoute(#"{"project":"utility/helper"}"#, projects: choices) == .project("utility/helper"))
        try expect(try LLMClient.parseRoute(#"{"project":"a"}"#, projects: choices) == .semantic)
    }
}
