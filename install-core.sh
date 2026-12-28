#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo "Run this script as your regular desktop user (it uses sudo when needed)."
  exit 1
fi

SCRIPT_DIR="${VSCODE_STACK_SHARE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"

echo "==> Ensuring GTK4 & Python dependencies are installed..."
command -v python3 >/dev/null && python3 -c "import gi, cairo" 2>/dev/null || sudo pacman -S --needed --noconfirm python-gobject gtk4 libadwaita python-cairo

FORCE_OVERWRITE=0
UI_ARGS=()
for arg in "$@"; do
  if [[ "$arg" == "--force" ]]; then
    FORCE_OVERWRITE=1
  else
    UI_ARGS+=("$arg")
  fi
done

if (( FORCE_OVERWRITE == 0 )) && [[ -f /etc/systemd/system/cloudflared-vscode.service || -f /etc/sudoers.d/vscode-toggle ]]; then
  echo "Error: Existing remote-code-server-setup configuration detected in /etc."
  echo "Re-run with --force (e.g. 'vscode-stack-setup --force') to overwrite existing configuration."
  exit 1
fi

RAW_OUT="$(python3 "${SCRIPT_DIR}/installer-ui.py" "${UI_ARGS[@]}")" || { echo "Installation cancelled."; exit 1; }
JSON_LINE="$(grep '^RESULT_JSON:' <<< "$RAW_OUT" | sed 's/^RESULT_JSON://')"
if [[ -z "$JSON_LINE" ]]; then
  echo "No configuration received. Exiting."
  exit 1
fi

ADMIN_USER="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["admin_user"])' "$JSON_LINE")"
SVC_USER="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["svc_user"])' "$JSON_LINE")"
TUNNEL_DOMAIN="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["tunnel_domain"])' "$JSON_LINE")"
TUNNEL_TOKEN="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("tunnel_token", ""))' "$JSON_LINE")"

ADMIN_HOME="$(getent passwd "$ADMIN_USER" | cut -d: -f6 || true)"
if [[ -z "$ADMIN_HOME" ]]; then
  echo "Error: Desktop/Admin user '$ADMIN_USER' does not exist."
  exit 1
fi

