// Textes : écrits en français dans le code, traduits ici en anglais.
import Foundation

let appID = "io.github.benjaminbusselet.core-backup"
nonisolated(unsafe) var appLang = "fr"

/// Texte dans la langue choisie ; %@ est remplacé par les valeurs données.
func t(_ french: String, _ values: String...) -> String {
    var parts = (appLang == "fr" ? french : english[french] ?? french).components(separatedBy: "%@")
    var result = parts.removeFirst()
    for (index, part) in parts.enumerated() { result += (index < values.count ? values[index] : "%@") + part }
    return result
}

let english: [String: String] = [
    "Copie interrompue.": "Copy interrupted.",
    "Sauvegarde en cours…": "Backing up…",
    "La dernière sauvegarde a échoué": "The last backup failed",
    "Sauvegarde terminée": "Backup done",
    "Sauvegarde échouée": "Backup failed",
    "Aucune sauvegarde connue": "No known backup",
    "Tes fichiers sont copiés sur %@.": "Your files are copied to %@.",
    "Pense à sauvegarder": "Time to back up",
    "Dernière sauvegarde il y a %@ jours. Branche le disque %@.": "Last backup %@ days ago. Plug in the disk %@.",
    "Aucune sauvegarde connue. Branche le disque %@.": "No known backup. Plug in the disk %@.",
    "Dernière sauvegarde : %@": "Last backup: %@",
    "Disque %@ non branché": "Disk %@ not connected",
    "Choisis un disque dans les réglages": "Choose a disk in Settings",
    "Sauvegarder maintenant": "Back Up Now",
    "Ouvrir les sauvegardes": "Open Backups",
    "Réglages…": "Settings…",
    "Quitter Core-Backup": "Quit Core-Backup",
    "Réglages de Core-Backup": "Core-Backup Settings",
    "Accès aux dossiers": "Folder access",
    "Accès refusé : %@": "Access denied: %@",
    "Donné": "Granted",
    "Dans la liste, ouvre Core-Backup et ajoute-les avec « + ».": "In the list, open Core-Backup and add them with \"+\".",
    "Ouvrir Réglages Système": "Open System Settings",
    "Disque": "Disk",
    "Aucun": "None",
    "%@ (non branché)": "%@ (not connected)",
    "Dossier sur le disque : %@": "Folder on the disk: %@",
    "Ouvrir à l'ouverture de session": "Open at login",
    "Langue": "Language",
    "Ce qui n'est pas copié": "What is not copied",
    "« - » exclut, « + » garde une exception. La première règle qui correspond gagne. « / » au début : à la racine de ton dossier personnel.": "\"-\" excludes, \"+\" keeps an exception. The first matching rule wins. A leading \"/\" means the root of your home folder.",
    "Enregistrer": "Save",
    "Une copie a lieu au branchement du disque, puis chaque heure. Tout est gardé 30 jours, puis une sauvegarde par semaine.": "A copy runs when the disk is plugged in, then every hour. Everything is kept for 30 days, then one backup per week.",
]
