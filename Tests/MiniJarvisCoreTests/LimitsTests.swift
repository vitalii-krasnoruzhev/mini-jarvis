import Foundation
import MiniJarvisCore

struct LimitsTests {
    func wrongRootAndTraversalAreRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let indexURL = root.appendingPathComponent("PROJECTS_INDEX.md")
        try "Root: `/`\n| a | [a](<a>) | No known state files | Unknown |".write(to: indexURL, atomically: true, encoding: .utf8)
        try expectThrows { try ProjectReader(indexURL: indexURL).loadIndex() }
        try expectThrows { try ProjectIndex(markdown: "Root: `/tmp`\n| bad | [b](<../secret>) | None | Unknown |") }
        try expectThrows { try ProjectIndex(markdown: "Root: `/tmp`\n| bad | [b](<a>) | [s](<b/README.md>) | Unknown |") }
    }
    func largeDocumentsAreBoundedAndMissingFilesStayUnknown() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["PROJECT_STATE.md", "NEXT_STEPS.md"] {
            try String(repeating: "Б", count: 200_000).write(to: root.appendingPathComponent("a/" + name), atomically: true, encoding: .utf8)
        }
        let project = Project(name: "a", directory: "a", documents: ["PROJECT_STATE.md", "NEXT_STEPS.md"])
        let index = try ProjectIndex(markdown: "Root: `\(root.path)`\n| a | [a](<a>) | [s](<a/PROJECT_STATE.md>), [n](<a/NEXT_STEPS.md>) |  |")
        let reader = ProjectReader(indexURL: root.appendingPathComponent("PROJECTS_INDEX.md"))
        let result = try reader.context(project: project, index: index, question: "Следующие задачи?")
        try expect(result.sources.count == 2)
        try expect(result.sources.reduce(0) { $0 + $1.text.count } <= 24_000)
        try expect(result.sources.allSatisfy(\.truncated))
        for name in project.documents { try FileManager.default.removeItem(at: root.appendingPathComponent("a/" + name)) }
        let missing = try reader.context(project: project, index: index, question: "Статус")
        try expect(missing.sources.isEmpty && !missing.warnings.isEmpty)
    }
    func invalidStreamingDataFailsInsteadOfInventingAnswer() throws {
        var parser = CompletionStream()
        try expectThrows { try parser.consume("data: {broken") }
        try expect(try parser.consume(": heartbeat") == nil)
    }
}
