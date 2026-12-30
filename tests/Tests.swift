// Tests of the engine, with the real macOS rsync. Everything happens in a temporary folder: nothing is touched on the real Mac.
import Foundation

var passed = 0, failed = 0
func check(_ name: String, _ ok: Bool) {
    if ok { passed += 1; print("  ok    \(name)") } else { failed += 1; print("  FAILED \(name)") }
}
let files = FileManager.default

/// Fake home folder, with a space in its name, and fake disk.
final class Bench {
    let path = NSTemporaryDirectory().replacingOccurrences(of: "//", with: "/") + "cb " + UUID().uuidString
    let backup: Backup
    var clock = Backup.date("2026-06-15-120000")!
    var connected = true
    var root: String { "\(path)/disk/Backups" }
    init() {
        backup = Backup(home: "\(path)/home", support: "\(path)/home/Library/Application Support/x")
        backup.config = Config(disk: "id", diskName: "D")
        backup.now = { [unowned self] in self.clock }
        backup.mount = { [unowned self] _ in self.connected ? "\(self.path)/disk" : nil }
        backup.usage = { _ in 0 }
        try! files.createDirectory(atPath: "\(path)/disk", withIntermediateDirectories: true)
    }
    deinit { try? files.removeItem(atPath: path) }
    func write(_ name: String, _ text: String = "x") {
        let full = "\(path)/\(name)"
        try! files.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! text.write(toFile: full, atomically: true, encoding: .utf8)
    }
    func has(_ name: String) -> Bool { files.fileExists(atPath: "\(path)/\(name)") }
    func snapshot(_ name: String) { write("disk/Backups/\(name)/f") }
    func names() -> [String] { try! files.contentsOfDirectory(atPath: root).sorted() }
    func inode(_ name: String) -> UInt64 { var s = stat(); stat("\(path)/\(name)", &s); return s.st_ino }
    func later(_ seconds: Double) { clock += seconds }
    /// Fake rsync, to cause a failure.
    func tool(_ script: String) {
        write("tool", "#!/bin/sh\n" + script)
        try! files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(path)/tool")
        backup.tool = "\(path)/tool"
    }
}

func copy() {
    let b = Bench(), first = "disk/Backups/2026-06-15-120000", second = "disk/Backups/2026-06-15-140000"
    b.write("home/a.txt", "one"); b.write("home/été.txt"); b.write("home/deleted.txt"); b.write("home/p/node_modules/m"); b.write("home/Library/Caches/c")
    b.write("home/Library/Application Support/VSCodium/User/settings.json"); b.write("home/Library/Application Support/VSCodium/other"); b.write("home/docs/Library/kept")
    try! files.createSymbolicLink(atPath: "\(b.path)/home/link", withDestinationPath: "a.txt")
    try! """
    # comment
    - node_modules/
    + /Library/
    + /Library/Application Support/
    + /Library/Application Support/VSCodium/
    + /Library/Application Support/VSCodium/User/
    + /Library/Application Support/VSCodium/User/settings.json
    - /Library/**
    """.write(toFile: b.backup.exclusionsFile, atomically: true, encoding: .utf8)
    check("first copy", b.backup.run() == .done("2026-06-15-120000"))
    check("files copied, link included", b.has("\(first)/a.txt") && b.has("\(first)/été.txt") && (try? files.destinationOfSymbolicLink(atPath: "\(b.path)/\(first)/link")) == "a.txt")
    check("exclusions respected", !b.has("\(first)/p/node_modules") && !b.has("\(first)/Library/Caches") && !b.has("\(first)/Library/Application Support/VSCodium/other"))
    check("exception and folder with the same name kept", b.has("\(first)/Library/Application Support/VSCodium/User/settings.json") && b.has("\(first)/docs/Library/kept"))
    check("state recorded", b.backup.state.kind == .done && b.backup.state.last == b.clock)
    b.later(1800)
    check("less than an hour later: nothing", b.backup.run() == .tooSoon && b.names().count == 1)
    check("unless requested", b.backup.run(force: true) == .done("2026-06-15-123000"))
    b.later(5400); b.write("home/a.txt", "two !"); try! files.removeItem(atPath: "\(b.path)/home/deleted.txt")
    check("next copy", b.backup.run() == .done("2026-06-15-140000"))
    check("unchanged file shared, no extra space", b.inode("\(first)/été.txt") == b.inode("\(second)/été.txt"))
    check("old version kept", (try? String(contentsOfFile: "\(b.path)/\(first)/a.txt", encoding: .utf8)) == "one" && (try? String(contentsOfFile: "\(b.path)/\(second)/a.txt", encoding: .utf8)) == "two !")
    check("deleted file: only in the old one", b.has("\(first)/deleted.txt") && !b.has("\(second)/deleted.txt"))
    check("home folder untouched", b.has("home/p/node_modules/m") && b.has("home/Library/Caches/c"))
}

