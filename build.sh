#!/bin/zsh
# Baut MacCommander.app (Universal: Apple Silicon + Intel) und signiert mit Developer ID.
#   ./build.sh            → build/MacCommander.app
#   ./build.sh --public   → zusätzlich von Apple beglaubigen (Notarisierung) und
#                           build/MacCommander.zip + build/MacCommander.dmg für GitHub erzeugen
set -e
cd "$(dirname "$0")"
APP="build/MacCommander.app"
VERSION="1.0.0"
# Build-Nummer = Anzahl der Git-Commits → steigt mit jedem Stand automatisch
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MacCommander"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacCommander"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>MacCommander</string>
  <key>CFBundleDisplayName</key><string>MacCommander</string>
  <key>CFBundleIdentifier</key><string>app.maccommander.MacCommander</string>
  <key>CFBundleExecutable</key><string>MacCommander</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSDesktopFolderUsageDescription</key><string>MacCommander zeigt und verwaltet Dateien auf dem Schreibtisch.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>MacCommander zeigt und verwaltet Dateien im Ordner Dokumente.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>MacCommander zeigt und verwaltet Dateien im Ordner Downloads.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>MacCommander zeigt Dateien auf externen Laufwerken.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>MacCommander zeigt Dateien auf Netzlaufwerken.</string>
</dict>
</plist>
PLIST

codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "Fertig: $APP (Version $VERSION, Build $BUILD)"

if [[ "${1:-}" == "--public" ]]; then
    NOTARY_PROFILE="MacCleaner-Notar"   # Profil gilt für alle eigenen Apps (xcrun notarytool store-credentials)
    echo "Wird bei Apple beglaubigt (dauert meist 1–5 Minuten) …"
    ditto -c -k --keepParent "$APP" build/notar.zip
    xcrun notarytool submit build/notar.zip --keychain-profile "$NOTARY_PROFILE" --wait | tee build/notar.log
    rm -f build/notar.zip
    grep -q "status: Accepted" build/notar.log || { echo "Beglaubigung fehlgeschlagen – siehe build/notar.log"; exit 1; }
    xcrun stapler staple "$APP"
    spctl -a -vv -t exec "$APP"
    rm -f build/MacCommander.zip
    ditto -c -k --sequesterRsrc --keepParent "$APP" build/MacCommander.zip
    NOTARY_PROFILE="$NOTARY_PROFILE" Tools/make_dmg.sh "$APP" build/MacCommander.dmg Resources/dmg-background.png
    echo "Öffentliche Pakete: build/MacCommander.zip und build/MacCommander.dmg"
fi
