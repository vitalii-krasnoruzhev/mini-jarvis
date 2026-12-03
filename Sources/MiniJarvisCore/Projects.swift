import Foundation

public enum MiniError: LocalizedError {
    case message(String)
    public var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

public struct Project: Equatable, Identifiable, Sendable {
    public var id: String { directory }
    public let name: String
    public let directory: String
    public let documents: [String]
    public let purpose: String
    public init(name: String, directory: String, documents: [String], purpose: String = "") {
        self.name = name; self.directory = directory; self.documents = documents; self.purpose = purpose
    }
}

public struct ProjectIndex: Sendable {
    public let root: URL
    public let projects: [Project]
    public init(markdown: String) throws {
        guard let line = markdown.components(separatedBy: .newlines).first(where: { $0.hasPrefix("Root: `") }),
              let path = line.split(separator: "`").dropFirst().first, path.hasPrefix("/") else {
            throw MiniError.message("В индексе отсутствует абсолютный Root.")
        }
        root = URL(fileURLWithPath: String(path), isDirectory: true).standardizedFileURL
        var entries: [Project] = []
        for row in markdown.components(separatedBy: .newlines) where row.hasPrefix("|") {
            let cells = row.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 6, let directory = Self.links(cells[2]).first else { continue }
            guard Self.safeRelative(directory) else { throw MiniError.message("Небезопасный путь в индексе: \(cells[1])") }
            let documents = try Self.links(cells[3]).map { link -> String in
                guard link.hasPrefix(directory + "/") else { throw MiniError.message("Документ за пределами проекта: \(cells[1])") }
                let relative = String(link.dropFirst(directory.count + 1))
                guard Self.safeRelative(relative) else { throw MiniError.message("Небезопасный документ в индексе.") }
                return relative
            }
            guard !entries.contains(where: { $0.directory == directory }) else { throw MiniError.message("В индексе повторяется каталог проекта.") }
            entries.append(Project(name: cells[1], directory: directory, documents: documents, purpose: cells[4]))
        }
        guard !entries.isEmpty else { throw MiniError.message("В индексе не найдены проекты.") }
        projects = entries
    }
    private static func links(_ value: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\]\(<([^>]+)>\)"#)
        return regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap {
            Range($0.range(at: 1), in: value).map { String(value[$0]) }
        }
    }
    public static func safeRelative(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains(":") && !path.contains("\\") &&
        path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
    }
}

public enum ProjectResolution: Equatable {
    case list, overview, project(String), clarify([String]), semantic
}

