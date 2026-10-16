#!/bin/sh
# Собирает WorkStation.app для коллег: универсальная программа (Apple Silicon и Intel), значок, руководство и SHA-256.
# Подписи Apple нет — подпись ad-hoc; скачанное браузером macOS откроет только с подтверждением, скачанное curl — сразу
# (см. README). Архив всегда WorkStation.zip с папкой WorkStation: ссылка на последний релиз и команда установки
# не меняются от версии к версии; версии лежат в dist/<версия>.
set -eu
cd "$(dirname "$0")/.."

# По архитектуре и склейка lipo: сборка сразу под две (--arch) требует Xcode, а так хватает Command Line Tools.
# У каждой архитектуры своя папка сборки: в общей SwiftPM путается на повторной сборке
set --
for arch in arm64 x86_64; do
  flags="-c release --triple $arch-apple-macosx13.0 --scratch-path .build/$arch"
  swift build $flags
  set -- "$@" "$(swift build $flags --show-bin-path)/workstation"
done
mkdir -p .build/universal
binary=.build/universal/workstation
lipo -create -output "$binary" "$@"
version=$("$binary" --version)
out="dist/$version"
app="$out/WorkStation/WorkStation.app"
# MIT: текст лицензии идёт с каждой копией — и в архиве, и внутри приложения (в ~/Applications ставится только оно)
copyright=$(grep -m1 '^Copyright' LICENSE | sed 's/^Copyright (c) /© /')

rm -rf "$out"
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
# Главная репозитория — с картинками из docs/images; в архив — текстовое руководство
cp docs/GUIDE.md "$out/WorkStation/README.md"
cp LICENSE "$out/WorkStation/LICENSE"
(cd "$out/WorkStation" && find WorkStation.app -type f | sort | xargs shasum -a 256 > SHA256SUMS)
(cd "$out" && ditto -c -k --keepParent WorkStation WorkStation.zip && shasum -a 256 WorkStation.zip > WorkStation.zip.sha256)
echo "$out/WorkStation.zip"
cat "$out/WorkStation.zip.sha256"
