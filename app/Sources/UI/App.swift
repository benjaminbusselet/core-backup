// Icône de la barre des menus : lance les copies, montre leur état et prévient à la fin.
import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

@main
enum Main {
    static func main() {
        // Une copie ouvre beaucoup de fichiers : limite relevée pour l'app et pour rsync
        var limit = rlimit(rlim_cur: 10240, rlim_max: 0)
        var current = rlimit()
        getrlimit(RLIMIT_NOFILE, &current)
        limit.rlim_max = current.rlim_max
        limit.rlim_cur = min(limit.rlim_cur, current.rlim_max)
        setrlimit(RLIMIT_NOFILE, &limit)
        let app = NSApplication.shared, delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let backup = Backup()
    let queue = DispatchQueue(label: appID, qos: .utility)
    let reminderDays = 7
    lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var state = State()
    var window: NSWindow?
    var animation: Timer?
    var step = 0
    lazy var frames = (0..<12).map { rotated(symbol("arrow.triangle.2.circlepath"), by: -30 * CGFloat($0)) }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Une seule icône : la copie déjà ouverte de l'app garde la main
        if NSRunningApplication.runningApplications(withBundleIdentifier: appID).count > 1 { return NSApp.terminate(nil) }
        let lang = backup.config.lang
        appLang = lang.isEmpty ? (Locale.preferredLanguages.first?.hasPrefix("fr") == true ? "fr" : "en") : lang
        let menu = NSMenu()
        menu.delegate = self; menu.autoenablesItems = false
        item.menu = menu
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        // Premier lancement : ouverture avec la session, modifiable dans les réglages
        if !UserDefaults.standard.bool(forKey: "loginSet"), Bundle.main.bundlePath.hasPrefix("/Applications/") {
            if (try? SMAppService.mainApp.register()) != nil { UserDefaults.standard.set(true, forKey: "loginSet") }
        }
        backup.recover()
        state = backup.state
        backup.onChange = { state in DispatchQueue.main.async { self.show(state) } }
        let center2 = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didWakeNotification] {
            center2.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.start() }
        }
        Timer.scheduledTimer(withTimeInterval: Backup.hour, repeats: true) { [weak self] _ in self?.start(); self?.remind() }
        refresh()
        start()
        remind()
        if backup.config.disk.isEmpty { openSettings() }
    }

    func applicationWillTerminate(_ n: Notification) { backup.stop() }

    func start(force: Bool = false) {
        queue.async { [backup] in backup.run(force: force) }
    }

    // MARK: état

    func show(_ new: State) {
        let old = state
        state = new
        refresh()
        // Un échec répété chaque heure n'est signalé qu'une fois
        if new.kind == .done, old.kind == .running {
            notify("done", t("Sauvegarde terminée"), t("Tes fichiers sont copiés sur %@.", backup.config.diskName))
        } else if new.kind == .failed, UserDefaults.standard.string(forKey: "failure") != new.problem {
            notify("failed", t("Sauvegarde échouée"), new.problem)
            if new.blocked != nil { openSettings() }
        }
        if new.kind != .running { UserDefaults.standard.set(new.kind == .failed ? new.problem : nil, forKey: "failure") }
    }

    var summary: String {
        if backup.config.disk.isEmpty { return t("Choisis un disque dans les réglages") }
        switch state.kind {
        case .running: return t("Sauvegarde en cours…")
        case .failed: return state.blocked == nil ? t("La dernière sauvegarde a échoué") : state.problem
        case .done where state.last != nil: return t("Dernière sauvegarde : %@", text(state.last!))
        default: return t("Aucune sauvegarde connue")
        }
    }

    func refresh() {
        if state.kind == .running {
            if animation == nil {
                let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    step = (step + 1) % frames.count
                    item.button?.image = frames[step]
                }
                RunLoop.main.add(timer, forMode: .common)
                animation = timer
            }
        } else {
            animation?.invalidate(); animation = nil
            let good = state.kind == .done && state.last != nil
            item.button?.image = symbol(good ? "externaldrive" : "externaldrive.badge.exclamationmark")
        }
        item.button?.setAccessibilityLabel("Core-Backup")
        item.button?.toolTip = summary
    }

    /// Disque oublié, ou aucune sauvegarde connue : un rappel par jour au plus.
    func remind() {
        let config = backup.config
        guard !config.disk.isEmpty, !backup.isConnected, state.kind != .running else { return }
        let days = state.last.map { Int(Date().timeIntervalSince($0) / Backup.day) }
        let previous = UserDefaults.standard.object(forKey: "reminder") as? Date ?? .distantPast
        guard days ?? reminderDays >= reminderDays, Date().timeIntervalSince(previous) >= Backup.day else { return }
        UserDefaults.standard.set(Date(), forKey: "reminder")
        notify("reminder", t("Pense à sauvegarder"), days.map { t("Dernière sauvegarde il y a %@ jours. Branche le disque %@.", String($0), config.diskName) }
               ?? t("Aucune sauvegarde connue. Branche le disque %@.", config.diskName))
    }

    func notify(_ id: String, _ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list, .sound]) }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()
        func line(_ title: String, _ action: Selector? = nil, _ enabled: Bool = false, key: String = "") {
            let line = NSMenuItem(title: title, action: action, keyEquivalent: key)
            line.target = self; line.isEnabled = enabled
            menu.addItem(line)
        }
        let config = backup.config, connected = backup.isConnected
        line(summary)
        if state.kind != .done, let last = state.last { line(t("Dernière sauvegarde : %@", text(last))) }
        if !config.disk.isEmpty, !connected { line(t("Disque %@ non branché", config.diskName)) }
        menu.addItem(.separator())
        line(t("Sauvegarder maintenant"), #selector(backUp), connected && state.kind != .running)
        line(t("Ouvrir les sauvegardes"), #selector(openBackups), connected)
        menu.addItem(.separator())
        line(t("Réglages…"), #selector(openSettings), true, key: ",")
        line(t("Quitter Core-Backup"), #selector(quit), true, key: "q")
    }

    @objc func backUp() { start(force: true) }
    @objc func openBackups() { if let root = backup.root { NSWorkspace.shared.open(URL(fileURLWithPath: root)) } }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func openSettings() {
        if window == nil {
            let new = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            new.isReleasedWhenClosed = false
            window = new
        }
        window?.title = t("Réglages de Core-Backup")
        window?.contentView = NSHostingView(rootView: SettingsView(backup: backup) { [weak self] in self?.refresh(); self?.start() })
        window?.setContentSize(window?.contentView?.fittingSize ?? NSSize(width: 520, height: 600))
        if window?.isVisible != true { window?.center() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: outils

    func text(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: appLang); f.dateStyle = .medium; f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f.string(from: date)
    }

    func symbol(_ name: String) -> NSImage {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Core-Backup")!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))!
        image.isTemplate = true
        return image
    }

    func rotated(_ image: NSImage, by angle: CGFloat) -> NSImage {
        let side: CGFloat = 20
        let result = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let turn = NSAffineTransform()
            turn.translateX(by: side / 2, yBy: side / 2); turn.rotate(byDegrees: angle); turn.concat()
            image.draw(in: NSRect(x: -image.size.width / 2, y: -image.size.height / 2, width: image.size.width, height: image.size.height))
            return true
        }
        result.isTemplate = true
        return result
    }
}
