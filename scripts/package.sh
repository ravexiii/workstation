#!/bin/sh
# Собирает WorkStation.app для коллег: универсальная программа (Apple Silicon и Intel), значок, README и SHA-256.
# Подписи Apple нет — подпись ad-hoc; при первом запуске macOS попросит подтверждение (см. README).
set -eu
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 --arch x86_64
binary=.build/apple/Products/Release/workstation
version=$("$binary" --version)
name="WorkStation-$version"
app="dist/$name/WorkStation.app"

rm -rf "dist/$name" "dist/$name.zip" "dist/$name.zip.sha256"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/workstation"
"$binary" render-icon "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.workstation</string>
  <key>CFBundleName</key><string>WorkStation</string>
  <key>CFBundleDisplayName</key><string>WorkStation</string>
  <key>CFBundleExecutable</key><string>workstation</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - --identifier local.workstation "$app"
# Главная репозитория — с картинками из docs/images; в архив — текстовое руководство
cp docs/GUIDE.md "dist/$name/README.md"
(cd "dist/$name" && find WorkStation.app -type f | sort | xargs shasum -a 256 > SHA256SUMS)
(cd dist && ditto -c -k --keepParent "$name" "$name.zip" && shasum -a 256 "$name.zip" > "$name.zip.sha256")
echo "dist/$name.zip"
cat "dist/$name.zip.sha256"
