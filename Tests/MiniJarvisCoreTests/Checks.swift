import Foundation
import MiniJarvisCore
struct CheckFailure: Error, CustomStringConvertible { let description: String }
func expect(_ value: @autoclosure () throws -> Bool, file: StaticString = #filePath, line: UInt = #line) throws {
    if try !value() { throw CheckFailure(description: "\(file):\(line): expectation failed") }
}
func expectThrows<T>(_ body: () throws -> T) throws {
    do { _ = try body() } catch { return }
    throw CheckFailure(description: "Expected rejection, but operation succeeded")
}
@main struct Checks {
    static func main() async {
        let p = ProjectsTests(); let b = BoundaryTests(); let limits = LimitsTests(); let notes = NotesTests(); let speech = TranscriptTests()
        let checks: [(String, () throws -> Void)] = [
            ("existing index + Unicode", p.parsesExistingIndexWithUnicodeAndAbsentDocuments),
            ("malformed index rejected", p.rejectsMalformedIndexRatherThanInventingRoot),
            ("context + ambiguity", b.jarvisAmbiguityAndExplicitProjectOverrideContext),
            ("read-only file boundary", b.readOnlyContextExcludesUnrequestedAndRejectsEscapes),
            ("newest dated log", b.newestDatedLogWinsAndContextIsBounded),
            ("loopback endpoint only", b.rejectsRemoteEndpointAndCredentials),
            ("names or overview", p.tellsNamesFromOverview),
            ("overview is bounded and ordered", p.overviewIsBoundedAndOrdered),
            ("stream content and errors", b.streamExposesContentButNeverReasoningAndReportsTruncation),
            ("model cannot invent paths", b.routingCannotInventProjectOrFile),
            ("wrong root and traversal", limits.wrongRootAndTraversalAreRejected),
            ("bounded context + missing files", limits.largeDocumentsAreBoundedAndMissingFilesStayUnknown),
            ("notes stay on this Mac", notes.requestsGoOnlyToThisMacWithThePrivateToken),
            ("a pause loses no words", speech.pausesLoseNothing),
            ("corrections are not doubled", speech.correctionsAreNotDoubled),
            ("references are not read aloud", speech.referencesAreNotReadAloud),
            ("speech arrives in any pieces", speech.speechArrivesInAnyPieces),
            ("waiting is never silent", speech.waitingIsNeverSilent),
            ("broken streaming data", limits.invalidStreamingDataFailsInsteadOfInventingAnswer)
        ]
        var failures = 0
        for (name, check) in checks {
            do { try check(); print("PASS \(name)") }
            catch { failures += 1; print("FAIL \(name): \(error)") }
        }
        if CommandLine.arguments.contains("--live") {
            do { try await live(); print("PASS live index → files → Qwen → stream; source bytes unchanged") }
            catch { failures += 1; print("FAIL live: \(error)") }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--ask") {
            var memory: (String?, [ConversationTurn]) = (nil, [])  // the questions form one conversation
            for question in CommandLine.arguments[(i + 1)...] { do { try await ask(question, &memory) } catch { failures += 1; print("FAIL ask: \(error)") } }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--notes"), i + 1 < CommandLine.arguments.count {
            do { try await NotesTests.live(home: CommandLine.arguments[i + 1]); print("PASS live notes service") }
            catch { failures += 1; print("FAIL live notes: \(error)") }
        }
        print("\(checks.count) boundary checks; failures: \(failures)")
        exit(failures == 0 ? 0 : 1)
    }
    /// Reads project documents and asks the real model; prints the answer and the delays. Nothing is saved.
    static func ask(_ question: String, _ memory: inout (String?, [ConversationTurn])) async throws {
        let start = Date(); func passed() -> String { String(format: "%.1f s", Date().timeIntervalSince(start)) }
        let indexURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/CODE's/PROJECTS_INDEX.md")
        let reader = ProjectReader(indexURL: indexURL); let index = try reader.loadIndex()
        let client = LLMClient(endpoint: try LocalEndpoint("http://127.0.0.1:1234")); let model = "google/gemma-4-26b-a4b-qat"
        print("\n? \(question)")
        var resolution = ProjectResolver.resolve(question, projects: index.projects, current: memory.0)
        print("  resolved \(resolution) \(passed())")
        if resolution == .semantic { resolution = try await client.route(question: question, projects: index.projects, current: memory.0, model: model); print("  routed \(resolution) \(passed())") }
        if resolution == .overview {
            let overview = reader.overview(index: index); let collector = Collector(); let first = Collector()
            print("  overview \(overview.prompt.count) characters")
            if CommandLine.arguments.contains("--show") { print(overview.prompt) }
            _ = try await client.answer(question: question, overview: overview, history: memory.0 == ProjectResolver.all ? memory.1 : [], model: model) { text in
                if await collector.text.isEmpty { await first.append(passed()) }
                await collector.append(text)
            }
            let answer = await collector.text
            if memory.0 != ProjectResolver.all { memory = (ProjectResolver.all, []) }
            memory.1 += [ConversationTurn(role: "user", content: question), ConversationTurn(role: "assistant", content: answer)]
            print("  first words \(await first.text), all \(passed()), \(answer.count) characters, all read aloud: \(spoken(answer, limit: 900).hasSuffix("Остальное в окне.") == false)\n  \(answer)")
            return
        }
        guard case let .project(id) = resolution, let project = index.projects.first(where: { $0.id == id }) else { return }
        let context = try reader.context(project: project, index: index, question: question)
        print("  context \(context.prompt.count) characters"); let collector = Collector(); let first = Collector()
        _ = try await client.answer(question: question, context: context, history: [], model: model) { text in
            if await collector.text.isEmpty { await first.append(passed()) }
            await collector.append(text)
        }
        memory = (id, [])
        print("  first words \(await first.text), all \(passed())\n  \(await collector.text)")
    }
    static func live() async throws {
        let indexURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/CODE's/PROJECTS_INDEX.md")
        let reader = ProjectReader(indexURL: indexURL)
        let indexBytes = try Data(contentsOf: indexURL)
        let index = try reader.loadIndex()
        try expect(index.projects.count >= 7)
        guard let project = index.projects.first(where: { $0.name == "vibe coding helper" }) else { throw CheckFailure(description: "Expected indexed Jarvis development project") }
        let source = try reader.allowedURL(document: "PROJECT_STATE.md", project: project, root: index.root)
        let before = try Data(contentsOf: source)
        let context = try reader.context(project: project, index: index, question: "Каков текущий статус?")
        try expect(context.sources.count == 1)
        let client = LLMClient(endpoint: try LocalEndpoint("http://127.0.0.1:1234"))
        let model = "google/gemma-4-26b-a4b-qat"
        try await client.ensureLoaded(model)
        let jarvisChoices = index.projects.filter { $0.name.lowercased().contains("jarvis") || $0.purpose.lowercased().contains("jarvis") }
        let clarification = try await client.route(question: "Основной проект Джарвис с автокодингом, который сам разрабатывает", projects: jarvisChoices, current: nil, model: model)
        print("LIVE clarification result: \(clarification)")
        try expect(clarification == .project(project.id))
        print("LIVE voice clarification route: vibe coding helper")
        let route = try await client.route(question: "Что с поиском вакансий?", projects: index.projects, current: project.id, model: model)
        print("LIVE route result: \(route)")
        try expect(route == .project("job-agent"))
        print("LIVE route: job-agent (index metadata only)")
        let collector = Collector()
        let clipped = try await client.answer(question: "Что было завершено последним по этому документу? Коротко, с датой и ссылкой [1].", context: context, history: [], model: model) { text in await collector.append(text) }
        let answer = await collector.text
        try expect(!answer.isEmpty && answer.contains("[1]") && !clipped)
        print("LIVE answer: \(answer)")
        let unavailable = LLMClient(endpoint: try LocalEndpoint("http://127.0.0.1:1"))
        do { _ = try await unavailable.loadedModels(); throw CheckFailure(description: "Unavailable API unexpectedly accepted") }
        catch is CheckFailure { throw CheckFailure(description: "Unavailable API unexpectedly accepted") }
        catch { print("LIVE offline failure handled: \(type(of: error))") }
        try expect(try Data(contentsOf: source) == before)
        try expect(try Data(contentsOf: indexURL) == indexBytes)
    }
}
actor Collector {
    var text = ""
    func append(_ value: String) { text += value }
}
