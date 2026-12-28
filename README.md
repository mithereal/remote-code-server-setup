# Isolated VS Code, Cloudflare Tunnel & PostGIS Stack (Arch Linux — Cinnamon, KDE Plasma & GNOME)

A hardened, scheduled remote development environment for Arch Linux featuring:
- **`code-server`** running under a dedicated unprivileged system user (no `sudo` or `docker` access), bound strictly to `127.0.0.1:8080`.
- **Rootless Podman PostGIS (`16-3.4`)** managed via systemd Quadlet and synchronized with `code-server` lifecycle hooks.
- **Cloudflare Tunnel (`cloudflared`)** jailed under the isolated service user for Zero Trust remote access (supports both `--token-file` and `config.yml`).
- **Interactive GTK4 Installer Wizard (`vscode-stack-setup` / `./install.sh`)**:
  - Prompts for your **Desktop/Admin username**, **Isolated service username**, **Tunnel domain label**, and optional **Cloudflare Tunnel Token** (with a clean CLI fallback over SSH).
  - Lets you build custom start/stop schedules with a **`+ Add Schedule Rule`** button and day presets.
  - Auto-generates `/home/<svc_user>/.config/code-server/config.yaml` with a random initial password on fresh installs.
  - Configures midday boot recovery (`vscode-library-boot-check.service`) so reboots during active schedule windows bring the stack back online.
- **Bundled `CF Logout` Status Bar Extension (`local.cf-logout-0.0.1`)**:
  - Automatically installed and pre-configured with your tunnel domain.
  - **Status Bar Button**: One-click logout from Cloudflare Zero Trust Access (`/cdn-cgi/access/logout`), configurable via `cfLogout.defaultAction` (`cloudflare`, `session`, or `ask`).
  - **Session-Only Logout (`Ctrl+Alt+L`)**: Clears your `code-server` session cookie (`/logout`) while keeping Cloudflare Zero Trust Access active.
  - **Custom Styling**: Includes color presets and an interactive WebView color picker (`Cloudflare: Open Visual Color Picker`).
- **GTK4 / Libadwaita Control Dashboard (`vscode-tunnel-toggle`)**:
  - Clickable status pills to toggle individual services (`code-server`, `cloudflared`, `PostGIS`).
  - Bulk Start/Stop controls, live `systemd` timer switches with 12-hour next-trigger timestamps, and persistent window size memory.
- **Multi-Desktop Event-Driven Panel Integration (Cinnamon, KDE Plasma & GNOME)**:
  - Automatically detects your desktop environment during setup and installs the native widget (`Cinnamon Applet`, `KDE Plasma 6 Plasmoid`, or `GNOME Shell 45+ Extension`) plus a universal `.desktop` app launcher.
  - Subscribes directly to `systemd` and session `D-Bus` signals for instant status updates with 5 custom Cairo icons:
    - **Green IDE (`</>`) + Beacon**: Full remote stack running (`code-server` + `cloudflared` + `PostGIS`)
    - **Blue IDE (`</>`) + Padlock**: Local/limited mode (`code-server` + `PostGIS` running, tunnel closed)
    - **Red Database Cylinder**: `code-server` is running without `PostGIS`
    - **Amber Cloud + `!`**: `cloudflared` tunnel is open without `code-server`
    - **Red IDE (`</>`)**: Stack offline / stopped

## Repository Layout

```text
.
├── PKGBUILD                         # Arch User Repository (AUR) build script
├── .SRCINFO                         # AUR package metadata
├── remote-code-server-setup.install    # Post-install reminder hook
├── install.sh                       # Public interactive installer (all fields required)
├── install-core.sh                  # Core systemd, Quadlet, sudoers & desktop setup engine
├── installer-ui.py                  # GTK4 / Libadwaita configuration wizard (+ CLI fallback)
├── bin/
│   └── vscode-tunnel-toggle         # Python GTK4 control dashboard & CLI
├── applet/
│   ├── applet.js                    # Event-driven D-Bus Cinnamon panel applet
│   └── icons/                       # Custom 24x24 PNG status icons
└── extensions/
    └── local.cf-logout-0.0.1/       # Bundled status bar logout extension for code-server
```

## Installation

### Option 1: Arch User Repository (AUR)

> **Note:** `code-server` is hosted in the AUR rather than Arch's official repositories. AUR helpers like `yay` or `paru` will resolve and build it automatically; if building manually with `makepkg -si`, install `code-server` (or `code-server-bin`) from the AUR first.

1. **Install the package using your preferred AUR helper (e.g., `yay` or `paru`):**
   ```bash
   yay -S remote-code-server-setup
   ```
2. **Run the interactive setup wizard as your normal desktop user (not `root`):**
   ```bash
   vscode-stack-setup
   ```

### Option 2: From Source (Git)

1. **Clone the repository and enter the directory:**
   ```bash
   git clone https://github.com
   cd remote-code-server-setup
   ```
2. **Run the installer as your regular desktop user (not `root`):**
   ```bash
   chmod +x install.sh
   ./install.sh
   ```

### Post-Install Steps

1. In the setup wizard, enter your **Desktop/Admin username**, **Isolated service username** (e.g., `vscode`), **Tunnel domain label** (e.g., `https://example.com`), optional **Cloudflare Tunnel Token**, and add at least one **Start** rule and one **Stop** rule using **`+ Add Schedule Rule`**.
2. Note the auto-generated `code-server` password printed at the end of setup (saved in `/home/<svc_user>/.config/code-server/config.yaml`).
3. If you skipped entering a Cloudflare Tunnel token during setup, place your credentials and config at `/home/<svc_user>/.cloudflared/config.yml`.
4. Right-click your **Cinnamon Panel → Applets**, select **VS Code & PostGIS Stack Toggle**, and click **`+`** to add it to the panel.

## CLI Usage

The control script also supports direct terminal subcommands:
```bash
~/.local/bin/vscode-tunnel-toggle status   # Show live status of all 3 services
~/.local/bin/vscode-tunnel-toggle timers   # Show 12-hour timer schedules
~/.local/bin/vscode-tunnel-toggle start    # Start PostGIS, code-server, and cloudflared
~/.local/bin/vscode-tunnel-toggle stop     # Stop all 3 services cleanly
```

## License

This project is licensed under the [MIT License](LICENSE).
