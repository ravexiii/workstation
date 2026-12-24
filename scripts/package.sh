#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

# По архитектуре и склейка lipo: сборка сразу под две (--arch) требует Xcode, а так хватает Command Line Tools.
# У каждой архитектуры своя папка сборки: в общей SwiftPM путается на повторной сборке
set --
for arch in arm64 x86_64; do
  # В DMG не нужны отладочные таблицы с абсолютными путями машины сборки.
  flags="-c release -debug-info-format none --triple $arch-apple-macosx13.0 --scratch-path .build/$arch"
  swift build $flags
  set -- "$@" "$(swift build $flags --show-bin-path)/workstation"
done
mkdir -p .build/universal
binary=.build/universal/workstation
lipo -create -output "$binary" "$@"
version=$("$binary" --version)
out="dist/$version"
app="$out/WorkStation/WorkStation.app"
# MIT: текст лицензии идёт с каждой копией — и на образе, и внутри приложения (в ~/Applications ставится только оно)
copyright=$(grep -m1 '^Copyright' LICENSE | sed 's/^Copyright (c) /© /')

mkdir -p "$out"
rm -rf "$out/WorkStation"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/workstation"
"$binary" render-icon "$app/Contents/Resources/AppIcon.icns"
# До подписи: всё, что положено в приложение после неё, подпись ломает
cp LICENSE "$app/Contents/Resources/LICENSE"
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
  <key>NSHumanReadableCopyright</key><string>$copyright · лицензия MIT</string>
</dict>
</plist>
PLIST
codesign --force --sign - --identifier local.workstation "$app"
codesign --verify --strict "$app"
cp docs/GUIDE.md "$out/WorkStation/README.md"
cp LICENSE "$out/WorkStation/LICENSE"
cd "$out"
hdiutil create -ov -volname WorkStation -srcfolder WorkStation -format UDZO WorkStation.dmg
hdiutil verify WorkStation.dmg
shasum -a 256 WorkStation.dmg > WorkStation.dmg.sha256
cat WorkStation.dmg.sha256