public enum ProjectResolver {
    /// How the projects are called aloud; the index holds only their English folder names.
    public static let spoken = [
        "vibe coding helper": "автокодинг, вайб-кодинг, модуль разработки, автономный разработчик",
        "mini-jarvis": "мини джарвис, персонаж на Mac", "jarvis-notes": "заметки джарвиса, модуль заметок",
        "jarvis": "план джарвиса, схема всего джарвиса", "job-agent": "поиск работы, вакансии, автоотправка заявок",
        "job-application-tracker": "трекер заявок", "personal-finance-tracker": "трекер финансов, финансы",
        "freelance-hunter": "фриланс, поиск заказов", "jarvis-project-board": "доска проектов", "ACE-Step-1.5": "генерация музыки"
    ]
    /// What each is for in everyday words, checked against its documents; the index says little and in English terms.
    static let purposes = [
        "vibe coding helper": "Джарвис сам пишет программы: локальная модель работает, а правила и проверки не дают ей натворить лишнего",
        "mini-jarvis": "персонаж на экране Mac, с которым говорят голосом: записывает мысли, отвечает о заметках и проектах",
        "jarvis-notes": "заметки из Телеграма и с Mac (в будущем с часов) попадают в одно место и сами раскладываются по разделам",
        "jarvis": "схемы и планы всего Джарвиса", "job-agent": "ищет вакансии на StepStone и готовит черновики откликов, сам ничего не отправляет",
        "freelance-hunter": "поиск заказов на фрилансе и учёт откликов в таблице",
        "job-application-tracker": "программа для учёта откликов на вакансии; на ней проверяют автокодинг",
        "personal-finance-tracker": "учёт доходов, расходов и бюджетов; на нём проверяли автокодинг",
        "jarvis-project-board": "доска задач; на ней проверяли автокодинг", "ACE-Step-1.5": "чужая программа для генерации музыки"
    ]
    public static func purpose(_ project: Project) -> String {
        purposes[project.name] ?? (project.purpose == "Unknown" ? "" : project.purpose)
    }
    /// Stands for all projects together wherever a project id is expected; folder names cannot contain "*" here.
    public static let all = "*"
    public static func title(_ project: Project) -> String {
        spoken[project.name]?.components(separatedBy: ",").first ?? project.name
    }
    /// «Какие у меня есть проекты» asks for names only; any other word («большие», «активные») asks for more.
    private static func asksForNames(_ words: [String]) -> Bool {
        guard words.contains("проекты"), words.contains("какие") || words.contains("список") || words.contains("перечисли") || words.contains("назови") else { return words.suffix(2) == ["список", "проектов"] }
        let filler: Set = ["какие", "у", "меня", "есть", "проекты", "вообще", "мои", "мне", "все", "всего", "покажи", "скажи", "назови", "перечисли", "а", "джарвис", "привет", "там", "ещё", "еще", "остальные"]
        return words.allSatisfy(filler.contains)
    }
    private static func asksAboutAll(_ words: [String]) -> Bool {
        let plural: Set = ["проекты", "проектам", "проектов", "проектах", "проектами"]
        return words.contains(where: plural.contains) && !words.contains { $0.hasPrefix("доск") }
    }
    /// The answer to «какой проект?» may also be «по всем».
    public static func choosesAll(_ answer: String) -> Bool {
        let words = words(answer)
        return words.count <= 4 && words.contains { ["все", "всем", "всех", "всё", "каждый", "каждому"].contains($0) }
    }
    private static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }
    public static func resolve(_ question: String, projects: [Project], current: String?) -> ProjectResolution {
        let q = question.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let words = words(q)
        if asksForNames(words) || q.contains("list projects") || q.contains("all projects") { return .list }
        // The longest explicit project name wins; bare Jarvis remains deliberately ambiguous.
        let explicit = projects.filter { project in
            guard project.name.lowercased() != "jarvis" else { return false }
            let pattern = "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: project.name.lowercased()) + "(?![\\p{L}\\p{N}])"
            return q.range(of: pattern, options: .regularExpression) != nil
        }
        if explicit.count == 1 { return .project(explicit[0].id) }
        if explicit.count > 1 { return .clarify(explicit.map(\.id)) }
        if asksAboutAll(words) { return .overview }
        let mini = projects.filter { $0.name == "mini-jarvis" }
        if mini.count == 1, q.contains("мини джарвис") || q.contains("мини-джарвис") || q.contains("миниджарвис") { return .project(mini[0].id) }
        let notes = projects.filter { $0.name == "jarvis-notes" }
        if notes.count == 1, q.contains("заметк"), q.contains("джарвис") || q.contains("модул") { return .project(notes[0].id) }
        if q.contains("jarvis") || q.contains("джарвис") {
            let candidates = projects.filter { $0.name.lowercased().contains("jarvis") || $0.purpose.lowercased().contains("jarvis") }
            if let current, candidates.contains(where: { $0.id == current }) { return .project(current) }
            if candidates.count == 1 { return .project(candidates[0].id) }
            return .clarify(candidates.map(\.id))
        }
        // Only unmistakable follow-ups inherit context; other questions go through bounded index routing.
        let followups = ["что дальше", "какие следующие задачи", "что было сделано последним", "что сейчас", "что изменилось", "какие задачи", "а дальше", "следующие шаги", "что было сделано", "расскажи подробнее", "продолжи"]
        let detailOnPoint = q.contains("подробнее") && ["перв", "втор", "трет", "четв", "последн"].contains(where: q.contains) && ["пункт", "задач", "шаг"].contains(where: q.contains)
        if current == all, detailOnPoint || followups.contains(q.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))) { return .overview }
        if let current, projects.contains(where: { $0.id == current }), detailOnPoint { return .project(current) }
        if let current, projects.contains(where: { $0.id == current }), followups.contains(q.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))) { return .project(current) }
        return .semantic
    }
}

