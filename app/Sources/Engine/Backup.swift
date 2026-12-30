// Copies the home folder to an external disk. Each backup is a complete, dated folder;
// unchanged files are shared with the previous one (hard links) and take no space.
import Foundation

struct Config: Codable, Equatable {
    var disk = ""               // volume identifier, stable even if the disk is renamed
    var diskName = ""
    var folder = "Backups"      // backup folder, at the root of the disk
    var lang = ""
}

struct State: Codable, Equatable {
    enum Kind: String, Codable { case none, running, done, failed }
    var kind = Kind.none
    var date = Date.distantPast
    var last: Date?             // last successful backup
    var problem = ""
    var blocked: [String]?      // folders that macOS denies to the app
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
    /// Replaceable in tests.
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

    // MARK: settings and state

    var exclusionsFile: String { "\(support)/exclusions.txt" }
    /// Exclusion rules. An unreadable file stops the copy: without it, everything would be copied.
    func rules() throws -> String { try String(contentsOfFile: exclusionsFile, encoding: .utf8) }
    /// Without a final line break, the macOS rsync may misread the last rule: it is always added.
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

    /// When the app opens: a copy recorded as running was cut off (Mac shut down, app force-quit).
    func recover() { if state.kind == .running { note(.failed, last: state.last, problem: t("Copie interrompue.")) } }

    // MARK: disks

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
    /// Backup folder, nil if the disk is not connected.
    var root: String? {
        let config = config
        guard !config.folder.isEmpty, !config.folder.contains("/"), !config.folder.hasPrefix(".") else { return nil }
        return mount(config.disk).map { "\($0)/\(config.folder)" }
    }

    // MARK: backup names

    private static func formatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"; f.isLenient = false
        return f
    }
    static func name(_ date: Date) -> String { formatter().string(from: date) }
    static func date(_ name: String) -> Date? { name.count == 17 ? formatter().date(from: name) : nil }
    static let unfinished = ".unfinished"

    /// Finished backups, oldest first. Any other folder is ignored.
    func snapshots(_ root: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root).filter { Self.date($0) != nil }.sorted()
    }

    // MARK: copy

    @discardableResult
    func run(force: Bool = false) -> Outcome {
        guard let root else { return .notConnected }
        // One copy at a time: macOS releases this lock even after a crash
        let lock = open("\(support)/lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { if lock >= 0 { close(lock) }; return .busy }
        defer { flock(lock, LOCK_UN); close(lock) }

        var last = state.last
        func fail(_ problem: String) -> Outcome { note(.failed, last: last, problem: problem); return .failed(problem) }
        let files = FileManager.default
        // A copy without these folders would look complete: it is not started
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
        // ".encours": name used by the old version
        [unfinished, ".encours"].contains { name.hasSuffix($0) && date(String(name.dropLast($0.count))) != nil }
    }

    /// Deletes a backup. A folder copied as read-only would block it: its rights are opened, folders only.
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

    /// Runs rsync, without a shell. Returns nil if everything is copied, otherwise the problem.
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
        // 24: a file vanished during the copy, normal on a Mac in use
        if process.terminationReason == .exit, [0, 24].contains(process.terminationStatus) { return nil }
        let lines = text.split(separator: "\n").suffix(3).joined(separator: "\n")
        return lines.isEmpty ? t("Copie interrompue.") : lines
    }

    /// Stops the running copy, when the app closes.
    func stop() {
        guardian.lock(); defer { guardian.unlock() }
        process?.terminate()
    }

    // MARK: sorting

    /// Keeps everything for 30 days, then the latest of each week. Beyond 90% of the disk, removes the oldest ones.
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

    // MARK: access

    /// Folders to copy, or disk, that macOS denies to the app. On the first read, macOS asks and waits for the answer.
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
