// Copie du dossier personnel vers un disque externe. Chaque sauvegarde est un dossier complet et daté ;
// les fichiers inchangés sont partagés avec la précédente (liens physiques) et ne prennent pas de place.
import Foundation

struct Config: Codable, Equatable {
    var disk = ""               // identifiant du volume, stable même s'il change de nom
    var diskName = ""
    var folder = "Backups"      // dossier des sauvegardes, à la racine du disque
    var lang = ""
}

struct State: Codable, Equatable {
    enum Kind: String, Codable { case none, running, done, failed }
    var kind = Kind.none
    var date = Date.distantPast
    var last: Date?             // dernière sauvegarde réussie
    var problem = ""
    var blocked: [String]?      // dossiers que macOS interdit à l'app
}

enum Outcome: Equatable { case notConnected, tooSoon, busy, done(String), failed(String) }

final class Backup {
    static let hour = 3600.0, day = 86400.0
    static let keepAllDays = 30, maxUsage = 0.9
    static let defaultExclusions = """
    # - excludes, + keeps an exception. The first matching rule wins.
    # A leading / means the root of the home folder.
    - node_modules/
    - .DS_Store
    - /Library/
    - /.Trash/
    - /.cache/
    - /.npm/

    """

    let home: String, support: String
    /// Remplaçables dans les tests.
    var tool = "/usr/bin/rsync"
    var now: () -> Date = Date.init
    var mount: (String) -> String? = Backup.mountPoint
    var usage: (String) -> Double = Backup.diskUsage
    var onChange: (State) -> Void = { _ in }

    private var process: Process?
    private let guardian = NSLock()

    init(home: String = NSHomeDirectory(), support: String? = nil) {
        self.home = home
        self.support = support ?? "\(home)/Library/Application Support/\(appID)"
        try? FileManager.default.createDirectory(atPath: self.support, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: exclusionsFile) { try? setRules(Self.defaultExclusions) }
    }

    // MARK: réglages et état

    var exclusionsFile: String { "\(support)/exclusions.txt" }
    /// Règles d'exclusion. Un fichier illisible arrête la copie : sans lui, tout serait copié.
    func rules() throws -> String { try String(contentsOfFile: exclusionsFile, encoding: .utf8) }
    /// Sans retour à la fin, le rsync de macOS peut mal lire la dernière règle : il est toujours ajouté.
    func setRules(_ text: String) throws { try (text.hasSuffix("\n") ? text : text + "\n").write(toFile: exclusionsFile, atomically: true, encoding: .utf8) }
    var config: Config {
        get { read("config") ?? Config() }
        set { write(newValue, "config") }
    }
    var state: State { read("state") ?? State() }

    private func read<T: Decodable>(_ name: String) -> T? {
        FileManager.default.contents(atPath: "\(support)/\(name).json").flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    private func write<T: Encodable>(_ value: T, _ name: String) {
        try? JSONEncoder().encode(value).write(to: URL(fileURLWithPath: "\(support)/\(name).json"), options: .atomic)
    }
    private func note(_ kind: State.Kind, last: Date?, problem: String = "", blocked: [String]? = nil) {
        let state = State(kind: kind, date: now(), last: last, problem: problem, blocked: blocked)
        write(state, "state")
        onChange(state)
    }

    /// À l'ouverture de l'app : une copie notée « en cours » a été coupée (Mac éteint, app fermée de force).
    func recover() { if state.kind == .running { note(.failed, last: state.last, problem: t("Copie interrompue.")) } }

    // MARK: disques

    static func volumes() -> [(id: String, name: String, path: String)] {
        let keys: [URLResourceKey] = [.volumeUUIDStringKey, .volumeNameKey, .volumeIsInternalKey, .volumeIsReadOnlyKey, .volumeIsLocalKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []).compactMap { url in
            guard url.path != "/", let v = try? url.resourceValues(forKeys: Set(keys)), let id = v.volumeUUIDString,
                  v.volumeIsInternal != true, v.volumeIsReadOnly != true, v.volumeIsLocal == true else { return nil }
            return (id, v.volumeName ?? url.lastPathComponent, url.path)
        }
    }
    static func mountPoint(_ id: String) -> String? { id.isEmpty ? nil : volumes().first { $0.id == id }?.path }
    static func diskUsage(_ path: String) -> Double {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return 0 }
        let used = Double(s.f_blocks - s.f_bfree), free = Double(s.f_bavail)
        return used + free > 0 ? used / (used + free) : 0
    }
    var isConnected: Bool { mount(config.disk) != nil }
    /// Dossier des sauvegardes, nil si le disque n'est pas branché.
    var root: String? {
        let config = config
        guard !config.folder.isEmpty, !config.folder.contains("/"), !config.folder.hasPrefix(".") else { return nil }
        return mount(config.disk).map { "\($0)/\(config.folder)" }
    }

