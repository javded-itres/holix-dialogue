#!/bin/bash
# Builds a .deb. Installing it adds Holix Desktop to the application menu.
# On Debian or Ubuntu: sudo apt install ./dist/holix-desktop_1.0.0_all.deb
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
version="1.0.0"
name="holix-desktop"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
pkg="$stage/${name}_${version}_all"

mkdir -p "$pkg/DEBIAN" \
  "$pkg/usr/bin" \
  "$pkg/usr/share/holix-desktop" \
  "$pkg/usr/lib/holix-desktop" \
  "$pkg/usr/share/applications" \
  "$pkg/usr/share/icons/hicolor/256x256/apps"
python3 "$root/packaging/fetch_holix_binary.py" "$pkg/usr/lib/holix-desktop/holix"

cp "$root/web/server.py" "$root/web/page.html" "$pkg/usr/share/holix-desktop/"
install -m 0755 "$root/packaging/linux/holix-desktop.sh" "$pkg/usr/bin/holix-desktop"
sed "s|^Exec=holix-desktop|Exec=/usr/bin/holix-desktop|" \
  "$root/packaging/linux/holix-desktop.desktop" \
  > "$pkg/usr/share/applications/holix-desktop.desktop"
if [[ -f "$root/brand/icon-1024.png" ]]; then
  cp "$root/brand/icon-1024.png" "$pkg/usr/share/icons/hicolor/256x256/apps/holix-desktop.png" || true
fi

cat > "$pkg/DEBIAN/control" <<EOF
Package: $name
Version: $version
Section: net
Priority: optional
Architecture: all
Depends: python3
Maintainer: Holix <support@holix.ai>
Description: Holix Desktop
 Живой диалог Holix. Открывается из меню приложений.
EOF

mkdir -p "$root/dist"
deb="$root/dist/${name}_${version}_all.deb"
if command -v dpkg-deb >/dev/null 2>&1; then
  dpkg-deb --root-owner-group --build "$pkg" "$deb"
else
  echo "dpkg-deb не найден. Пакет собран в $pkg, установите dpkg и повторите." >&2
  exit 1
fi
echo "Готово: $deb"
