import Foundation
import MiniJarvisCore

struct ProjectsTests {
    let markdown = """
    # Projects index
    Root: `/tmp/Code's`
    | Project | Directory | Existing state / plans / history | Purpose |
    | --- | --- | --- | --- |
    | vibe coding helper | [utility´s/vibe coding helper](<utility´s/vibe coding helper>) | [PROJECT_STATE.md](<utility´s/vibe coding helper/PROJECT_STATE.md>), [NEXT_STEPS.md](<utility´s/vibe coding helper/NEXT_STEPS.md>) | Jarvis development |
    | note's | [Practice/note's](<Practice/note's>) | No known state files | Unknown |
    """
    func parsesExistingIndexWithUnicodeAndAbsentDocuments() throws {
        let index = try ProjectIndex(markdown: markdown)
        try expect(index.root.path == "/tmp/Code's")
        try expect(index.projects.count == 2)
        try expect(index.projects.first?.documents == ["PROJECT_STATE.md", "NEXT_STEPS.md"])
        try expect(index.projects.last?.directory == "Practice/note's")
        try expect(index.projects.last?.documents == [])
    }
    func rejectsMalformedIndexRatherThanInventingRoot() throws {
        try expectThrows { try ProjectIndex(markdown: "# empty") }
    }
    func tellsNamesFromOverview() throws {
        let projects = [Project(name: "mini-jarvis", directory: "mini-jarvis", documents: []),
                        Project(name: "jarvis-project-board", directory: "Jarvis Test Projects/jarvis-project-board", documents: []),
                        Project(name: "job-agent", directory: "job-agent", documents: [])]
        func resolve(_ text: String, _ current: String? = nil) -> ProjectResolution { ProjectResolver.resolve(text, projects: projects, current: current) }
        for text in ["какие у меня есть проекты", "Какие проекты?", "список проектов", "назови все мои проекты", "А какие ещё проекты есть?"] { try expect(resolve(text) == .list) }
        for text in ["как у меня там по проектам", "сделай обзор по всем проектам", "что с моими проектами", "выдели только большие проекты и скажи коротко для чего они нужны",
                     "какие проекты сейчас активные", "какие проекты связаны с Джарвисом", "за какой из проектов взяться"] { try expect(resolve(text) == .overview) }
        try expect(resolve("что с доской проектов") == .semantic)
        try expect(resolve("как дела в job-agent и других проектах") == .project("job-agent"))
        try expect(resolve("что дальше", ProjectResolver.all) == .overview)
        try expect(resolve("расскажи подробнее про второй пункт", ProjectResolver.all) == .overview)
        try expect(resolve("что дальше", "job-agent") == .project("job-agent"))
        for text in ["по всем", "про все", "обо всех сразу"] { try expect(ProjectResolver.choosesAll(text)) }
        for text in ["автокодинг", "заметки", "все равно какой, но пусть будет фриланс"] { try expect(!ProjectResolver.choosesAll(text)) }
        try expect(LLMClient.parseRoute(#"{"project":"*"}"#, projects: projects) == .overview)
        try expect(LLMClient.parseRoute(#"{"project":"../secret"}"#, projects: projects) == .semantic)
    }
    func overviewIsBoundedAndOrdered() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var rows = ""
        func add(_ name: String, _ folder: String, _ text: String?, age: Double) throws {
            let directory = folder + name
            try FileManager.default.createDirectory(at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
            rows += "| \(name) | [\(directory)](<\(directory)>) | " + (text == nil ? "No known state files" : "[PROJECT_STATE.md](<\(directory)/PROJECT_STATE.md>)") + " | Unknown |\n"
            guard let text else { return }
            let file = root.appendingPathComponent(directory + "/PROJECT_STATE.md")
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age * 86_400)], ofItemAtPath: file.path)
        }
        try add("old", "", "old state", age: 230)
        try add("test", "Jarvis Test Projects/", "test state", age: 0)
        try add("new", "", "new state " + String(repeating: "ё", count: 50_000), age: 0)
        try add("empty", "", nil, age: 0)
        try add("cold", "", "# State\n## FROZEN by the user\nx", age: 1)
        try add("thawed", "", "# State\n## Working again\n## Next\nbuy strings\n## FROZEN earlier\nx", age: 1)
        for i in 0..<25 { try add("big\(i)", "Practice/", String(repeating: "я", count: 5_000), age: 100) }
        let outside = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".md")
        try "SECRET".write(to: outside, atomically: true, encoding: .utf8); defer { try? FileManager.default.removeItem(at: outside) }
        try add("escape", "", "x", age: 0)
        let link = root.appendingPathComponent("escape/PROJECT_STATE.md")
        try FileManager.default.removeItem(at: link); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let indexURL = root.appendingPathComponent("PROJECTS_INDEX.md")
        try ("Root: `" + root.path + "`\n" + rows).write(to: indexURL, atomically: true, encoding: .utf8)
        let reader = ProjectReader(indexURL: indexURL)
        let text = reader.overview(index: try reader.loadIndex()).prompt
        try expect(text.count <= 24_000)
        try expect(!text.contains("SECRET"))
        guard let new = text.range(of: "Проект «new»"), let old = text.range(of: "Проект «old»"), let test = text.range(of: "Проект «test»") else { throw CheckFailure(description: "project missing") }
        try expect(new.lowerBound < old.lowerBound && old.lowerBound < test.lowerBound)
        try expect(text[old.lowerBound...].prefix(120).contains("около 7 мес"))
        try expect(text[test.lowerBound...].prefix(80).contains("учебный"))
        let cold = text[text.range(of: "Проект «cold»")!.lowerBound...].prefix(160), thawed = text[text.range(of: "Проект «thawed»")!.lowerBound...].prefix(160)
        try expect(cold.contains("ЗАМОРОЖЕН") && !thawed.contains("ЗАМОРОЖЕН"))
        try expect(text.contains("Сейчас в работе: «new», «thawed».") || text.contains("Сейчас в работе: «thawed», «new».") )
        try expect(text.contains("Без изменений: «old».") && text.contains("Заморожены: «cold»."))
        try expect(text.contains("Что дальше: buy strings"))
        try expect(text.contains("Проект «empty»") && (0..<25).allSatisfy { text.contains("Проект «big\($0)»") } && text.contains("читаемых записей о состоянии нет"))
    }
}
