import GObject from 'gi://GObject';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

const SVC_USER = '{{SVC_USER}}';
const TOGGLE_BIN = '{{ADMIN_HOME}}/.local/bin/vscode-tunnel-toggle';

const VscodeStackIndicator = GObject.registerClass(
class VscodeStackIndicator extends PanelMenu.Button {
    _init(extPath) {
        super._init(0.0, 'VS Code & PostGIS Stack Toggle', false);
        this._extPath = extPath;
        this._debounceId = null;
        this._sysSubIds = [];
        this._sessSubId = null;

        this._icon = new St.Icon({
            gicon: Gio.icon_new_for_string(`${this._extPath}/icons/stack-off.png`),
            style_class: 'system-status-icon',
            icon_size: 18
        });
        this.add_child(this._icon);

        this._statusItem = new PopupMenu.PopupMenuItem('Checking services...', {reactive: false});
        this.menu.addMenuItem(this._statusItem);
        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());

        const openItem = new PopupMenu.PopupMenuItem('Open Control Dashboard');
        openItem.connect('activate', () => GLib.spawn_command_line_async(TOGGLE_BIN));
        this.menu.addMenuItem(openItem);

        const startItem = new PopupMenu.PopupMenuItem('Start All Services');
        startItem.connect('activate', () => GLib.spawn_command_line_async(`${TOGGLE_BIN} start`));
        this.menu.addMenuItem(startItem);

        const stopItem = new PopupMenu.PopupMenuItem('Stop All Services');
        stopItem.connect('activate', () => GLib.spawn_command_line_async(`${TOGGLE_BIN} stop`));
        this.menu.addMenuItem(stopItem);

        this._subscribeDbus();
        this._refreshStatus();
    }

    _scheduleRefresh() {
        if (this._debounceId) {
            GLib.source_remove(this._debounceId);
        }
        this._debounceId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 300, () => {
            this._debounceId = null;
            this._refreshStatus();
            return GLib.SOURCE_REMOVE;
        });
    }

    _subscribeDbus() {
        const escapedUser = SVC_USER.replace(/-/g, '_2d');
        const paths = [
            `/org/freedesktop/systemd1/unit/code_2dserver_40${escapedUser}_2eservice`,
            '/org/freedesktop/systemd1/unit/cloudflared_2dvscode_2eservice'
        ];
        for (const path of paths) {
            this._sysSubIds.push(Gio.DBus.system.signal_subscribe(
                'org.freedesktop.systemd1',
                'org.freedesktop.DBus.Properties',
                'PropertiesChanged',
                path,
                null,
                Gio.DBusSignalFlags.NONE,
                () => this._scheduleRefresh()
            ));
        }
        this._sessSubId = Gio.DBus.session.signal_subscribe(
            null,
            'org.local.VscodeControl',
            'Refresh',
            '/org/local/VscodeControl',
            null,
            Gio.DBusSignalFlags.NONE,
            () => this._scheduleRefresh()
        );
    }

    _refreshStatus() {
        const cmd = [
            '/bin/sh', '-c',
            `systemctl is-active --quiet code-server@${SVC_USER}.service && echo 1 || echo 0; ` +
            `systemctl is-active --quiet cloudflared-vscode.service && echo 1 || echo 0; ` +
            `sudo -n systemctl --machine=${SVC_USER}@.host --user is-active --quiet ${SVC_USER}-postgres.service && echo 1 || echo 0`
        ];
        try {
            const proc = Gio.Subprocess.new(cmd, Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE);
            proc.communicate_utf8_async(null, null, (p, res) => {
                try {
                    const [, stdout] = p.communicate_utf8_finish(res);
                    const lines = (stdout || '').trim().split('\n');
                    const cs = lines[0] === '1';
                    const cf = lines[1] === '1';
                    const db = lines[2] === '1';

                    let level = '';
                    let iconFile = 'stack-off.png';
                    if (!cs && !cf && !db) {
                        iconFile = 'stack-off.png';
                        level = 'ALL STOPPED (Offline)';
                    } else if (cf && !cs) {
                        iconFile = 'stack-tunnel-warn.png';
                        level = 'ERROR: Tunnel Open Without code-server';
                    } else if (cs && !db) {
                        iconFile = 'stack-warn.png';
                        level = 'ERROR: code-server Up Without DB';
                    } else if (cs && cf && db) {
                        iconFile = 'stack-ok.png';
                        level = 'FULL REMOTE ACCESS (All 3 Running)';
                    } else {
                        iconFile = 'stack-local.png';
                        level = 'LOCAL / LIMITED ACCESS (Tunnel Closed)';
                    }

                    this._icon.gicon = Gio.icon_new_for_string(`${this._extPath}/icons/${iconFile}`);
                    this._statusItem.label.text =
                        `${level}\n` +
                        `• code-server: ${cs ? 'RUNNING' : 'STOPPED'}\n` +
                        `• cloudflared: ${cf ? 'RUNNING' : 'STOPPED'}\n` +
                        `• PostGIS DB:  ${db ? 'RUNNING' : 'STOPPED'}`;
                } catch (_e) {}
            });
        } catch (_e) {}
    }

    destroy() {
        if (this._debounceId) {
            GLib.source_remove(this._debounceId);
            this._debounceId = null;
        }
        for (const id of this._sysSubIds) {
            Gio.DBus.system.signal_unsubscribe(id);
        }
        this._sysSubIds = [];
        if (this._sessSubId) {
            Gio.DBus.session.signal_unsubscribe(this._sessSubId);
            this._sessSubId = null;
        }
        super.destroy();
    }
});

export default class VscodeStackExtension extends Extension {
    enable() {
        this._indicator = new VscodeStackIndicator(this.path);
        Main.panel.addToStatusArea(this.uuid, this._indicator);
    }

    disable() {
        if (this._indicator) {
            this._indicator.destroy();
            this._indicator = null;
        }
    }
}