func problems() {
    let b = Bench()
    b.write("home/a")
    b.connected = false
    check("missing disk: nothing recorded", b.backup.run() == .notConnected && b.backup.state == State())
    b.connected = true
    b.snapshot("2026-06-14-120000"); b.snapshot("2026-06-14-130000.encours"); b.snapshot("2026-06-14-140000.unfinished"); b.snapshot("photos"); b.snapshot("vacances.encours")
    b.tool("for a; do :; done; mkdir -p \"$a\"; echo 'disk unplugged' >&2; exit 23")
    check("failed copy reported with its reason", b.backup.run() == .failed("disk unplugged") && b.backup.state.problem == "disk unplugged")
    check("failed copy: last success kept", b.backup.state.last == Backup.date("2026-06-14-120000"))
    check("leftovers of copies removed, other folders kept", b.names() == ["2026-06-14-120000", "photos", "vacances.encours"])
    b.write("home/Documents/d"); b.write("home/Pictures/p"); chmod("\(b.path)/home/Documents", 0); chmod("\(b.path)/home/Pictures", 0)
    try! b.backup.setRules("- /Pictures/")
    check("denied folder: named, excluded one ignored", b.backup.blocked() == ["Documents"])
    let kept = b.names()
    check("denied folder: no copy", b.backup.run() == .failed(t("Accès refusé : %@", "Documents")) && b.names() == kept && b.backup.state.blocked == ["Documents"])
    chmod("\(b.path)/disk", 0)
    check("denied disk: named", b.backup.blocked() == ["Documents", "D"])
    for folder in ["disk", "home/Documents", "home/Pictures"] { chmod("\(b.path)/\(folder)", 0o755) }
    check("access restored: nothing denied any more", b.backup.blocked().isEmpty)
    b.write("home/ok/secret/s"); chmod("\(b.path)/home/ok/secret", 0)
    let real = b.backup.tool; b.backup.tool = "/usr/bin/rsync"
    check("unreadable subfolder: failure, nothing kept", { if case .failed(let why) = b.backup.run() { return why.contains("secret") && b.names() == kept }; return false }())
    chmod("\(b.path)/home/ok/secret", 0o755); b.backup.tool = real
    let rules = try! b.backup.rules()
    try! files.removeItem(atPath: b.backup.exclusionsFile)
    check("unreadable exclusions: no copy", { if case .failed = b.backup.run() { return true }; return false }())
    try! b.backup.setRules(rules)
    b.tool("kill -9 $$")
    check("killed copy: failure", { if case .failed = b.backup.run() { return true }; return false }())
    b.tool("for a; do :; done; mkdir -p \"$a\"; exit 24")
    check("file gone during the copy: success", b.backup.run() == .done("2026-06-15-120000"))
    b.tool("sleep 2")
    b.later(7200)
    let done = DispatchSemaphore(value: 0)
    var outcome = Outcome.busy
    DispatchQueue.global().async { outcome = b.backup.run(); done.signal() }
    while b.backup.state.kind != .running { usleep(10_000) }
    usleep(200_000)
    let other = Backup(home: b.backup.home, support: b.backup.support)
    other.mount = b.backup.mount
    check("two copies at the same time: refused", other.run(force: true) == .busy)
    b.backup.stop(); done.wait()
    check("app stopped: copy cut off, recorded as a failure", { if case .failed = outcome { return true }; return false }() && b.backup.state.kind == .failed)
    try! JSONEncoder().encode(State(kind: .running, date: b.clock)).write(to: URL(fileURLWithPath: "\(b.backup.support)/state.json"))
    b.backup.recover()
    check("Mac shut down during a copy: failure on reopening", b.backup.state.kind == .failed)
    for folder in ["", "..", "a/b", ".Trash"] {
        b.backup.config.folder = folder
        check("folder refused: \(folder)", b.backup.run(force: true) == .notConnected)
    }
}

