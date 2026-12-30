# core-backup

**A menu bar app that backs up your home folder to an external disk, written in Swift.**

[Version française](README.fr.md)

> Status: **0.1.0**, first version. Tested on macOS 27.3.1 (Apple silicon).

## What it does

- **Automatic**: a copy runs when the disk is plugged in, then every hour.
- **Dated folders**: each backup is a complete folder you can browse in the Finder. Unchanged files are shared with the previous backup (hard links) and take no extra space.
- **Sorting**: everything is kept for 30 days, then one backup per week. Above 90% disk usage, the oldest ones are removed. The latest is always kept.
- **Alerts**: the icon changes when a backup is missing or failed. A reminder comes after 7 days without a backup.
- **Your choices**: disk, exclusions, opening at login, English or French.

## Install

Requires macOS 13 or later, and an external disk formatted as APFS or Mac OS Extended.

1. Build it (requires Xcode): `./build-app.sh --install` puts the app in `/Applications`.
2. Open Core-Backup and choose the disk.
3. Accept the access requests of macOS: your `Documents` folder and the disk. Full Disk Access is not needed. If a folder is refused, the app names it and copies nothing.

The build is signed with the local certificate named in `SIGN_IDENTITY` (by default the one created by `sign-setup.sh` in [core-eraser](https://github.com/benjaminbusselet/core-eraser)). Without a certificate, these accesses must be given again after each build.

## Restore

Open the backups from the menu, then copy the files you need from a dated folder.

## Known limitations

- **Backups are not encrypted by the app.** Use an encrypted disk: a backup contains your private files, such as `.ssh`.
- Extended attributes (Finder tags, for example) are not copied.
- Some folders need Full Disk Access if you include them, such as `~/.Trash` or parts of `~/Library`.
- By default, `~/Library` is not copied, except for the rules you add.

## Tests

`tests/run-tests.sh` runs everything in a temporary folder, with the real `rsync` of macOS.

## Security

See [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). Mac and macOS are trademarks of Apple Inc. This project is not affiliated with Apple.
