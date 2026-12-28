#!/usr/bin/env python3
import getpass
import json
import os
import sys

strict = "--strict" in sys.argv
default_admin = "" if strict else os.environ.get("USER", "")
default_svc = "" if strict else "vscode"
default_domain = "" if strict else "https://example.com"

default_rules = [] if strict else [
    ("Start", "Mon..Sat", "10:00"),
    ("Stop", "Mon..Thu", "18:00"),
    ("Stop", "Fri..Sat", "17:00"),
]

# Headless / non-GUI CLI fallback
if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
    def ask(label, default=""):
        while True:
            suffix = f" [{default}]" if default else " (required)"
            val = input(f"{label}{suffix}: ").strip() or default
            if val:
                return val
            print("  -> This field is required.")

    admin_user = ask("Desktop/Admin username", default_admin)
    svc_user = ask("Isolated service username", default_svc)
    domain = ask("Tunnel domain label", default_domain)
    token = getpass.getpass("Cloudflare Tunnel Token (optional, hidden - press Enter to skip): ").strip()

    rules = list(default_rules)
    if strict or input("Customize schedule rules? [y/N]: ").strip().lower() == "y":
        rules = []
        while True:
            action = ask("Rule action (Start/Stop)", "Start")
            days = ask("Days (systemd OnCalendar, e.g. Mon..Sat or Mon,Wed,Fri)", "Mon..Sat")
            tm = ask("Time (24h HH:MM, e.g. 10:00)", "10:00")
            rules.append((action.capitalize(), days, tm))
            if input("Add another rule? [y/N]: ").strip().lower() != "y":
                if any(r[0] == "Start" for r in rules) and any(r[0] == "Stop" for r in rules):
                    break
                print("  -> You must define at least one Start rule and one Stop rule.")

    print("RESULT_JSON:" + json.dumps({
        "admin_user": admin_user,
        "svc_user": svc_user,
        "tunnel_domain": domain,
        "tunnel_token": token,
        "rules": [{"action": a, "days": d, "time": t} for a, d, t in rules],
    }))
    sys.exit(0)

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, Gtk

CSS = b"""
window { background-color: #1e2127; }
.card-box { background-color: #282c34; border-radius: 12px; padding: 14px 16px; border: 1px solid #3b4048; }
.section-title { font-weight: 700; font-size: 13px; color: #abb2bf; }
.hint-label { font-size: 11px; color: #8b929e; }
.err-label { color: #e06c75; font-weight: 600; font-size: 12px; }
"""

DAY_PRESETS = ["Mon..Sat", "Mon..Fri", "Mon..Thu", "Fri..Sat", "Sat..Sun", "Mon..Sun", "Mon,Wed,Fri", "Tue,Thu"]