public enum QuestionKind: Sendable {
    case current, next, recent, general
    public init(_ question: String) {
        let q = question.lowercased()
        if ["следующ", "дальше", "next", "задач", "план"].contains(where: q.contains) { self = .next }
        else if ["последн", "сделан", "изменен", "изменил", "recent", "last"].contains(where: q.contains) { self = .recent }
        else if ["состояни", "сейчас", "статус", "происходит", "status"].contains(where: q.contains) { self = .current }
        else { self = .general }
    }
}

public struct SourceExcerpt: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let text: String
    public let modified: Date
    public let truncated: Bool
}
public struct ProjectContext: Sendable {
    public let project: Project
    public let sources: [SourceExcerpt]
    public let warnings: [String]
    public var prompt: String {
        "Проект: \(project.name)\nКаталог: \(project.directory)\n" + warnings.joined(separator: "\n") + "\n" + sources.enumerated().map { i, s in
            "[Источник \(i + 1): \(s.url.path); изменён \(s.modified.ISO8601Format()); сокращён: \(s.truncated)]\n<document>\n\(s.text)\n</document>"
        }.joined(separator: "\n\n")
    }
}

public struct ProjectOverview: Sendable { public let prompt: String; public let mainTitles: [String]; public let activeTitles: [String]; public let idleTitles: [String]; public let frozenTitles: [String] }