if [[ ! "$ADMIN_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || [[ ! "$SVC_USER" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
  echo "Error: Invalid Linux username format."
  exit 1
fi

if [[ "$ADMIN_USER" == "$SVC_USER" ]]; then
  echo "Error: Desktop/Admin user and Isolated Service user must be different accounts for security isolation."
  exit 1
fi

echo "==> Installing stack packages..."
for bin in code-server cloudflared podman; do command -v "$bin" >/dev/null || { sudo pacman -S --needed --noconfirm code-server cloudflared podman; break; }; done

if ! id "$SVC_USER" >/dev/null 2>&1; then
  echo "==> Creating isolated user '$SVC_USER'..."
  sudo useradd -m -s /bin/bash "$SVC_USER"
fi

SVC_UID="$(id -u "$SVC_USER")"
SVC_HOME="$(getent passwd "$SVC_USER" | cut -d: -f6)"

echo "==> Configuring clean subuid/subgid mapping for rootless Podman..."
sudo sed -i "/^${SVC_USER}:/d" /etc/subuid /etc/subgid 2>/dev/null || true
echo "${SVC_USER}:200000:65536" | sudo tee -a /etc/subuid >/dev/null
echo "${SVC_USER}:200000:65536" | sudo tee -a /etc/subgid >/dev/null

sudo loginctl enable-linger "$SVC_USER"
sudo -u "$SVC_USER" -i env XDG_RUNTIME_DIR="/run/user/${SVC_UID}" podman system migrate || true
sudo systemctl --machine="${SVC_USER}@.host" --user mask code-server.service 2>/dev/null || true

echo "==> Creating rootless PostGIS Quadlet..."
sudo -u "$SVC_USER" mkdir -p "${SVC_HOME}/.config/containers/systemd"
sudo tee "${SVC_HOME}/.config/containers/systemd/${SVC_USER}-postgres.container" >/dev/null << UNIT_EOF
[Unit]
Description=Isolated Rootless PostGIS Database (${SVC_USER})

[Container]
Image=docker.io/postgis/postgis:16-3.4
ContainerName=${SVC_USER}-postgres
PublishPort=127.0.0.1:5432:5432
Volume=${SVC_USER}_postgres_data:/var/lib/postgresql/data
Environment=POSTGRES_USER=postgres
Environment=POSTGRES_PASSWORD=postgres
Environment=POSTGRES_DB=app_dev

[Service]
Restart=always

[Install]
WantedBy=default.target
UNIT_EOF
sudo chown -R "${SVC_USER}:${SVC_USER}" "${SVC_HOME}/.config/containers"

echo "==> Configuring systemd drop-ins, custom timers & boot check..."
sudo mkdir -p "/etc/systemd/system/code-server@${SVC_USER}.service.d"
sudo tee "/etc/systemd/system/code-server@${SVC_USER}.service.d/postgres-sync.conf" >/dev/null << UNIT_EOF
[Unit]
Requires=user@${SVC_UID}.service
After=user@${SVC_UID}.service

[Service]
WorkingDirectory=${SVC_HOME}
ExecStartPost=+-/usr/bin/bash -c 'for i in 1 2 3 4 5; do /usr/bin/systemctl --machine=${SVC_USER}@.host --user start ${SVC_USER}-postgres.service && exit 0; sleep 2; done'
ExecStopPost=+-/usr/bin/systemctl --machine=${SVC_USER}@.host --user stop ${SVC_USER}-postgres.service
UNIT_EOF

sudo -u "$SVC_USER" mkdir -p "${SVC_HOME}/.cloudflared"
sudo chmod 0700 "${SVC_HOME}/.cloudflared"

if [[ -n "$TUNNEL_TOKEN" ]]; then
  echo "==> Saving Cloudflare Tunnel token securely to ${SVC_HOME}/.cloudflared/tunnel.token..."
  printf '%s\n' "$TUNNEL_TOKEN" | sudo -u "$SVC_USER" tee "${SVC_HOME}/.cloudflared/tunnel.token" >/dev/null
  sudo chmod 0600 "${SVC_HOME}/.cloudflared/tunnel.token"
  CF_BIN="$(command -v cloudflared || echo /usr/bin/cloudflared)"
  CF_EXEC="${CF_BIN} tunnel --no-autoupdate run --token-file ${SVC_HOME}/.cloudflared/tunnel.token"
else
  CF_BIN="$(command -v cloudflared || echo /usr/bin/cloudflared)"
  CF_EXEC="${CF_BIN} tunnel --config ${SVC_HOME}/.cloudflared/config.yml run"
fi

sudo tee /etc/systemd/system/cloudflared-vscode.service >/dev/null << UNIT_EOF
[Unit]
Description=Cloudflare Tunnel (${SVC_USER})
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${SVC_USER}
Group=${SVC_USER}
WorkingDirectory=${SVC_HOME}
ExecStart=${CF_EXEC}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT_EOF

for ACT in start stop; do
  sudo tee "/etc/systemd/system/code-server-vscode-${ACT}.service" >/dev/null << UNIT_EOF
[Unit]
Description=${ACT^} code-server and PostGIS (${SVC_USER})
[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl ${ACT} code-server@${SVC_USER}.service
UNIT_EOF

  sudo tee "/etc/systemd/system/cloudflared-vscode-${ACT}.service" >/dev/null << UNIT_EOF
[Unit]
Description=${ACT^} Cloudflare Tunnel (${SVC_USER})
[Service]
Type=oneshot
ExecStart=/usr/bin/systemctl ${ACT} cloudflared-vscode.service
UNIT_EOF
done

START_LINES="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print("\n".join(f"OnCalendar={r[\"days\"]} *-*-* {r[\"time\"]}:00" for r in d["rules"] if r["action"]=="Start"))' "$JSON_LINE")"
STOP_LINES="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print("\n".join(f"OnCalendar={r[\"days\"]} *-*-* {r[\"time\"]}:00" for r in d["rules"] if r["action"]=="Stop"))' "$JSON_LINE")"

for PREFIX in code-server-vscode cloudflared-vscode; do
  sudo tee "/etc/systemd/system/${PREFIX}-start.timer" >/dev/null << UNIT_EOF
[Unit]
Description=Start ${PREFIX} (${SVC_USER})
[Timer]
${START_LINES}
Unit=${PREFIX}-start.service
[Install]
WantedBy=timers.target
UNIT_EOF

  sudo tee "/etc/systemd/system/${PREFIX}-stop.timer" >/dev/null << UNIT_EOF
[Unit]
Description=Stop ${PREFIX} (${SVC_USER})
[Timer]
${STOP_LINES}
Unit=${PREFIX}-stop.service
[Install]
WantedBy=timers.target
UNIT_EOF
done

sudo mkdir -p /etc/vscode-stack
printf '%s\n' "$JSON_LINE" | sudo tee /etc/vscode-stack/schedule.json >/dev/null

sudo tee /usr/local/bin/vscode-library-boot-check >/dev/null << BOOT_EOF
#!/usr/bin/env bash
set -u

SHOULD_RUN=\$(python3 - << 'PY_CHK'
import datetime, json

cfg = json.load(open("/etc/vscode-stack/schedule.json"))
now = datetime.datetime.now()
dow_map = {"Mon": 0, "Tue": 1, "Wed": 2, "Thu": 3, "Fri": 4, "Sat": 5, "Sun": 6}

def day_matches(expr, wd):
    for part in expr.split(","):
        part = part.strip()
        if ".." in part:
            a, b = part.split("..", 1)
            ia, ib = dow_map.get(a[:3], -1), dow_map.get(b[:3], -1)
            if ia <= ib and ia <= wd <= ib:
                return True
            if ia > ib and (wd >= ia or wd <= ib):
                return True
        else:
            if dow_map.get(part[:3], -1) == wd:
                return True
    return False

cur_mins = now.hour * 60 + now.minute
starts = []
stops = []
for r in cfg["rules"]:
    if day_matches(r["days"], now.weekday()):
        hh, mm = map(int, r["time"].split(":"))
        m = hh * 60 + mm
        (starts if r["action"] == "Start" else stops).append(m)

active_window = False
for s in starts:
    later_stops = [e for e in stops if e > s]
    end_mins = min(later_stops) if later_stops else 1440
    if s <= cur_mins < end_mins:
        active_window = True
        break

print("1" if active_window else "0")
PY_CHK
)

if [[ "\$SHOULD_RUN" == "1" ]]; then
  for i in 1 2 3 4 5; do
    /usr/bin/systemctl --machine=${SVC_USER}@.host --user start ${SVC_USER}-postgres.service && break
    sleep 2
  done
  /usr/bin/systemctl start code-server@${SVC_USER}.service cloudflared-vscode.service
fi
BOOT_EOF
sudo chmod +x /usr/local/bin/vscode-library-boot-check

sudo tee /etc/systemd/system/vscode-library-boot-check.service >/dev/null << UNIT_EOF
[Unit]
Description=Auto-start stack if booting during scheduled hours
After=network-online.target systemd-user-sessions.service user@${SVC_UID}.service
Requires=user@${SVC_UID}.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStartPre=/usr/bin/sleep 4
ExecStart=/usr/local/bin/vscode-library-boot-check

[Install]
WantedBy=multi-user.target
UNIT_EOF

sudo systemctl daemon-reload
sudo systemctl disable cloudflared-vscode.service "code-server@${SVC_USER}.service" 2>/dev/null || true
sudo systemctl enable --now \
  code-server-vscode-start.timer \
  cloudflared-vscode-start.timer \
  code-server-vscode-stop.timer \
  cloudflared-vscode-stop.timer
sudo systemctl enable vscode-library-boot-check.service

echo "==> Configuring passwordless sudoers rules..."
TMP_SUDO="$(mktemp)"
cat << SUDO_EOF > "$TMP_SUDO"
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl start code-server@${SVC_USER}.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop code-server@${SVC_USER}.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl reset-failed code-server@${SVC_USER}.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl start cloudflared-vscode.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop cloudflared-vscode.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl --machine=${SVC_USER}@.host --user is-active --quiet ${SVC_USER}-postgres.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl --machine=${SVC_USER}@.host --user start ${SVC_USER}-postgres.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl --machine=${SVC_USER}@.host --user stop ${SVC_USER}-postgres.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl --machine=${SVC_USER}@.host --user reset-failed ${SVC_USER}-postgres.service
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl enable --now code-server-vscode-start.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl disable --now code-server-vscode-start.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl enable --now cloudflared-vscode-start.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl disable --now cloudflared-vscode-start.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl enable --now code-server-vscode-stop.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl disable --now code-server-vscode-stop.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl enable --now cloudflared-vscode-stop.timer
${ADMIN_USER} ALL=(ALL) NOPASSWD: /usr/bin/systemctl disable --now cloudflared-vscode-stop.timer
SUDO_EOF
sudo visudo -c -f "$TMP_SUDO"
sudo install -m 0440 -o root -g root "$TMP_SUDO" /etc/sudoers.d/vscode-toggle
rm -f "$TMP_SUDO"

echo "==> Installing GTK4 Control Dashboard & Universal App Launcher..."
ICON_SHARE="${ADMIN_HOME}/.local/share/icons/hicolor/24x24/apps"
APP_DIR="${ADMIN_HOME}/.local/share/applications"
mkdir -p "${ADMIN_HOME}/.local/bin" "${ICON_SHARE}" "${APP_DIR}"

sed -e "s|{{ADMIN_USER}}|${ADMIN_USER}|g" \
    -e "s|{{SVC_USER}}|${SVC_USER}|g" \
    -e "s|{{TUNNEL_DOMAIN}}|${TUNNEL_DOMAIN}|g" \
    "${SCRIPT_DIR}/bin/vscode-tunnel-toggle" > "${ADMIN_HOME}/.local/bin/vscode-tunnel-toggle"
chmod +x "${ADMIN_HOME}/.local/bin/vscode-tunnel-toggle"

cp -a "${SCRIPT_DIR}/applet/icons/"*.png "${ICON_SHARE}/"

cat << DESK_EOF > "${APP_DIR}/vscode-tunnel-toggle.desktop"
[Desktop Entry]
Type=Application
Name=VS Code, Tunnel & PostGIS Control
Comment=Manage isolated code-server, Cloudflare Tunnel, and PostGIS services
Exec=${ADMIN_HOME}/.local/bin/vscode-tunnel-toggle
Icon=${ICON_SHARE}/stack-ok.png
Terminal=false
Categories=Development;System;
DESK_EOF

DE_RAW="${XDG_CURRENT_DESKTOP:-}"
INSTALLED_WIDGET="None (use Application Menu: VS Code, Tunnel & PostGIS Control)"

if [[ "${DE_RAW,,}" == *cinnamon* ]] || command -v cinnamon >/dev/null 2>&1; then
  echo "==> Detected Cinnamon desktop: installing Cinnamon panel applet..."
  APPLET_DIR="${ADMIN_HOME}/.local/share/cinnamon/applets/vscode-stack@${ADMIN_USER}"
  mkdir -p "${APPLET_DIR}/icons"
  sed -e "s|{{ADMIN_USER}}|${ADMIN_USER}|g" \
      -e "s|{{SVC_USER}}|${SVC_USER}|g" \
      "${SCRIPT_DIR}/applet/applet.js" > "${APPLET_DIR}/applet.js"
  cp -a "${SCRIPT_DIR}/applet/icons/"*.png "${APPLET_DIR}/icons/"
  cat << META_EOF > "${APPLET_DIR}/metadata.json"
{
  "uuid": "vscode-stack@${ADMIN_USER}",
  "name": "VS Code & PostGIS Stack Toggle",
  "description": "Event-driven status icons for code-server, Cloudflare Tunnel, and PostGIS.",
  "max-instances": 1
}
META_EOF
  INSTALLED_WIDGET="Cinnamon Applet (Right-click Panel -> Applets -> VS Code & PostGIS Stack Toggle)"
fi

if [[ "${DE_RAW,,}" == *kde* || "${DE_RAW,,}" == *plasma* ]] || command -v plasmashell >/dev/null 2>&1; then
  echo "==> Detected KDE Plasma desktop: installing Plasma widget (Plasmoid)..."
  PLASMOID_DIR="${ADMIN_HOME}/.local/share/plasma/plasmoids/org.local.vscodestack"
  mkdir -p "${PLASMOID_DIR}/contents/ui" "${PLASMOID_DIR}/contents/icons"
  cp -a "${SCRIPT_DIR}/plasmoid/metadata.json" "${PLASMOID_DIR}/"
  cp -a "${SCRIPT_DIR}/applet/icons/"*.png "${PLASMOID_DIR}/contents/icons/"
  sed -e "s|{{SVC_USER}}|${SVC_USER}|g" \
      -e "s|{{ADMIN_HOME}}|${ADMIN_HOME}|g" \
      -e "s|{{PLASMOID_DIR}}|${PLASMOID_DIR}|g" \
      "${SCRIPT_DIR}/plasmoid/contents/ui/main.qml" > "${PLASMOID_DIR}/contents/ui/main.qml"
  INSTALLED_WIDGET="KDE Plasma Widget (Right-click Panel -> Add Widgets -> VS Code & PostGIS Stack Toggle)"
fi

if [[ "${DE_RAW,,}" == *gnome* ]] || command -v gnome-shell >/dev/null 2>&1; then
  echo "==> Detected GNOME desktop: installing GNOME Shell extension..."
  GNOME_EXT_DIR="${ADMIN_HOME}/.local/share/gnome-shell/extensions/vscode-stack@local"
  mkdir -p "${GNOME_EXT_DIR}/icons"
  cp -a "${SCRIPT_DIR}/gnome-extension/metadata.json" "${GNOME_EXT_DIR}/"
  cp -a "${SCRIPT_DIR}/applet/icons/"*.png "${GNOME_EXT_DIR}/icons/"
  sed -e "s|{{SVC_USER}}|${SVC_USER}|g" \
      -e "s|{{ADMIN_HOME}}|${ADMIN_HOME}|g" \
      "${SCRIPT_DIR}/gnome-extension/extension.js" > "${GNOME_EXT_DIR}/extension.js"
  gnome-extensions enable vscode-stack@local 2>/dev/null || true
  INSTALLED_WIDGET="GNOME Shell Extension (vscode-stack@local - reload GNOME Shell or re-login to activate)"
fi

echo "==> Configuring code-server config.yaml (127.0.0.1:8080 + password auth)..."
CS_CFG_DIR="${SVC_HOME}/.config/code-server"
CS_CFG_FILE="${CS_CFG_DIR}/config.yaml"
GENERATED_PW=""
sudo -u "$SVC_USER" mkdir -p "$CS_CFG_DIR"
sudo chmod 0700 "$CS_CFG_DIR"

if [[ ! -f "$CS_CFG_FILE" ]]; then
  GENERATED_PW="$(python3 -c 'import secrets; print(secrets.token_urlsafe(18))')"
  sudo -u "$SVC_USER" tee "$CS_CFG_FILE" >/dev/null << CS_EOF
bind-addr: 127.0.0.1:8080
auth: password
password: ${GENERATED_PW}
cert: false
CS_EOF
  sudo chmod 0600 "$CS_CFG_FILE"
fi

echo "==> Installation complete!"
if [[ -n "$GENERATED_PW" ]]; then
  echo "    Generated initial code-server password (saved in ${CS_CFG_FILE}):"
  echo "    Password: ${GENERATED_PW}"
fi
