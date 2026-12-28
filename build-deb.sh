#!/usr/bin/env bash
set -euo pipefail

PKG="remote-code-server-setup"
VER="0.1.0-1"
OUT="${PKG}_${VER}_all.deb"
STAGE="$(mktemp -d)"

mkdir -p "${STAGE}/DEBIAN" \
         "${STAGE}/usr/share/${PKG}" \
         "${STAGE}/usr/bin" \
         "${STAGE}/usr/share/doc/${PKG}"

install -Dm755 install-core.sh "${STAGE}/usr/share/${PKG}/install-core.sh"
install -Dm755 installer-ui.py "${STAGE}/usr/share/${PKG}/installer-ui.py"
install -Dm755 uninstall.sh "${STAGE}/usr/share/${PKG}/uninstall.sh"
cp -a bin applet plasmoid gnome-extension extensions "${STAGE}/usr/share/${PKG}/"
chmod 755 "${STAGE}/usr/share/${PKG}/bin/vscode-tunnel-toggle"

cat << 'WRAPPER' > "${STAGE}/usr/bin/vscode-stack-setup"
#!/usr/bin/env bash
export VSCODE_STACK_SHARE="/usr/share/remote-code-server-setup"
exec /usr/share/remote-code-server-setup/install-core.sh --strict "$@"
WRAPPER
chmod 755 "${STAGE}/usr/bin/vscode-stack-setup"
install -Dm755 uninstall.sh "${STAGE}/usr/bin/vscode-stack-uninstall"

install -Dm644 LICENSE "${STAGE}/usr/share/doc/${PKG}/copyright"
install -Dm644 README.md "${STAGE}/usr/share/doc/${PKG}/README.md"

INSTALLED_KB="$(du -sk "${STAGE}/usr" | cut -f1)"

cat << CTRL > "${STAGE}/DEBIAN/control"
Package: ${PKG}
Version: ${VER}
Section: admin
Priority: optional
Architecture: all
Installed-Size: ${INSTALLED_KB}
Depends: bash, podman, uidmap, slirp4netns, dbus-user-session, python3, python3-gi, gir1.2-gtk-4.0, gir1.2-adw-1, python3-cairo, sudo, curl
Recommends: code-server, cloudflared
Maintainer: mithereal <https://github.com>
Homepage: https://github.com
Description: Isolated code-server, Cloudflare Tunnel & rootless PostGIS stack
 Hardened remote development environment featuring code-server under an
 unprivileged user, rootless Podman PostGIS via systemd Quadlet, Cloudflare
 Tunnel integration, a GTK4/Libadwaita control dashboard, and event-driven
 panel applets for Cinnamon, KDE Plasma, and GNOME.
CTRL

cat << 'POST' > "${STAGE}/DEBIAN/postinst"
#!/bin/sh
set -e

if [ "$1" = "configure" ]; then
  echo "==> To configure your isolated service user, schedule timers, and desktop applet,"
  echo "    run as your normal desktop user (not root):"
  echo ""
  echo "      vscode-stack-setup"
  echo ""
fi

exit 0
POST
chmod 755 "${STAGE}/DEBIAN/postinst"

(cd "${STAGE}" && find usr -type f -exec md5sum {} + > DEBIAN/md5sums)

printf '2.0\n' > "${STAGE}/debian-binary"
tar -C "${STAGE}/DEBIAN" -cJf "${STAGE}/control.tar.xz" .
tar -C "${STAGE}" --owner=0 --group=0 -cJf "${STAGE}/data.tar.xz" usr

rm -f "${OUT}"
ar rcs "${OUT}" "${STAGE}/debian-binary" "${STAGE}/control.tar.xz" "${STAGE}/data.tar.xz"
rm -rf "${STAGE}"

echo "Built Debian package: ${OUT}"