func pruning() {
    let b = Bench()
    // May 11 to 17: a full week, older than 30 days
    for day in ["11", "13", "17", "18"] { b.snapshot("2026-05-\(day)-100000") }
    b.snapshot("2026-05-17-090000"); b.snapshot("2026-06-01-100000"); b.snapshot("2026-06-01-110000"); b.snapshot("photos")
    b.clock = Backup.date("2026-06-25-120000")!
    b.backup.prune(b.root)
    check("sorting: one a week after 30 days, everything before", b.names() == ["2026-05-17-100000", "2026-05-18-100000", "2026-06-01-100000", "2026-06-01-110000", "photos"])
    b.backup.usage = { [unowned b] _ in b.names().count > 3 ? 0.95 : 0.5 }
    b.backup.prune(b.root)
    check("full disk: oldest first", b.names() == ["2026-06-01-100000", "2026-06-01-110000", "photos"])
    b.backup.usage = { _ in 0.99 }
    b.backup.prune(b.root)
    check("disk still full: the last one is kept", b.names() == ["2026-06-01-110000", "photos"])
    b.snapshot("2026-06-01-100000/lecture"); chmod("\(b.root)/2026-06-01-100000/lecture", 0o555)
    b.backup.prune(b.root)
    check("read-only folder: removed too", b.names() == ["2026-06-01-110000", "photos"])
    // Change of year: December 28, 2026 to January 3, 2027, same week
    let y = Bench()
    y.snapshot("2026-12-29-100000"); y.snapshot("2027-01-02-100000"); y.clock = Backup.date("2027-06-01-120000")!
    y.backup.prune(y.root)
    check("week across two years", y.names() == ["2027-01-02-100000"])
}

func texts(_ root: String) {
    var keys: [String] = []
    for file in files.enumerator(atPath: "\(root)/app/Sources")!.compactMap({ $0 as? String }) where file.hasSuffix(".swift") && !file.hasSuffix("Strings.swift") {
        let code = try! String(contentsOfFile: "\(root)/app/Sources/\(file)", encoding: .utf8)
        let found = try! NSRegularExpression(pattern: #"\bt\("((?:[^"\\]|\\.)*)""#).matches(in: code, range: NSRange(code.startIndex..., in: code))
        keys += found.map { String(code[Range($0.range(at: 1), in: code)!]) }
    }
    let missing = Set(keys).subtracting(english.keys), unused = Set(english.keys).subtracting(keys)
    check("every text has its translation \(missing)", !keys.isEmpty && missing.isEmpty)
    check("no useless translation \(unused)", unused.isEmpty)
    func count(_ text: String) -> Int { text.components(separatedBy: "%@").count }
    check("same number of values in each language", english.allSatisfy { count($0.key) == count($0.value) })
}

copy(); problems(); pruning(); texts(CommandLine.arguments[1])
print("\nResult: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
