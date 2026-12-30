#!/bin/bash
# Builds build/core-backup.app, or /Applications/Core-Backup.app with --install. Needs Xcode (SwiftUI macros are not in the command line tools alone).
set -eu

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
case "${1:-}" in
    "") APP="$ROOT/build/core-backup.app" ;;
    --install) APP="/Applications/Core-Backup.app" ;;
    *) echo "Usage: ./build-app.sh [--install]" >&2; exit 2 ;;
esac
VERSION="$(cat "$ROOT/VERSION")"
ID="io.github.benjaminbusselet.core-backup"
SOURCES=("$ROOT"/app/Sources/*/*.swift)

# Everything is prepared apart: a compilation error leaves the previous app in place
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/core-backup.app"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources" "$(dirname "$APP")"

# Universal app (Apple chip and Intel): one build per architecture, joined by lipo
JOBS=()
for ARCH in arm64 x86_64; do
    swiftc -O -swift-version 5 -parse-as-library -target "$ARCH-apple-macos13.0" "${SOURCES[@]}" -o "$TMP/$ARCH" &
    JOBS+=($!)
done
for JOB in "${JOBS[@]}"; do wait "$JOB"; done
lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$NEW/Contents/MacOS/core-backup"

# Icon: drawn by app/icon.swift, made in every size
swiftc -swift-version 5 "$ROOT/app/icon.swift" -o "$TMP/icon"
mkdir "$TMP/AppIcon.iconset"
"$TMP/icon" "$TMP/icon.png"
for SIZE in 16 32 128 256 512; do
    sips -z $SIZE $SIZE "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${SIZE}x${SIZE}.png" >/dev/null
    sips -z $((SIZE * 2)) $((SIZE * 2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o "$NEW/Contents/Resources/AppIcon.icns"

PLIST="$NEW/Contents/Info.plist"
plutil -create xml1 "$PLIST"
text() { plutil -insert "$1" -string "$2" "$PLIST"; }
text CFBundleIdentifier "$ID"
text CFBundleExecutable core-backup
text CFBundleName Core-Backup
text CFBundleIconFile AppIcon
text CFBundlePackageType APPL
text CFBundleShortVersionString "$VERSION"
text CFBundleVersion "$VERSION"
text LSMinimumSystemVersion 13.0
text CFBundleDevelopmentRegion fr
plutil -insert CFBundleLocalizations -json '["fr","en"]' "$PLIST"
# Sentence shown by macOS when it asks for access to a folder
usage() {
    mkdir -p "$NEW/Contents/Resources/$1.lproj"
    for KEY in Documents Desktop Downloads; do echo "NS${KEY}FolderUsageDescription = \"$2\";"; done >"$NEW/Contents/Resources/$1.lproj/InfoPlist.strings"
    echo "NSRemovableVolumesUsageDescription = \"$3\";" >>"$NEW/Contents/Resources/$1.lproj/InfoPlist.strings"
}
usage en "Core-Backup copies this folder to your backup disk." "Core-Backup writes your backups to this disk."
usage fr "Core-Backup copie ce dossier sur ton disque de sauvegarde." "Core-Backup écrit tes sauvegardes sur ce disque."
for KEY in NSDocumentsFolder NSDesktopFolder NSDownloadsFolder NSRemovableVolumes; do text "${KEY}UsageDescription" "Core-Backup needs this access to back up your files."; done
plutil -insert LSUIElement -bool true "$PLIST"
plutil -insert NSHighResolutionCapable -bool true "$PLIST"

# Signed with a stable local certificate (Core-Eraser's by default), otherwise ad hoc
IDENTITY="${SIGN_IDENTITY:-core-eraser local signing}"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
    codesign --force --sign "$IDENTITY" --identifier "$ID" "$NEW"
else
    echo "Warning: no '$IDENTITY' certificate, ad hoc signature." >&2
    echo "Folder access will be lost at each build. See the README." >&2
    codesign --force --sign - "$NEW"
fi
codesign --verify --strict "$NEW"
# Only replaces a version of this app, never another one with the same name
if [ -e "$APP" ] && [ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist" 2>/dev/null)" != "$ID" ]; then
    echo "Error: $APP is another app, nothing replaced." >&2
    exit 1
fi
rm -rf "$APP"
mv "$NEW" "$APP"
echo "Built $APP ($VERSION)"