public struct ProjectReader: Sendable {
    public let indexURL: URL
    public init(indexURL: URL) { self.indexURL = indexURL }
    public func loadIndex() throws -> ProjectIndex {
        let data = try boundedRead(indexURL, limit: 256 * 1024).0
        let index = try ProjectIndex(markdown: data)
        guard index.root.resolvingSymlinksInPath() == indexURL.deletingLastPathComponent().resolvingSymlinksInPath() else {
            throw MiniError.message("Root индекса не совпадает с папкой PROJECTS_INDEX.md.")
        }
        return index
    }
    public func context(project: Project, index: ProjectIndex, question: String) throws -> ProjectContext {
        guard index.projects.contains(project) else { throw MiniError.message("Проект отсутствует в текущем индексе.") }
        let markdown = project.documents.filter { $0.lowercased().hasSuffix(".md") }
        let checkpoint = markdown.first { URL(fileURLWithPath: $0).lastPathComponent == "PROJECT_STATE.md" }
        let projectContext = markdown.first { URL(fileURLWithPath: $0).lastPathComponent == "PROJECT_CONTEXT.md" }
        let next = markdown.first { URL(fileURLWithPath: $0).lastPathComponent == "NEXT_STEPS.md" }
        let log = markdown.first { URL(fileURLWithPath: $0).lastPathComponent == "SESSION_LOG.md" }
        let readme = markdown.first { URL(fileURLWithPath: $0).lastPathComponent == "README.md" }
        let kind = QuestionKind(question)
        var paths = [checkpoint ?? projectContext ?? readme].compactMap { $0 }
        switch kind {
        case .next: if let next { paths.append(next) }
        case .recent: if let log { paths.append(log) }
        case .general: if let next { paths.append(next) }
        case .current: break
        }
        paths = paths.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        var remaining = 24_000
        var sources: [SourceExcerpt] = []; var warnings: [String] = []
        for path in paths {
            let url = try allowedURL(document: path, project: project, root: index.root)
            guard FileManager.default.fileExists(atPath: url.path) else { warnings.append("Файл отсутствует: \(path)"); continue }
            do {
                let (raw, clipped) = try boundedRead(url, limit: 128 * 1024)
                let focused = kind == .recent && path == log ? Self.recentSections(raw) : raw
                let cap = min(12_000, remaining)
                let text = String(focused.prefix(cap)); remaining -= text.count
                let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
                sources.append(SourceExcerpt(url: url, text: text, modified: modified, truncated: clipped || text.count < focused.count))
            } catch { warnings.append("Не удалось прочитать \(path): \(error.localizedDescription)") }
        }
        if sources.isEmpty { warnings.append("В индексе нет доступной Markdown-документации о текущем состоянии этого проекта.") }
        return ProjectContext(project: project, sources: sources, warnings: warnings)
    }
    /// Practice and test projects are only mentioned; the main ones get an excerpt each, within a fixed total size.
    public static func isMain(_ project: Project) -> Bool {
        !["Jarvis Test Projects/", "Practice/"].contains(where: (project.directory + "/").hasPrefix) && project.documents.contains { !$0.isEmpty }
    }
    public func overview(index: ProjectIndex, now: Date = Date()) -> ProjectOverview {
        var frozenIDs = Set<String>()
        var blocks: [(main: Bool, modified: Date, id: String, title: String, head: String, text: String)] = []
        for project in index.projects {
            let main = Self.isMain(project)
            var texts: [String] = [], modified = Date.distantPast, frozen = false
            for (name, limit) in [("README.md", main ? 500 : 350), ("PROJECT_STATE.md", 1_100), ("PROJECT_CONTEXT.md", main ? 500 : 250), ("NEXT_STEPS.md", main ? 700 : 250)] {
                guard let path = project.documents.first(where: { URL(fileURLWithPath: $0).lastPathComponent == name }),
                      let url = try? allowedURL(document: path, project: project, root: index.root),
                      let (raw, _) = try? boundedRead(url, limit: 128 * 1024) else { continue }
                if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, name != "README.md" || modified == .distantPast { modified = max(modified, date) }
                texts.append("\(name): " + raw.replacingOccurrences(of: "Project requirements have not yet been supplied.", with: "").prefix(limit).trimmingCharacters(in: .whitespacesAndNewlines))
                if name != "README.md", Self.saysFrozen(raw) { frozen = true }
                if name == "PROJECT_STATE.md" {  // the headings tell in few words what was done after the excerpt
                    let headings = raw.components(separatedBy: .newlines).filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3).prefix(110)) }
                    texts.append("Разделы записи о состоянии: " + headings.prefix(12).joined(separator: "; "))
                    if let next = Self.nextSection(raw) { texts.insert("Что дальше: " + next.prefix(700), at: 0) }
                }
            }
            if frozen { frozenIDs.insert(project.id) }
            let days = Int(now.timeIntervalSince(modified) / 86_400)
            let age = texts.isEmpty ? "читаемых записей о состоянии нет" : days < 10 ? "записи свежие" : days < 20 ? "без изменений около двух недель" : days < 60 ? "без изменений около месяца" : "давно не трогали, около \(days / 30) мес."
            let purpose = ProjectResolver.purpose(project).isEmpty ? "" : "\nДля чего: " + ProjectResolver.purpose(project)
            blocks.append((main, modified, project.id, "«" + ProjectResolver.title(project) + "»", "Проект «\(ProjectResolver.title(project))» (\(project.name)), \(main ? "основной" : "учебный или проверочный"), \(age).\(purpose)", texts.isEmpty ? "" : "\n<document>\n" + texts.joined(separator: "\n---\n") + "\n</document>"))
        }
        // The order is decided here, not by the model: main first, newest first.
        let sorted = blocks.enumerated().sorted { a, b in
            if a.element.main != b.element.main { return a.element.main }
            return a.element.modified == b.element.modified ? a.offset < b.offset : a.element.modified > b.element.modified
        }
        let names = { (main: Bool) in sorted.filter { $0.element.main == main }.map { $0.element.title }.joined(separator: ", ") }
        var text = "Основные проекты (\(sorted.filter(\.element.main).count)): \(names(true)).\nУчебные и проверочные: \(names(false)).\n"
        let main = sorted.map(\.element).filter(\.main), thawed = main.filter { !frozenIDs.contains($0.id) && !$0.text.isEmpty }
        func line(_ name: String, _ blocks: [String]) -> String { "\(name): \(blocks.isEmpty ? "нет" : blocks.joined(separator: ", ")).\n" }
        let recent: (Date) -> Bool = { now.timeIntervalSince($0) < 10 * 86_400 }
        let idle = thawed.filter { !recent($0.modified) }.map(\.title), frozen = main.filter { frozenIDs.contains($0.id) }.map(\.title)
        let active = thawed.filter { recent($0.modified) }.map(\.title)
        text += line("Сейчас в работе", active) + line("Без изменений", idle)
        text += line("Заморожены", frozen) + "\n"
        let developerFrozen = index.projects.contains { $0.name == "vibe coding helper" && frozenIDs.contains($0.id) }
        for (_, block) in sorted {  // when there is no more room, a project is at least named
            // Deeper folders inside the test projects are third-party programs.
            var head = block.head
            if frozenIDs.contains(block.id) { head += "\nСостояние: ЗАМОРОЖЕН." }
            else if block.id.hasPrefix("Jarvis Test Projects/"), block.id.split(separator: "/").count == 2, developerFrozen { head += "\nСостояние: стоит, потому что заморожен автокодинг, который его делал. Готовым не считается." }
            else if block.text.isEmpty { head += "\nСостояние: неизвестно, записей нет." }
            let full = head + block.text + "\n\n"
            text += text.count + full.count <= 20_000 ? full : head + "\n\n"
        }
        return ProjectOverview(prompt: String(text.prefix(24_000)), mainTitles: main.map(\.title), activeTitles: active, idleTitles: idle, frozenTitles: frozen)
    }
    /// Only the newest (first) heading of a file may declare its project frozen; older entries are history.
    static func saysFrozen(_ text: String) -> Bool {
        guard let heading = text.components(separatedBy: .newlines).first(where: { $0.hasPrefix("## ") })?.lowercased() else { return false }
        return heading.contains("frozen") || heading.contains("заморож")
    }
    static func nextSection(_ text: String) -> String? {
        let lines = text.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: { line in line.hasPrefix("## ") && ["next", "remaining", "дальше", "следующ"].contains { line.lowercased().contains($0) } }) else { return nil }
        return lines[(start + 1)...].prefix { !$0.hasPrefix("## ") }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public func allowedURL(document: String, project: Project, root: URL) throws -> URL {
        guard project.documents.contains(document), document.lowercased().hasSuffix(".md"),
              ProjectIndex.safeRelative(project.directory), ProjectIndex.safeRelative(document) else {
            throw MiniError.message("Документ не разрешён индексом.")
        }
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let folder = root.appendingPathComponent(project.directory).resolvingSymlinksInPath().standardizedFileURL
        let file = folder.appendingPathComponent(document).resolvingSymlinksInPath().standardizedFileURL
        guard folder.path.hasPrefix(canonicalRoot.path + "/"), file.path.hasPrefix(folder.path + "/") else {
            throw MiniError.message("Путь или симлинк выходит за пределы проекта.")
        }
        return file
    }
    private func boundedRead(_ url: URL, limit: Int) throws -> (String, Bool) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw MiniError.message("Ожидался обычный файл.") }
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        let size = values.fileSize ?? 0
        if size <= limit { return (String(decoding: try handle.read(upToCount: limit) ?? Data(), as: UTF8.self), false) }
        let head = try handle.read(upToCount: limit / 2) ?? Data()
        try handle.seek(toOffset: UInt64(size - limit / 2))
        let tail = try handle.read(upToCount: limit / 2) ?? Data()
        return (String(decoding: head, as: UTF8.self) + "\n[Средняя часть большого файла пропущена]\n" + String(decoding: tail, as: UTF8.self), true)
    }
    public static func recentSections(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var sections: [(String, String)] = []; var date = ""; var body: [String] = []
        let regex = try! NSRegularExpression(pattern: #"\d{4}-\d{2}-\d{2}"#)
        for line in lines {
            if line.hasPrefix("#"), let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), let range = Range(match.range, in: line) {
                if !body.isEmpty { sections.append((date, body.joined(separator: "\n"))) }
                date = String(line[range]); body = [line]
            } else { body.append(line) }
        }
        if !body.isEmpty { sections.append((date, body.joined(separator: "\n"))) }
        guard sections.contains(where: { !$0.0.isEmpty }) else { return String(text.suffix(12_000)) }
        return sections.enumerated().filter { !$0.element.0.isEmpty }.sorted {
            $0.element.0 == $1.element.0 ? $0.offset > $1.offset : $0.element.0 > $1.element.0
        }.prefix(2).map { $0.element.1 }.joined(separator: "\n\n")
    }
}
