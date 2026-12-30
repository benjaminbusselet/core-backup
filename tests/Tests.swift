// Tests du moteur, avec le vrai rsync de macOS. Tout se passe dans un dossier temporaire : rien n'est touché sur le vrai Mac.
import Foundation

var passed = 0, failed = 0
func check(_ name: String, _ ok: Bool) {
    if ok { passed += 1; print("  ok    \(name)") } else { failed += 1; print("  ÉCHEC \(name)") }
}
let files = FileManager.default

/// Faux dossier perso, avec un espace dans son nom, et faux disque.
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
    /// Faux rsync, pour provoquer un échec.
    func tool(_ script: String) {
        write("tool", "#!/bin/sh\n" + script)
        try! files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(path)/tool")
        backup.tool = "\(path)/tool"
    }
}

func copy() {
    let b = Bench(), first = "disk/Backups/2026-06-15-120000", second = "disk/Backups/2026-06-15-140000"
    b.write("home/a.txt", "un"); b.write("home/même.txt"); b.write("home/efface.txt"); b.write("home/p/node_modules/m"); b.write("home/Library/Caches/c")
    b.write("home/Library/Application Support/VSCodium/User/settings.json"); b.write("home/Library/Application Support/VSCodium/autre"); b.write("home/docs/Library/gardé")
    try! files.createSymbolicLink(atPath: "\(b.path)/home/lien", withDestinationPath: "a.txt")
    try! """
    # commentaire
    - node_modules/
    + /Library/
    + /Library/Application Support/
    + /Library/Application Support/VSCodium/
    + /Library/Application Support/VSCodium/User/
    + /Library/Application Support/VSCodium/User/settings.json
    - /Library/**
    """.write(toFile: b.backup.exclusionsFile, atomically: true, encoding: .utf8)
    check("première copie", b.backup.run() == .done("2026-06-15-120000"))
    check("fichiers copiés, lien compris", b.has("\(first)/a.txt") && b.has("\(first)/même.txt") && (try? files.destinationOfSymbolicLink(atPath: "\(b.path)/\(first)/lien")) == "a.txt")
    check("exclusions respectées", !b.has("\(first)/p/node_modules") && !b.has("\(first)/Library/Caches") && !b.has("\(first)/Library/Application Support/VSCodium/autre"))
    check("exception et dossier du même nom gardés", b.has("\(first)/Library/Application Support/VSCodium/User/settings.json") && b.has("\(first)/docs/Library/gardé"))
    check("état noté", b.backup.state.kind == .done && b.backup.state.last == b.clock)
    b.later(1800)
    check("moins d'une heure après : rien", b.backup.run() == .tooSoon && b.names().count == 1)
    check("sauf sur demande", b.backup.run(force: true) == .done("2026-06-15-123000"))
    b.later(5400); b.write("home/a.txt", "deux !"); try! files.removeItem(atPath: "\(b.path)/home/efface.txt")
    check("copie suivante", b.backup.run() == .done("2026-06-15-140000"))
    check("fichier inchangé partagé, sans place en plus", b.inode("\(first)/même.txt") == b.inode("\(second)/même.txt"))
    check("ancienne version gardée", (try? String(contentsOfFile: "\(b.path)/\(first)/a.txt", encoding: .utf8)) == "un" && (try? String(contentsOfFile: "\(b.path)/\(second)/a.txt", encoding: .utf8)) == "deux !")
    check("fichier effacé : encore dans l'ancienne seulement", b.has("\(first)/efface.txt") && !b.has("\(second)/efface.txt"))
    check("dossier personnel intact", b.has("home/p/node_modules/m") && b.has("home/Library/Caches/c"))
}

