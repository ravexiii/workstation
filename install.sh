#!/bin/sh
# WorkStation — установка и обновление одной строкой:
#   curl -fsSL https://raw.githubusercontent.com/ravexiii/workstation/main/install.sh | sh
#
# Скачивает последнюю версию из Releases и открывает установщик.
# curl не ставит пометку карантина, поэтому macOS не спросит «Всё равно открыть».
set -eu

# Всё в функции: если загрузка оборвётся, sh не выполнит недокачанную строку — main вызывается последней
main() {
  ZIP_URL="https://github.com/ravexiii/workstation/releases/latest/download/WorkStation.zip"

  if [ "$(uname -s)" != "Darwin" ]; then
    echo "WorkStation работает только на macOS." >&2
    exit 1
  fi

  VERSION="$(sw_vers -productVersion)"
  MAJOR="$(echo "$VERSION" | cut -d. -f1)"
  if [ "$MAJOR" -lt 13 ]; then
    echo "Нужна macOS 13 или новее, у вас $VERSION." >&2
    exit 1
  fi

  DIR="${TMPDIR:-/tmp}/workstation-install"
  rm -rf "$DIR"
  mkdir -p "$DIR"

  echo "Скачиваю WorkStation…"
  curl -fL --proto '=https' --tlsv1.2 --progress-bar "$ZIP_URL" -o "$DIR/WorkStation.zip"
  unzip -q "$DIR/WorkStation.zip" -d "$DIR"

  echo "Открываю установщик — нажмите «Установить»."
  open "$DIR/WorkStation/WorkStation.app"
}

main "$@"
