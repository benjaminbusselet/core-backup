// Settings window: access, disk, login item, language and exclusions.
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let backup: Backup
    let changed: () -> Void
    @SwiftUI.State private var config: Config
    @SwiftUI.State private var rules: String
    @SwiftUI.State private var saved: String
    @SwiftUI.State private var login = SMAppService.mainApp.status == .enabled
    @SwiftUI.State private var blocked: [String]?
    @SwiftUI.State private var volumes = Backup.volumes()
    @SwiftUI.State private var lang = appLang

    init(backup: Backup, changed: @escaping () -> Void) {
        self.backup = backup; self.changed = changed
        let text = (try? backup.rules()) ?? ""
        _config = .init(initialValue: backup.config)
        _rules = .init(initialValue: text)
        _saved = .init(initialValue: text)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent(t("Folder access")) {
                    if blocked == nil { ProgressView().controlSize(.small) }
                    else if blocked == [] { Label(t("Granted"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else {
                        Button(t("Open System Settings")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                        }
                    }
                }
                if let blocked, !blocked.isEmpty {
                    Text(t("Access denied: %@", blocked.joined(separator: ", ")) + ". " + t("In the list, open Core-Backup and add them with “+”.")).font(.callout).foregroundStyle(.orange)
                }
            }
            Section {
                Picker(t("Disk"), selection: $config.disk) {
                    if config.disk.isEmpty { Text(t("None")).tag("") }
                    ForEach(volumes, id: \.id) { Text($0.name).tag($0.id) }
                    if !config.disk.isEmpty, !volumes.contains(where: { $0.id == config.disk }) { Text(t("%@ (not connected)", config.diskName)).tag(config.disk) }
                }
                Text(t("Folder on the disk: %@", config.folder)).font(.callout).foregroundStyle(.secondary)
                Text(t("A copy runs when the disk is plugged in, then every hour. Everything is kept for 30 days, then one backup per week."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle(t("Open at login"), isOn: $login)
                Picker(t("Language"), selection: $lang) { Text("Français").tag("fr"); Text("English").tag("en") }
            }
            Section(t("What is not copied")) {
                Text(t("“-” excludes, “+” keeps an exception. The first matching rule wins. A leading “/” means the root of your home folder."))
                    .font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $rules).font(.system(.body, design: .monospaced)).frame(height: 180).autocorrectionDisabled()
                HStack { Spacer(); Button(t("Save")) { save() }.disabled(rules == saved) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 640)
        .onChange(of: config.disk) { id in
            if let volume = volumes.first(where: { $0.id == id }) { config.diskName = volume.name }
            backup.config = config
            changed()
        }
        .onChange(of: lang) { new in appLang = new; config.lang = new; backup.config = config; changed() }
        .onChange(of: login) { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { login = SMAppService.mainApp.status == .enabled }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            volumes = Backup.volumes(); check()
        }
        .onAppear { check() }
    }

    /// In the background: macOS may ask a question and wait for the answer. Access given since: the copy is started again.
    private func check() {
        DispatchQueue.global().async {
            let found = backup.blocked()
            DispatchQueue.main.async {
                let before = blocked ?? backup.state.blocked ?? []
                blocked = found
                if found.isEmpty, !before.isEmpty { changed() }
            }
        }
    }

    private func save() {
        if (try? backup.setRules(rules)) != nil { saved = rules }
    }
}