func problems() {
    let b = Bench()
    b.write("home/a")
    b.connected = false
    check("disque absent : rien n'est noté", b.backup.run() == .notConnected && b.backup.state == State())
    b.connected = true
    b.snapshot("2026-06-14-120000"); b.snapshot("2026-06-14-130000.encours"); b.snapshot("2026-06-14-140000.unfinished"); b.snapshot("photos"); b.snapshot("vacances.encours")
    b.tool("for a; do :; done; mkdir -p \"$a\"; echo 'disque débranché' >&2; exit 23")
    check("copie ratée signalée avec sa raison", b.backup.run() == .failed("disque débranché") && b.backup.state.problem == "disque débranché")
    check("copie ratée : dernière réussite gardée", b.backup.state.last == Backup.date("2026-06-14-120000"))
    check("restes de copies retirés, autres dossiers gardés", b.names() == ["2026-06-14-120000", "photos", "vacances.encours"])
    b.write("home/Documents/d"); b.write("home/Pictures/p"); chmod("\(b.path)/home/Documents", 0); chmod("\(b.path)/home/Pictures", 0)
    try! b.backup.setRules("- /Pictures/")
    check("dossier interdit : nommé, exclu ignoré", b.backup.blocked() == ["Documents"])
    let kept = b.names()
    check("dossier interdit : aucune copie", b.backup.run() == .failed(t("Accès refusé : %@", "Documents")) && b.names() == kept && b.backup.state.blocked == ["Documents"])
    chmod("\(b.path)/disk", 0)
    check("disque interdit : nommé", b.backup.blocked() == ["Documents", "D"])
    for folder in ["disk", "home/Documents", "home/Pictures"] { chmod("\(b.path)/\(folder)", 0o755) }
    check("accès rendus : plus rien d'interdit", b.backup.blocked().isEmpty)
    b.write("home/ok/secret/s"); chmod("\(b.path)/home/ok/secret", 0)
    let real = b.backup.tool; b.backup.tool = "/usr/bin/rsync"
    check("sous-dossier illisible : échec, rien n'est gardé", { if case .failed(let why) = b.backup.run() { return why.contains("secret") && b.names() == kept }; return false }())
    chmod("\(b.path)/home/ok/secret", 0o755); b.backup.tool = real
    let rules = try! b.backup.rules()
    try! files.removeItem(atPath: b.backup.exclusionsFile)
    check("exclusions illisibles : aucune copie", { if case .failed = b.backup.run() { return true }; return false }())
    try! b.backup.setRules(rules)
    b.tool("kill -9 $$")
    check("copie tuée : échec", { if case .failed = b.backup.run() { return true }; return false }())
    b.tool("for a; do :; done; mkdir -p \"$a\"; exit 24")
    check("fichier disparu pendant la copie : réussite", b.backup.run() == .done("2026-06-15-120000"))
    b.tool("sleep 2")
    b.later(7200)
    let done = DispatchSemaphore(value: 0)
    var outcome = Outcome.busy
    DispatchQueue.global().async { outcome = b.backup.run(); done.signal() }
    while b.backup.state.kind != .running { usleep(10_000) }
    usleep(200_000)
    let other = Backup(home: b.backup.home, support: b.backup.support)
    other.mount = b.backup.mount
    check("deux copies en même temps : refusé", other.run(force: true) == .busy)
    b.backup.stop(); done.wait()
    check("arrêt de l'app : copie coupée, notée en échec", { if case .failed = outcome { return true }; return false }() && b.backup.state.kind == .failed)
    try! JSONEncoder().encode(State(kind: .running, date: b.clock)).write(to: URL(fileURLWithPath: "\(b.backup.support)/state.json"))
    b.backup.recover()
    check("Mac éteint pendant une copie : échec à la réouverture", b.backup.state.kind == .failed)
    for folder in ["", "..", "a/b", ".Trash"] {
        b.backup.config.folder = folder
        check("dossier refusé : « \(folder) »", b.backup.run(force: true) == .notConnected)
    }
}

func pruning() {
    let b = Bench()
    // 11 au 17 mai : une semaine entière, plus vieille que 30 jours
    for day in ["11", "13", "17", "18"] { b.snapshot("2026-05-\(day)-100000") }
    b.snapshot("2026-05-17-090000"); b.snapshot("2026-06-01-100000"); b.snapshot("2026-06-01-110000"); b.snapshot("photos")
    b.clock = Backup.date("2026-06-25-120000")!
    b.backup.prune(b.root)
    check("tri : une par semaine après 30 jours, tout avant", b.names() == ["2026-05-17-100000", "2026-05-18-100000", "2026-06-01-100000", "2026-06-01-110000", "photos"])
    b.backup.usage = { [unowned b] _ in b.names().count > 3 ? 0.95 : 0.5 }
    b.backup.prune(b.root)
    check("disque plein : les plus anciennes d'abord", b.names() == ["2026-06-01-100000", "2026-06-01-110000", "photos"])
    b.backup.usage = { _ in 0.99 }
    b.backup.prune(b.root)
    check("disque toujours plein : la dernière est gardée", b.names() == ["2026-06-01-110000", "photos"])
    b.snapshot("2026-06-01-100000/lecture"); chmod("\(b.root)/2026-06-01-100000/lecture", 0o555)
    b.backup.prune(b.root)
    check("dossier en lecture seule : retiré aussi", b.names() == ["2026-06-01-110000", "photos"])
    // Changement d'année : 28 décembre 2026 au 3 janvier 2027, même semaine
    let y = Bench()
    y.snapshot("2026-12-29-100000"); y.snapshot("2027-01-02-100000"); y.clock = Backup.date("2027-06-01-120000")!
    y.backup.prune(y.root)
    check("semaine à cheval sur deux années", y.names() == ["2027-01-02-100000"])
}

func texts(_ root: String) {
    var keys: [String] = []
    for file in files.enumerator(atPath: "\(root)/app/Sources")!.compactMap({ $0 as? String }) where file.hasSuffix(".swift") && !file.hasSuffix("Strings.swift") {
        let code = try! String(contentsOfFile: "\(root)/app/Sources/\(file)", encoding: .utf8)
        let found = try! NSRegularExpression(pattern: #"\bt\("((?:[^"\\]|\\.)*)""#).matches(in: code, range: NSRange(code.startIndex..., in: code))
        keys += found.map { String(code[Range($0.range(at: 1), in: code)!]) }
    }
    let missing = Set(keys).subtracting(english.keys), unused = Set(english.keys).subtracting(keys)
    check("chaque texte a sa traduction \(missing)", !keys.isEmpty && missing.isEmpty)
    check("aucune traduction inutile \(unused)", unused.isEmpty)
    func count(_ text: String) -> Int { text.components(separatedBy: "%@").count }
    check("même nombre de valeurs dans chaque langue", english.allSatisfy { count($0.key) == count($0.value) })
}

copy(); problems(); pruning(); texts(CommandLine.arguments[1])
print("\nRésultat : \(passed) réussi(s), \(failed) échec(s)")
exit(failed == 0 ? 0 : 1)