    // MARK: noms des sauvegardes

    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"; f.isLenient = false
        return f
    }
    static func name(_ date: Date) -> String { formatter().string(from: date) }
    static func date(_ name: String) -> Date? { name.count == 17 ? formatter().date(from: name) : nil }
    static let unfinished = ".unfinished"

    /// Sauvegardes terminées, de la plus ancienne à la plus récente. Tout autre dossier est ignoré.
    func snapshots(_ root: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root).filter { Self.date($0) != nil }.sorted()
    }

    // MARK: copie

    @discardableResult
    func run(force: Bool = false) -> Outcome {
        guard let root else { return .notConnected }
        // Une seule copie à la fois : macOS libère ce verrou même après un arrêt brutal
        let lock = open("\(support)/lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { if lock >= 0 { close(lock) }; return .busy }
        defer { flock(lock, LOCK_UN); close(lock) }

        var last = state.last
        func fail(_ problem: String) -> Outcome { note(.failed, last: last, problem: problem); return .failed(problem) }
        let files = FileManager.default
        // Une copie sans ces dossiers semblerait complète : elle n'est pas lancée
        let blocked = blocked()
        if !blocked.isEmpty {
            let problem = t("Accès refusé : %@", blocked.joined(separator: ", "))
            note(.failed, last: last, problem: problem, blocked: blocked)
            return .failed(problem)
        }
        let previous: String?
        do {
            let rules = try rules()
            if !rules.hasSuffix("\n") { try setRules(rules) }
            try files.createDirectory(atPath: root, withIntermediateDirectories: true)
            previous = try snapshots(root).last
            for name in try files.contentsOfDirectory(atPath: root) where Self.isUnfinished(name) { try? Self.delete("\(root)/\(name)") }
        } catch { return fail(error.localizedDescription) }
        last = previous.flatMap(Self.date)
        if !force, let last, now().timeIntervalSince(last) < Self.hour {
            if state.kind != .done { note(.done, last: last) }
            return .tooSoon
        }

        note(.running, last: last)
        let name = Self.name(now()), partial = "\(root)/\(name)\(Self.unfinished)"
        var args = ["-a", "--delete"]
        if let previous { args.append("--link-dest=\(root)/\(previous)") }
        args += ["--exclude-from=\(exclusionsFile)", "\(home)/", "\(partial)/"]
        if let problem = launch(args) {
            try? Self.delete(partial)
            return fail(problem)
        }
        do { try files.moveItem(atPath: partial, toPath: "\(root)/\(name)") } catch { return fail(error.localizedDescription) }
        prune(root)
        note(.done, last: Self.date(name))
        return .done(name)
    }

    static func isUnfinished(_ name: String) -> Bool {
        // « .encours » : nom utilisé par l'ancienne version
        [unfinished, ".encours"].contains { name.hasSuffix($0) && date(String(name.dropLast($0.count))) != nil }
    }

    /// Efface une sauvegarde. Un dossier copié en lecture seule bloquerait l'effacement : ses droits sont ouverts, dossiers seulement.
    static func delete(_ path: String) throws {
        let files = FileManager.default
        if (try? files.removeItem(atPath: path)) != nil { return }
        func unlock(_ dir: String) {
            var info = stat()
            guard lstat(dir, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return }
            chmod(dir, info.st_mode & 0o7777 | 0o700)
            for name in (try? files.contentsOfDirectory(atPath: dir)) ?? [] { unlock("\(dir)/\(name)") }
        }
        unlock(path)
        try files.removeItem(atPath: path)
    }

    /// Lance rsync, sans interpréteur de commandes. Rend nil si tout est copié, sinon le problème.
    private func launch(_ args: [String]) -> String? {
        let process = Process(), err = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = err
        do { try process.run() } catch { return error.localizedDescription }
        guardian.lock(); self.process = process; guardian.unlock()
        let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guardian.lock(); self.process = nil; guardian.unlock()
        // 24 : un fichier a disparu pendant la copie, normal sur un Mac utilisé
        if process.terminationReason == .exit, [0, 24].contains(process.terminationStatus) { return nil }
        let lines = text.split(separator: "\n").suffix(3).joined(separator: "\n")
        return lines.isEmpty ? t("Copie interrompue.") : lines
    }

    /// Arrête la copie en cours, quand l'app se ferme.
    func stop() {
        guardian.lock(); defer { guardian.unlock() }
        process?.terminate()
    }

    // MARK: tri

    /// Garde tout pendant 30 jours, puis la plus récente de chaque semaine. Au-delà de 90 % du disque, retire les plus anciennes.
    func prune(_ root: String) {
        guard var names = try? snapshots(root) else { return }
        func remove(_ name: String) -> Bool {
            guard (try? Self.delete("\(root)/\(name)")) != nil else { return false }
            names.removeAll { $0 == name }
            return true
        }
        let limit = now().addingTimeInterval(-Double(Self.keepAllDays) * Self.day)
        let calendar = Calendar(identifier: .iso8601)
        var weeks = Set<DateComponents>()
        for name in names.reversed() {
            guard let date = Self.date(name), date < limit else { continue }
            if !weeks.insert(calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)).inserted { _ = remove(name) }
        }
        while names.count > 1, usage(root) > Self.maxUsage, remove(names[0]) {}
    }

    // MARK: accès

    /// Dossiers à copier, ou disque, que macOS refuse à l'app. À la première lecture, macOS pose la question et attend la réponse.
    func blocked() -> [String] {
        func denied(_ path: String) -> Bool {
            if let dir = opendir(path) { closedir(dir); return false }
            return errno == EPERM || errno == EACCES
        }
        let excluded = Set(((try? rules()) ?? "").split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("- /") else { return nil }
            let name = line.dropFirst(3)
            return String(name.hasSuffix("/") ? name.dropLast() : name)
        })
        let files = FileManager.default
        var found = ((try? files.contentsOfDirectory(atPath: home)) ?? []).sorted().filter {
            !excluded.contains($0) && (try? files.attributesOfItem(atPath: "\(home)/\($0)")[.type] as? FileAttributeType) == .typeDirectory && denied("\(home)/\($0)")
        }
        if let disk = mount(config.disk), denied(disk) { found.append(config.diskName) }
        return found
    }
}
