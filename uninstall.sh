#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo "Run this script as your regular desktop user (it uses sudo when needed)."
  exit 1
fi

ADMIN_USER="$(whoami)"
ADMIN_HOME="$(getent passwd "$ADMIN_USER" | cut -d: -f6)"

SVC_USER=""
if [[ -f /etc/vscode-stack/schedule.json ]]; then
  SVC_USER="$(python3 -c 'import json; print(json.load(open("/etc/vscode-stack/schedule.json")).get("svc_user", ""))' 2>/dev/null || true)"
fi

echo "==> Stopping and disabling systemd timers and services..."
sudo systemctl disable --now \
  code-server-vscode-start.timer \
  cloudflared-vscode-start.timer \
  code-server-vscode-stop.timer \
  cloudflared-vscode-stop.timer \
  vscode-library-boot-check.service \
  cloudflared-vscode.service 2>/dev/null || true

if [[ -n "$SVC_USER" ]]; then
  sudo systemctl disable --now "code-server@${SVC_USER}.service" 2>/dev/null || true
  sudo systemctl --machine="${SVC_USER}@.host" --user stop "${SVC_USER}-postgres.service" 2>/dev/null || true
  sudo rm -rf "/etc/systemd/system/code-server@${SVC_USER}.service.d"
fi

echo "==> Removing system units, boot-check script, and sudoers rule..."
sudo rm -f \
  /etc/systemd/system/code-server-vscode-start.timer \
  /etc/systemd/system/cloudflared-vscode-start.timer \
  /etc/systemd/system/code-server-vscode-stop.timer \
  /etc/systemd/system/cloudflared-vscode-stop.timer \
  /etc/systemd/system/code-server-vscode-start.service \
  /etc/systemd/system/cloudflared-vscode-start.service \
  /etc/systemd/system/code-server-vscode-stop.service \
  /etc/systemd/system/cloudflared-vscode-stop.service \
  /etc/systemd/system/cloudflared-vscode.service \
  /etc/systemd/system/vscode-library-boot-check.service \
  /usr/local/bin/vscode-library-boot-check \
  /etc/sudoers.d/vscode-toggle

sudo rm -rf /etc/vscode-stack
sudo systemctl daemon-reload

echo "==> Removing desktop dashboard, launcher, and panel widgets..."
rm -f \
  "${ADMIN_HOME}/.local/bin/vscode-tunnel-toggle" \
  "${ADMIN_HOME}/.local/share/applications/vscode-tunnel-toggle.desktop"
rm -rf \
  "${ADMIN_HOME}/.local/share/cinnamon/applets/vscode-stack@${ADMIN_USER}" \
  "${ADMIN_HOME}/.local/share/plasma/plasmoids/org.local.vscodestack" \
  "${ADMIN_HOME}/.local/share/gnome-shell/extensions/vscode-stack@local"

echo "==> Cleanup complete."
if [[ -n "$SVC_USER" ]]; then
  echo "Note: Isolated user '${SVC_USER}' and its home directory (/home/${SVC_USER}) were preserved."
  echo "To delete the user and all its data manually, run: sudo userdel -r ${SVC_USER}"
fi
