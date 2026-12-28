import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasma5support as Plasma5Support

PlasmoidItem {
    id: root

    property string svcUser: "{{SVC_USER}}"
    property string toggleBin: "{{ADMIN_HOME}}/.local/bin/vscode-tunnel-toggle"
    property string iconDir: "{{PLASMOID_DIR}}/contents/icons/"
    property string currentIcon: iconDir + "stack-off.png"
    property string statusSummary: "Checking VS Code, Tunnel & PostGIS..."

    Plasmoid.icon: currentIcon
    toolTipMainText: "VS Code, Tunnel & PostGIS Stack"
    toolTipSubText: statusSummary

    Plasma5Support.DataSource {
        id: execSource
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            var stdout = (data["stdout"] || "").trim()
            if (sourceName.indexOf("echo 1 || echo 0") !== -1) {
                var lines = stdout.split("\n")
                var cs = lines[0] === "1"
                var cf = lines[1] === "1"
                var db = lines[2] === "1"

                var level = ""
                var iconFile = "stack-off.png"
                if (!cs && !cf && !db) {
                    iconFile = "stack-off.png"
                    level = "ALL STOPPED (Offline)"
                } else if (cf && !cs) {
                    iconFile = "stack-tunnel-warn.png"
                    level = "ERROR: Tunnel Running Without code-server"
                } else if (cs && !db) {
                    iconFile = "stack-warn.png"
                    level = "ERROR: code-server Up Without PostGIS DB"
                } else if (cs && cf && db) {
                    iconFile = "stack-ok.png"
                    level = "FULL REMOTE ACCESS (All 3 Running)"
                } else {
                    iconFile = "stack-local.png"
                    level = "LOCAL / LIMITED ACCESS (Tunnel Closed)"
                }

                root.currentIcon = root.iconDir + iconFile
                root.statusSummary = level + "\n" +
                    "• code-server: " + (cs ? "RUNNING" : "STOPPED") + "\n" +
                    "• cloudflared: " + (cf ? "RUNNING" : "STOPPED") + "\n" +
                    "• PostGIS DB:  " + (db ? "RUNNING" : "STOPPED")
            }
            disconnectSource(sourceName)
        }
    }

    // Event-driven D-Bus listener (wakes up on systemd unit changes or dashboard signal)
    Plasma5Support.DataSource {
        id: dbusWatcher
        engine: "executable"
        connectedSources: [
            "dbus-monitor --session \"type='signal',interface='org.local.VscodeControl',member='Refresh'\" & " +
            "dbus-monitor --system \"type='signal',sender='org.freedesktop.systemd1',member='PropertiesChanged'\""
        ]
        onNewData: function(sourceName, data) {
            refreshTimer.restart()
        }
    }

    Timer {
        id: refreshTimer
        interval: 300
        repeat: false
        onTriggered: root.refreshStatus()
    }

    function refreshStatus() {
        var cmd = "systemctl is-active --quiet code-server@" + svcUser + ".service && echo 1 || echo 0; " +
                  "systemctl is-active --quiet cloudflared-vscode.service && echo 1 || echo 0; " +
                  "sudo -n systemctl --machine=" + svcUser + "@.host --user is-active --quiet " + svcUser + "-postgres.service && echo 1 || echo 0"
        execSource.connectSource(cmd)
    }

    Component.onCompleted: refreshStatus()

    compactRepresentation: MouseArea {
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        onClicked: function(mouse) {
            execSource.connectSource(root.toggleBin)
        }

        Image {
            anchors.fill: parent
            anchors.margins: 2
            source: root.currentIcon
            fillMode: Image.PreserveAspectFit
            smooth: true
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: "Open Control Dashboard"
            icon.name: "utilities-terminal"
            onTriggered: execSource.connectSource(root.toggleBin)
        },
        PlasmaCore.Action {
            text: "Start All Services"
            icon.name: "media-playback-start"
            onTriggered: execSource.connectSource(root.toggleBin + " start")
        },
        PlasmaCore.Action {
            text: "Stop All Services"
            icon.name: "media-playback-stop"
            onTriggered: execSource.connectSource(root.toggleBin + " stop")
        }
    ]
}
