# Isolated VS Code, Cloudflare Tunnel & PostGIS Stack (Arch, Ubuntu & Debian)

A hardened, scheduled remote development environment for Arch Linux, Ubuntu, Debian, and Linux Mint featuring:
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

## Repository Layout

```text
.
├── PKGBUILD                         # Arch User Repository (AUR) build script
├── .SRCINFO                         # AUR package metadata
├── remote-code-server-setup.install # AUR post-install reminder hook
├── install.sh                       # Public interactive installer (all fields required)
├── install-core.sh                  # Cross-distro systemd, Quadlet, sudoers & desktop setup engine
├── installer-ui.py                  # GTK4 / Libadwaita configuration wizard (+ CLI fallback)
├── uninstall.sh                     # Clean system uninstaller (vscode-stack-uninstall)
├── bin/
│   └── vscode-tunnel-toggle         # Python GTK4 control dashboard & CLI
├── applet/                          # Event-driven D-Bus Cinnamon panel applet + icons
├── plasmoid/                        # KDE Plasma 6 QML widget
├── gnome-extension/                 # GNOME Shell 45+ top-bar extension
└── extensions/
    └── local.cf-logout-0.0.1/       # Bundled status bar logout extension for code-server
```

## Installation

### Option 1: Arch Linux (AUR)

> **Note:** `code-server` is hosted in the AUR rather than Arch's official repositories. AUR helpers like `yay` or `paru` will resolve and build it automatically; if building manually with `makepkg -si`, install `code-server` (or `code-server-bin`) from the AUR first.

1. **Install via your preferred AUR helper (`yay` or `paru`):**
   ```bash
   yay -S remote-code-server-setup
   ```
2. **Run the interactive setup wizard as your normal desktop user (not `root`):**
   ```bash
   vscode-stack-setup
   ```

### Option 2: Ubuntu (Launchpad PPA)

1. **Add the official PPA and install the package:**
   ```bash
   sudo add-apt-repository ppa:mithereal/remote-code-server-setup
   sudo apt update
   sudo apt install remote-code-server-setup
   ```
2. **Run the interactive setup wizard as your normal desktop user (not `root`):**
   ```bash
   vscode-stack-setup
   ```

### Option 3: Debian / Linux Mint (`.deb` Release)

1. **Download and install the `.deb` package from GitHub Releases:**
   ```bash
   curl -fLO "https://github.commithereal/remote-code-server-setup/releases/download/v0.1.0-debian/remote-code-server-setup_0.1.0-1_all.deb" && \
   sudo apt install ./remote-code-server-setup_0.1.0-1_all.deb && \
   rm -f remote-code-server-setup_0.1.0-1_all.deb
   ```
2. **Run the interactive setup wizard as your normal desktop user (not `root`):**
   ```bash
   vscode-stack-setup
   ```

### Option 4: From Source (Git)

1. **Clone the repository and enter the directory:**
   ```bash
   git clone https://github.commithereal/remote-code-server-setup.git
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
4. Enable your desktop widget:
   - **Cinnamon:** Right-click Panel → **Applets** → add **VS Code & PostGIS Stack Toggle**.
   - **KDE Plasma:** Right-click Panel → **Add Widgets** → add **VS Code & PostGIS Stack Toggle**.
   - **GNOME:** Reload GNOME Shell (or log out/in) to activate `vscode-stack@local`.

## CLI Usage & Uninstalling

The control script also supports direct terminal subcommands:
```bash
~/.local/bin/vscode-tunnel-toggle status   # Show live status of all 3 services
~/.local/bin/vscode-tunnel-toggle timers   # Show 12-hour timer schedules
~/.local/bin/vscode-tunnel-toggle start    # Start PostGIS, code-server, and cloudflared
~/.local/bin/vscode-tunnel-toggle stop     # Stop all 3 services cleanly
```

To cleanly remove all system units, timers, sudoers rules, and desktop widgets without deleting your isolated user's project data:
```bash
vscode-stack-uninstall   # or ./uninstall.sh from source
```

## License

This project is licensed under the [MIT License](LICENSE).