class InstallerWizard(Adw.Application):
    def __init__(self):
        super().__init__(application_id="org.local.VscodeStackInstaller")
        self.rule_rows = []

    def do_activate(self):
        Adw.StyleManager.get_default().set_color_scheme(Adw.ColorScheme.FORCE_DARK)
        provider = Gtk.CssProvider()
        provider.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_display(
            Gdk.Display.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

        self.win = Adw.ApplicationWindow(application=self)
        self.win.set_title("VS Code, Tunnel & PostGIS Stack Installer")
        self.win.set_default_size(680, 620)

        tv = Adw.ToolbarView()
        tv.add_top_bar(Adw.HeaderBar())

        scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER)
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14, margin_top=14, margin_bottom=16, margin_start=16, margin_end=16)

        # Users & Domain Card
        u_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        u_card.add_css_class("card-box")
        uh = Gtk.Label(label="USERS & CLOUDFLARE TUNNEL CONFIGURATION", xalign=0)
        uh.add_css_class("section-title")
        u_card.append(uh)

        u_grid = Gtk.Grid(column_spacing=14, row_spacing=10)
        self.admin_entry = Gtk.Entry(text=default_admin, placeholder_text="e.g. alice", hexpand=True)
        self.svc_entry = Gtk.Entry(text=default_svc, placeholder_text="e.g. vscode", hexpand=True)
        self.dom_entry = Gtk.Entry(text=default_domain, placeholder_text="e.g. https://example.com", hexpand=True)
        self.token_entry = Gtk.PasswordEntry(placeholder_text="Optional: paste Zero Trust tunnel token (or leave blank for config.yml)", hexpand=True, show_peek_icon=True)

        for idx, (lbl_txt, widget) in enumerate([
            ("Desktop / Admin User:", self.admin_entry),
            ("Isolated Service User:", self.svc_entry),
            ("Tunnel Domain Label:", self.dom_entry),
            ("Tunnel Token (Optional):", self.token_entry),
        ]):
            l = Gtk.Label(label=lbl_txt, xalign=0)
            u_grid.attach(l, 0, idx, 1, 1)
            u_grid.attach(widget, 1, idx, 1, 1)
        u_card.append(u_grid)

        hint = Gtk.Label(
            label="If provided, the tunnel token is saved to ~/.cloudflared/tunnel.token (chmod 600) for token-based startup.",
            xalign=0,
            wrap=True
        )
        hint.add_css_class("hint-label")
        u_card.append(hint)
        root.append(u_card)

        # Schedule Rules Card
        s_card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        s_card.add_css_class("card-box")

        s_top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        sh = Gtk.Label(label="AUTOMATED SCHEDULE TIMERS", xalign=0, hexpand=True)
        sh.add_css_class("section-title")
        add_btn = Gtk.Button(label="+ Add Schedule Rule")
        add_btn.add_css_class("suggested-action")
        add_btn.connect("clicked", lambda *_: self.add_rule_row("Start", "Mon..Sat", "10:00"))
        s_top.append(sh)
        s_top.append(add_btn)
        s_card.append(s_top)

        self.rules_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        s_card.append(self.rules_box)

        for act, days, tm in default_rules:
            self.add_rule_row(act, days, tm)
        if not default_rules:
            self.add_rule_row("Start", "", "")
            self.add_rule_row("Stop", "", "")

        root.append(s_card)

        self.err_lbl = Gtk.Label(label="", xalign=0)
        self.err_lbl.add_css_class("err-label")
        root.append(self.err_lbl)

        # Footer Buttons
        btn_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10, halign=Gtk.Align.END)
        cancel_btn = Gtk.Button(label="Cancel")
        cancel_btn.connect("clicked", lambda *_: sys.exit(1))
        install_btn = Gtk.Button(label="Install Stack")
        install_btn.add_css_class("suggested-action")
        install_btn.connect("clicked", self.on_install)
        btn_row.append(cancel_btn)
        btn_row.append(install_btn)
        root.append(btn_row)

        scroll.set_child(root)
        tv.set_content(scroll)
        self.win.set_content(tv)
        self.win.present()

    def add_rule_row(self, action="Start", days="Mon..Sat", time_str="10:00"):
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)

        act_dd = Gtk.DropDown.new_from_strings(["Start", "Stop"])
        act_dd.set_selected(0 if action == "Start" else 1)

        days_entry = Gtk.Entry(text=days, placeholder_text="Days (e.g. Mon..Sat)", hexpand=True)
        preset_dd = Gtk.DropDown.new_from_strings(["Presets..."] + DAY_PRESETS)
        preset_dd.connect("notify::selected", lambda dd, *_: days_entry.set_text(DAY_PRESETS[dd.get_selected() - 1]) if dd.get_selected() > 0 else None)

        time_entry = Gtk.Entry(text=time_str, placeholder_text="HH:MM (24h)", width_chars=9)

        rm_btn = Gtk.Button(icon_name="user-trash-symbolic", tooltip_text="Remove rule")
        rm_btn.add_css_class("destructive-action")

        entry_tuple = (row, act_dd, days_entry, time_entry)
        rm_btn.connect("clicked", lambda *_: self.remove_rule_row(entry_tuple))

        row.append(act_dd)
        row.append(days_entry)
        row.append(preset_dd)
        row.append(time_entry)
        row.append(rm_btn)

        self.rule_rows.append(entry_tuple)
        self.rules_box.append(row)

    def remove_rule_row(self, entry_tuple):
        if len(self.rule_rows) <= 1:
            self.err_lbl.set_text("At least one schedule rule is required.")
            return
        self.rule_rows.remove(entry_tuple)
        self.rules_box.remove(entry_tuple[0])

    def on_install(self, *_):
        admin = self.admin_entry.get_text().strip()
        svc = self.svc_entry.get_text().strip()
        dom = self.dom_entry.get_text().strip()
        tok = self.token_entry.get_text().strip()

        if not admin or not svc or not dom:
            self.err_lbl.set_text("Desktop/Admin User, Isolated Service User, and Tunnel Domain are all required.")
            return

        parsed_rules = []
        for _, act_dd, days_e, time_e in self.rule_rows:
            act = "Start" if act_dd.get_selected() == 0 else "Stop"
            d = days_e.get_text().strip()
            t = time_e.get_text().strip()
            if not d or not t or ":" not in t:
                self.err_lbl.set_text("Every schedule row must have valid Days (e.g. Mon..Sat) and 24h Time (HH:MM).")
                return
            parsed_rules.append({"action": act, "days": d, "time": t})

        if not any(r["action"] == "Start" for r in parsed_rules) or not any(r["action"] == "Stop" for r in parsed_rules):
            self.err_lbl.set_text("Please include at least one Start rule and one Stop rule.")
            return

        print("RESULT_JSON:" + json.dumps({
            "admin_user": admin,
            "svc_user": svc,
            "tunnel_domain": dom,
            "tunnel_token": tok,
            "rules": parsed_rules,
        }))
        self.win.close()

if __name__ == "__main__":
    InstallerWizard().run(None)
