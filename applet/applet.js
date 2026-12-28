const Applet = imports.ui.applet;
const PopupMenu = imports.ui.popupMenu;
const Util = imports.misc.util;
const GLib = imports.gi.GLib;
const Gio = imports.gi.Gio;
const Gtk = imports.gi.Gtk;
const Mainloop = imports.mainloop;

const HOME = GLib.get_home_dir();
const TOGGLE_BIN = HOME + "/.local/bin/{{SVC_USER}}-tunnel-toggle";
const ICON_DIR = HOME + "/.local/share/cinnamon/applets/{{SVC_USER}}-stack@{{ADMIN_USER}}/icons";

const CHECK_CMD = [
    "/bin/sh", "-c",
    "systemctl is-active --quiet code-server@{{SVC_USER}}.service && echo 1 || echo 0; " +
    "systemctl is-active --quiet cloudflared-{{SVC_USER}}.service && echo 1 || echo 0; " +
    "sudo -n systemctl --machine={{SVC_USER}}@.host --user is-active --quiet {{SVC_USER}}-postgres.service && echo 1 || echo 0"
];

class VscodeStackApplet extends Applet.IconApplet {
    constructor(orientation, panelHeight, instanceId) {
        super(orientation, panelHeight, instanceId);
        Gtk.IconTheme.get_default().append_search_path(ICON_DIR);
        this.set_applet_icon_name("stack-off");
        this.set_applet_tooltip("Checking VS Code, Tunnel & PostGIS...");

        this._debounceId = null;
        this._sysSubIds = [];
        this._sessSubId = null;

        this._addMenuItems();
        this._subscribeDbus();
        this._refreshStatus();
    }

    _addMenuItems() {
        let openItem = new PopupMenu.PopupMenuItem("Open Control Dashboard");
        openItem.connect("activate", () => Util.spawn([TOGGLE_BIN]));
        this._applet_context_menu.addMenuItem(openItem);

        this._applet_context_menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());

        let startItem = new PopupMenu.PopupMenuItem("Start All Services");
        startItem.connect("activate", () => Util.spawn([TOGGLE_BIN, "start"]));
        this._applet_context_menu.addMenuItem(startItem);

        let stopItem = new PopupMenu.PopupMenuItem("Stop All Services");
        stopItem.connect("activate", () => Util.spawn([TOGGLE_BIN, "stop"]));
        this._applet_context_menu.addMenuItem(stopItem);
    }

    on_applet_clicked(event) {
        Util.spawn([TOGGLE_BIN]);
    }

    _scheduleRefresh() {
        if (this._debounceId) {
            Mainloop.source_remove(this._debounceId);
        }
        this._debounceId = Mainloop.timeout_add(300, () => {
            this._debounceId = null;
            this._refreshStatus();
            return false;
        });
    }

    _subscribeDbus() {
        let units = [
            "/org/freedesktop/systemd1/unit/code_2dserver_40{{SVC_USER}}_2eservice",
            "/org/freedesktop/systemd1/unit/cloudflared_2d{{SVC_USER}}_2eservice"
        ];
        for (let path of units) {
            let id = Gio.DBus.system.signal_subscribe(
                "org.freedesktop.systemd1",
                "org.freedesktop.DBus.Properties",
                "PropertiesChanged",
                path,
                null,
                Gio.DBusSignalFlags.NONE,
                () => this._scheduleRefresh()
            );
            this._sysSubIds.push(id);
        }

        this._sessSubId = Gio.DBus.session.signal_subscribe(
            null,
            "org.local.VscodeControl",
            "Refresh",
            "/org/local/VscodeControl",
            null,
            Gio.DBusSignalFlags.NONE,
            () => this._scheduleRefresh()
        );
    }

    _refreshStatus() {
        Util.spawn_async(CHECK_CMD, (stdout) => {
            let lines = stdout.trim().split("\n");
            let cs = lines[0] === "1";
            let cf = lines[1] === "1";
            let db = lines[2] === "1";

            let level = "";
            let iconName = "stack-off";
            if (!cs && !cf && !db) {
                iconName = "stack-off";
                level = "ALL STOPPED (Offline)";
            } else if (cf && !cs) {
                iconName = "stack-tunnel-warn";
                level = "ERROR: Tunnel Running Without code-server";
            } else if (cs && !db) {
                iconName = "stack-warn";
                level = "ERROR: code-server Up Without PostGIS DB";
            } else if (cs && cf && db) {
                iconName = "stack-ok";
                level = "FULL REMOTE ACCESS (All 3 Running)";
            } else {
                iconName = "stack-local";
                level = "LOCAL / LIMITED ACCESS (Tunnel Closed)";
            }

            this.set_applet_icon_name(iconName);

            let tip = level + "\n" +
                      "• code-server: " + (cs ? "RUNNING" : "STOPPED") + "\n" +
                      "• cloudflared: " + (cf ? "RUNNING" : "STOPPED") + "\n" +
                      "• PostGIS DB:  " + (db ? "RUNNING" : "STOPPED") + "\n\n" +
                      "Left-click: Open Dashboard | Right-click: Quick Actions";
            this.set_applet_tooltip(tip);
        });
    }

    on_applet_removed_from_panel() {
        if (this._debounceId) {
            Mainloop.source_remove(this._debounceId);
            this._debounceId = null;
        }
        for (let id of this._sysSubIds) {
            Gio.DBus.system.signal_unsubscribe(id);
        }
        this._sysSubIds = [];
        if (this._sessSubId) {
            Gio.DBus.session.signal_unsubscribe(this._sessSubId);
            this._sessSubId = null;
        }
    }
}

function main(metadata, orientation, panelHeight, instanceId) {
    return new VscodeStackApplet(orientation, panelHeight, instanceId);
}
