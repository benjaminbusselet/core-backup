// Fenêtre de réglages : accès, disque, ouverture de session, langue et exclusions.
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
                LabeledContent(t("Accès aux dossiers")) {
                    if blocked == nil { ProgressView().controlSize(.small) }
                    else if blocked == [] { Label(t("Donné"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else {
                        Button(t("Ouvrir Réglages Système")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                        }
                    }
                }
                if let blocked, !blocked.isEmpty {
                    Text(t("Accès refusé : %@", blocked.joined(separator: ", ")) + ". " + t("Dans la liste, ouvre Core-Backup et ajoute-les avec « + ».")).font(.callout).foregroundStyle(.orange)
                }
            }
            Section {
                Picker(t("Disque"), selection: $config.disk) {
                    if config.disk.isEmpty { Text(t("Aucun")).tag("") }
                    ForEach(volumes, id: \.id) { Text($0.name).tag($0.id) }
                    if !config.disk.isEmpty, !volumes.contains(where: { $0.id == config.disk }) { Text(t("%@ (non branché)", config.diskName)).tag(config.disk) }
                }
                Text(t("Dossier sur le disque : %@", config.folder)).font(.callout).foregroundStyle(.secondary)
                Text(t("Une copie a lieu au branchement du disque, puis chaque heure. Tout est gardé 30 jours, puis une sauvegarde par semaine."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section {
                Toggle(t("Ouvrir à l'ouverture de session"), isOn: $login)
                Picker(t("Langue"), selection: $lang) { Text("Français").tag("fr"); Text("English").tag("en") }
            }
            Section(t("Ce qui n'est pas copié")) {
                Text(t("« - » exclut, « + » garde une exception. La première règle qui correspond gagne. « / » au début : à la racine de ton dossier personnel."))
                    .font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $rules).font(.system(.body, design: .monospaced)).frame(height: 180).autocorrectionDisabled()
                HStack { Spacer(); Button(t("Enregistrer")) { save() }.disabled(rules == saved) }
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

    /// En arrière-plan : macOS peut poser une question et attendre la réponse. Accès donné depuis : la copie est relancée.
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
