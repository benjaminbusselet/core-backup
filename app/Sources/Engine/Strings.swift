// Texts: written in English in the code, translated into French here.
import Foundation

let appID = "io.github.benjaminbusselet.core-backup"
nonisolated(unsafe) var appLang = "fr"

/// Text in the chosen language; %@ is replaced by the given values.
func t(_ english: String, _ values: String...) -> String {
    var parts = (appLang == "en" ? english : french[english] ?? english).components(separatedBy: "%@")
    var result = parts.removeFirst()
    for (index, part) in parts.enumerated() { result += (index < values.count ? values[index] : "%@") + part }
    return result
}

let french: [String: String] = [
    "Copy interrupted.": "Copie interrompue.",
    "Backing up…": "Sauvegarde en cours…",
    "The last backup failed": "La dernière sauvegarde a échoué",
    "Backup done": "Sauvegarde terminée",
    "Backup failed": "Sauvegarde échouée",
    "No known backup": "Aucune sauvegarde connue",
    "Your files are copied to %@.": "Tes fichiers sont copiés sur %@.",
    "Time to back up": "Pense à sauvegarder",
    "Last backup %@ days ago. Plug in the disk %@.": "Dernière sauvegarde il y a %@ jours. Branche le disque %@.",
    "No known backup. Plug in the disk %@.": "Aucune sauvegarde connue. Branche le disque %@.",
    "Last backup: %@": "Dernière sauvegarde : %@",
    "Disk %@ not connected": "Disque %@ non branché",
    "Choose a disk in Settings": "Choisis un disque dans les réglages",
    "Back Up Now": "Sauvegarder maintenant",
    "Open Backups": "Ouvrir les sauvegardes",
    "Settings…": "Réglages…",
    "Quit Core-Backup": "Quitter Core-Backup",
    "Core-Backup Settings": "Réglages de Core-Backup",
    "Folder access": "Accès aux dossiers",
    "Access denied: %@": "Accès refusé : %@",
    "Granted": "Donné",
    "In the list, open Core-Backup and add them with “+”.": "Dans la liste, ouvre Core-Backup et ajoute-les avec « + ».",
    "Open System Settings": "Ouvrir Réglages Système",
    "Disk": "Disque",
    "None": "Aucun",
    "%@ (not connected)": "%@ (non branché)",
    "Folder on the disk: %@": "Dossier sur le disque : %@",
    "Open at login": "Ouvrir à l'ouverture de session",
    "Language": "Langue",
    "What is not copied": "Ce qui n'est pas copié",
    "“-” excludes, “+” keeps an exception. The first matching rule wins. A leading “/” means the root of your home folder.": "« - » exclut, « + » garde une exception. La première règle qui correspond gagne. « / » au début : à la racine de ton dossier personnel.",
    "Save": "Enregistrer",
    "A copy runs when the disk is plugged in, then every hour. Everything is kept for 30 days, then one backup per week.": "Une copie a lieu au branchement du disque, puis chaque heure. Tout est gardé 30 jours, puis une sauvegarde par semaine.",
]
