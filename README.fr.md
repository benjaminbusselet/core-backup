# core-backup

**Une app de la barre des menus qui sauvegarde ton dossier personnel sur un disque externe, écrite en Swift.**

[English version](README.md)

> État : **0.1.0**, première version. Testée sur macOS 27.3.1 (puce Apple).

## Ce qu'elle fait

- **Automatique** : une copie a lieu au branchement du disque, puis chaque heure.
- **Dossiers datés** : chaque sauvegarde est un dossier complet, lisible dans le Finder. Les fichiers inchangés sont partagés avec la précédente (liens physiques) et ne prennent pas de place en plus.
- **Tri** : tout est gardé 30 jours, puis une sauvegarde par semaine. Au-delà de 90 % du disque, les plus anciennes sont retirées. La dernière est toujours gardée.
- **Alertes** : l'icône change quand une sauvegarde manque ou a échoué. Un rappel arrive après 7 jours sans sauvegarde.
- **Tes choix** : disque, exclusions, ouverture avec la session, français ou anglais.

## Installer

Demande macOS 13 ou plus récent, et un disque externe au format APFS ou Mac OS étendu.

1. Construire l'app (demande Xcode) : `./build-app.sh --install` la place dans `/Applications`.
2. Ouvrir Core-Backup et choisir le disque.
3. Accepter les demandes de macOS : ton dossier `Documents` et le disque. L'accès complet au disque n'est pas nécessaire. Si un dossier est refusé, l'app le nomme et ne copie rien.

L'app est signée avec le certificat local nommé dans `SIGN_IDENTITY` (par défaut, celui créé par `sign-setup.sh` dans [core-eraser](https://github.com/benjaminbusselet/core-eraser)). Sans certificat, ces accès sont à redonner après chaque construction.

## Restaurer

Ouvrir les sauvegardes depuis le menu, puis copier les fichiers voulus depuis un dossier daté.

## Limites connues

- **L'app ne chiffre pas les sauvegardes.** Utilise un disque chiffré : une sauvegarde contient tes fichiers privés, comme `.ssh`.
- Les attributs étendus (étiquettes du Finder, par exemple) ne sont pas copiés.
- Certains dossiers demandent l'accès complet au disque si tu les inclus, comme `~/.Trash` ou des parties de `~/Library`.
- Par défaut, `~/Library` n'est pas copié, sauf les règles que tu ajoutes.

## Tests

`tests/run-tests.sh` lance tout dans un dossier temporaire, avec le vrai `rsync` de macOS.

## Sécurité

Voir [SECURITY.md](SECURITY.md).

## Licence

[MIT](LICENSE). Mac et macOS sont des marques d'Apple Inc. Ce projet n'est pas affilié à Apple.
