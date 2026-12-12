import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "config"
import "components"

Item {
    id: root

    property bool wifiOn: true
    property bool airplaneOn: false
    property bool hotspotOn: false
    property string activeSsid: ""
    property string activeBand: "5 GHz"
    property int signalPct: 0
    property string localIp: "—"
    property string gatewayIp: "—"
    property string savedPassword: ""
    property bool revealPassword: false
    property string dnsPreset: "auto"
    property string pingMs: "—"
    property string viewMode: "networks"
    property string filterMode: "all"
    property var networks: []
    property var filteredNetworks: []

    property bool pwdPromptOpen: false
    property string pwdTargetSsid: ""
    property string pwdInput: ""

    property bool hiddenOpen: false
    property string hiddenSsid: ""
    property string hiddenPwd: ""
    property double lastInputMs: 0

    function markInput() {
        root.lastInputMs = Date.now()
    }

    function applyFilter() {
        var out = []
        for (var i = 0; i < root.networks.length; i++) {
            var n = root.networks[i]
            if (root.filterMode === "5g" && n.freq < 4900) continue
            if (root.filterMode === "24g" && n.freq >= 4900) continue
            out.push(n)
        }
        root.filteredNetworks = out
    }

    Process {
        id: nmRunner
        running: false
        onExited: refreshAll()
    }

    Process {
        id: radioReader
        command: [
            "sh", "-c",
            "export LC_ALL=C; " +
            "W=$(nmcli radio wifi 2>/dev/null | tr -d '\\n'); " +
            "H=$(nmcli -t -f NAME connection show --active 2>/dev/null | grep -E '^(MINATO-Hotspot|Hotspot)$' | head -n1); " +
            "AIR=0; if [ \"$W\" = \"disabled\" ] && rfkill list wifi 2>/dev/null | grep -qi 'Soft blocked: yes'; then AIR=1; fi; " +
            "echo \"$W|$H|$AIR\""
        ]
        running: false
        stdout: SplitParser {
            onRead: (line) => {
                if ((Date.now() - root.lastInputMs) <= 1800) return
                var parts = line.trim().split("|")
                root.wifiOn = (parts[0] === "enabled" || parts[0] === "activado")
                root.hotspotOn = (parts.length > 1 && parts[1].length > 0)
                if (parts.length > 2) root.airplaneOn = (parts[2] === "1")
            }
        }
    }

    Process {
        id: wifiScanner
        command: [
            "sh", "-c",
            "export LC_ALL=C; nmcli -t -f IN-USE,SSID,SIGNAL,FREQ,SECURITY device wifi list --rescan no 2>/dev/null | head -n 16"
        ]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                var lines = text.trim().split("\n")
                var parsed = []
                var foundActive = ""
                var foundSig = 0
                var foundBand = "5 GHz"

                for (var i = 0; i < lines.length; i++) {
                    var row = lines[i].trim()
                    if (!row) continue
                    var parts = row.split(":")
                    if (parts.length < 4) continue
                    var inUse = (parts[0] === "*")
                    var ssid = parts[1]
                    if (!ssid) continue
                    var sig = parseInt(parts[2]) || 0
                    var freq = parseInt(parts[3]) || 2412
                    var sec = parts.slice(4).join(":")
                    var band = freq >= 4900 ? "5 GHz" : "2.4 GHz"
                    if (inUse) {
                        foundActive = ssid
                        foundSig = sig
                        foundBand = band
                    }
                    parsed.push({
                        ssid: ssid,
                        signal: sig,
                        freq: freq,
                        band: band,
                        secured: (sec && sec !== "--"),
                        inuse: inUse
                    })
                }
                root.networks = parsed
                root.applyFilter()
                root.activeSsid = foundActive
                root.signalPct = foundSig
                root.activeBand = foundBand
                if (foundActive.length > 0) {
                    if (!detailsReader.running) detailsReader.running = true
                    if (!passwordReader.running) passwordReader.running = true
                }
            }
        }
    }

    Process {
        id: detailsReader
        command: [
            "sh", "-c",
            "export LC_ALL=C; " +
            "DEV=$(nmcli -t -f DEVICE,TYPE,STATE device | grep ':wifi:connected' | cut -d: -f1 | head -n1); " +
            "if [ -n \"$DEV\" ]; then echo \"$(nmcli -g IP4.ADDRESS device show \"$DEV\" | head -n1)|$(nmcli -g IP4.GATEWAY device show \"$DEV\" | head -n1)\"; fi"
        ]
        running: false
        stdout: SplitParser {
            onRead: (line) => {
                var parts = line.trim().split("|")
                if (parts[0]) root.localIp = parts[0].split("/")[0]
                if (parts[1]) root.gatewayIp = parts[1]
            }
        }
    }

    Process {
        id: passwordReader
        command: [
            "sh", "-c",
            "export LC_ALL=C; " +
            "if [ -n \"" + root.activeSsid.replace(/"/g, "") + "\" ]; then " +
            "nmcli -s -g 802-11-wireless-security.psk connection show \"" + root.activeSsid.replace(/"/g, "") + "\" 2>/dev/null; fi"
        ]
        running: false
        stdout: SplitParser {
            onRead: (line) => {
                root.savedPassword = line.trim()
            }
        }
    }

    Process {
        id: pingRunner
        command: [
            "sh", "-c",
            "export LC_ALL=C; ping -c 1 -W 2 1.1.1.1 2>/dev/null | sed -n 's/.*time=\\([0-9.]*\\) ms.*/\\1 ms/p'"
        ]
        running: false
        stdout: SplitParser {
            onRead: (line) => {
                if (line.trim().length > 0) root.pingMs = line.trim()
            }
        }
    }

    Timer {
        interval: 4000
        running: root.visible
        repeat: true
        triggeredOnStart: true
        onTriggered: refreshAll()
    }

    function refreshAll() {
        if (!radioReader.running) radioReader.running = true
        if (!wifiScanner.running) wifiScanner.running = true
    }

    function rescanWifi() {
        nmRunner.command = ["sh", "-c", "export LC_ALL=C; nmcli device wifi rescan 2>/dev/null || true"]
        nmRunner.running = true
    }

    function toggleWifi() {
        root.markInput()
        root.wifiOn = !root.wifiOn
        if (root.wifiOn) root.airplaneOn = false
        var target = root.wifiOn ? "on" : "off"
        Quickshell.execDetached([
            "sh", "-c",
            "export LC_ALL=C; " +
            (root.wifiOn ? "rfkill unblock wifi 2>/dev/null || true; " : "") +
            "nmcli radio wifi " + target
        ])
    }

    function toggleAirplane() {
        root.markInput()
        root.airplaneOn = !root.airplaneOn
        if (root.airplaneOn) {
            root.wifiOn = false
            Quickshell.execDetached(["sh", "-c", "export LC_ALL=C; rfkill block all 2>/dev/null || true; nmcli radio all off 2>/dev/null || true; bluetoothctl power off 2>/dev/null || true"])
        } else {
            root.wifiOn = true
            Quickshell.execDetached(["sh", "-c", "export LC_ALL=C; rfkill unblock all 2>/dev/null || true; nmcli radio all on 2>/dev/null || true"])
        }
    }

    function connectTo(ssid, pwd, isHidden) {
        var cmd = ["nmcli", "device", "wifi", "connect", ssid]
        if (pwd && pwd.length > 0) {
            cmd.push("password")
            cmd.push(pwd)
        }
        if (isHidden) {
            cmd.push("hidden")
            cmd.push("yes")
        }
        nmRunner.command = cmd
        nmRunner.running = true
    }

    function forgetNetwork(ssid) {
        if (!ssid) return
        nmRunner.command = ["nmcli", "connection", "delete", ssid]
        nmRunner.running = true
    }

    function setDns(preset) {
        root.dnsPreset = preset
        if (!root.activeSsid) return
        var safeSsid = root.activeSsid.replace(/"/g, "")
        if (preset === "auto") {
            nmRunner.command = ["sh", "-c", "export LC_ALL=C; nmcli connection modify \"" + safeSsid + "\" ipv4.ignore-auto-dns no ipv4.dns \"\" && nmcli connection up \"" + safeSsid + "\""]
        } else {
            var dns = preset === "cloudflare" ? "1.1.1.1 1.0.0.1" : "8.8.8.8 8.8.4.4"
            nmRunner.command = ["sh", "-c", "export LC_ALL=C; nmcli connection modify \"" + safeSsid + "\" ipv4.ignore-auto-dns yes ipv4.dns \"" + dns + "\" && nmcli connection up \"" + safeSsid + "\""]
        }
        nmRunner.running = true
    }

    function toggleHotspot() {
        root.markInput()
        root.hotspotOn = !root.hotspotOn
        if (root.hotspotOn) {
            nmRunner.command = [
                "sh", "-c",
                "export LC_ALL=C; " +
                "IFACE=$(nmcli -t -f DEVICE,TYPE device | awk -F: '$2==\"wifi\"{print $1; exit}'); " +
                "nmcli device wifi hotspot ifname \"$IFACE\" con-name MINATO-Hotspot ssid MINATO-Hotspot password minato2026 && " +
                "notify-send 'MINATO Zona Wi-Fi' 'Activa: MINATO-Hotspot (clave: minato2026)'"
            ]
        } else {
            nmRunner.command = [
                "sh", "-c",
                "export LC_ALL=C; nmcli connection down MINATO-Hotspot 2>/dev/null || nmcli connection down Hotspot 2>/dev/null || true"
            ]
        }
        nmRunner.running = true
    }

    function copySavedPassword() {
        if (!root.savedPassword) return
        Quickshell.execDetached([
            "sh", "-c",
            "printf '%s' '" + root.savedPassword.replace(/'/g, "'\\''") + "' | (wl-copy 2>/dev/null || xclip -selection clipboard 2>/dev/null || true)"
        ])
    }

    Rectangle {
        anchors.fill: parent
        radius: 16
        clip: true
        color: "#0C071E"
        border.width: 1
        border.color: Qt.rgba(Theme.cyan.r, Theme.cyan.g, Theme.cyan.b, 0.72)

        Image {
            anchors.fill: parent
            source: "wifi.png"
            fillMode: Image.PreserveAspectCrop
            opacity: 0.26
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0.0, 0.26, 0.36, 0.45) }
                GradientStop { position: 0.5; color: Qt.rgba(0.05, 0.03, 0.14, 0.72) }
                GradientStop { position: 1.0; color: Qt.rgba(0.20, 0.06, 0.34, 0.74) }
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            // Left Status & Telemetry Panel
            GlassPanel {
                Layout.preferredWidth: 236
                Layout.fillHeight: true
                cornerRadius: 18
                surfaceOpacity: 0.78
                borderAccent: Theme.cyan

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 9

                    RowLayout {
                        Layout.fillWidth: true
                        IconImage { source: Quickshell.iconPath(root.wifiOn ? "network-wireless" : "network-wireless-disconnected"); implicitSize: 18 }
                        Text { text: "Interruptor Wi-Fi"; color: Theme.textPrimary; font.pixelSize: 12; font.bold: true }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            width: 42; height: 22; radius: 11
                            color: root.wifiOn ? "#00E5FF" : "#2B244A"
                            border.width: 1; border.color: root.wifiOn ? "#FFFFFF" : "#554D7A"
                            Rectangle {
                                width: 16; height: 16; radius: 8
                                anchors.verticalCenter: parent.verticalCenter
                                x: root.wifiOn ? 22 : 3
                                color: "#FFFFFF"
                                Behavior on x { NumberAnimation { duration: 140 } }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleWifi() }
                        }
                    }

                    // Center Emblem matching Web Preview
                    Column {
                        Layout.alignment: Qt.AlignHCenter
                        spacing: 4
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 62; height: 62; radius: 31
                            color: Qt.rgba(0, 0.9, 1, 0.14)
                            border.width: 2
                            border.color: root.activeSsid.length > 0 ? Theme.cyan : Theme.textMuted
                            IconImage {
                                anchors.centerIn: parent
                                source: Quickshell.iconPath(root.wifiOn ? "network-wireless" : "network-wireless-disconnected")
                                implicitSize: 28
                            }
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.activeSsid.length > 0 ? root.activeSsid : (root.wifiOn ? "Sin conexión" : "Wi-Fi apagado")
                            color: Theme.textPrimary
                            font.pixelSize: 14
                            font.bold: true
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.activeSsid.length > 0 ? (root.signalPct + "% · " + root.activeBand) : "Realtek RTL8821CE"
                            color: root.activeSsid.length > 0 ? Theme.emerald : Theme.textMuted
                            font.pixelSize: 11
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 30; implicitHeight: 30; radius: 8
                            color: Theme.bgElevated
                            border.width: 1; border.color: Theme.violet
                            Text { anchors.centerIn: parent; text: "Desconectar"; color: Theme.textPrimary; font.pixelSize: 11 }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: if (root.activeSsid) { Quickshell.execDetached(["nmcli", "connection", "down", root.activeSsid]) }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 30; implicitHeight: 30; radius: 8
                            color: Qt.rgba(Theme.cyan.r, Theme.cyan.g, Theme.cyan.b, 0.16)
                            border.width: 1; border.color: Theme.cyan
                            Text { anchors.centerIn: parent; text: "Ver clave"; color: Theme.textPrimary; font.pixelSize: 11; font.bold: true }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    passwordReader.running = true
                                    root.viewMode = "vault"
                                }
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    GlassPanel {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 92
                        implicitHeight: 92
                        cornerRadius: 12
                        surfaceOpacity: 0.78
                        borderAccent: Theme.violet
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 9
                            spacing: 4
                            Text { text: "IP: " + root.localIp; color: Theme.textPrimary; font.pixelSize: 11 }
                            Text { text: "Puerta: " + root.gatewayIp; color: Theme.textSecondary; font.pixelSize: 11 }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Ping: " + root.pingMs; color: Theme.emerald; font.pixelSize: 11; font.bold: true }
                                Item { Layout.fillWidth: true }
                                Rectangle {
                                    width: 48; height: 22; radius: 6
                                    color: Theme.bgElevated; border.width: 1; border.color: Theme.cyan
                                    Text { anchors.centerIn: parent; text: "Medir"; color: Theme.cyan; font.pixelSize: 10; font.bold: true }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: pingRunner.running = true }
                                }
                            }
                        }
                    }
                }
            }

            // Right Column: Networks / Vault + Bottom Controls
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10

                GlassPanel {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 300
                    cornerRadius: 18
                    surfaceOpacity: 0.78
                    borderAccent: Theme.violet

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Repeater {
                                model: [
                                    { id: "networks", label: "Redes" },
                                    { id: "vault", label: "Claves y DNS" }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    Layout.preferredWidth: 108; Layout.preferredHeight: 28; implicitWidth: 108; implicitHeight: 28; radius: 8
                                    color: root.viewMode === modelData.id ? Theme.bgElevated : "transparent"
                                    border.width: root.viewMode === modelData.id ? 1 : 0
                                    border.color: Theme.cyan
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: root.viewMode === modelData.id ? Theme.cyan : Theme.textSecondary
                                        font.pixelSize: 11; font.bold: true
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.viewMode = modelData.id }
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                Layout.preferredWidth: 74; Layout.preferredHeight: 28; implicitWidth: 74; implicitHeight: 28; radius: 8
                                color: Theme.bgElevated; border.width: 1; border.color: Theme.violet
                                Text { anchors.centerIn: parent; text: "+ Oculta"; color: Theme.textPrimary; font.pixelSize: 11 }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.hiddenOpen = true }
                            }

                            Rectangle {
                                Layout.preferredWidth: 84; Layout.preferredHeight: 28; implicitWidth: 84; implicitHeight: 28; radius: 8
                                color: Theme.bgElevated; border.width: 1; border.color: Theme.cyan
                                Text { anchors.centerIn: parent; text: "Actualizar"; color: Theme.textPrimary; font.pixelSize: 11 }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.rescanWifi() }
                            }
                        }

                        // Filter Chips matching Web Preview
                        RowLayout {
                            visible: root.viewMode === "networks" && !root.pwdPromptOpen && !root.hiddenOpen
                            Layout.fillWidth: true
                            spacing: 6
                            Repeater {
                                model: [
                                    { id: "all", label: "Todas" },
                                    { id: "5g", label: "5 GHz" },
                                    { id: "24g", label: "2.4 GHz" }
                                ]
                                delegate: Rectangle {
                                    required property var modelData
                                    Layout.preferredWidth: 68; Layout.preferredHeight: 24; implicitWidth: 68; implicitHeight: 24; radius: 7
                                    color: root.filterMode === modelData.id ? Qt.rgba(Theme.cyan.r, Theme.cyan.g, Theme.cyan.b, 0.22) : Qt.rgba(1, 1, 1, 0.05)
                                    border.width: 1
                                    border.color: root.filterMode === modelData.id ? Theme.cyan : Qt.rgba(1, 1, 1, 0.12)
                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        color: root.filterMode === modelData.id ? Theme.cyan : Theme.textSecondary
                                        font.pixelSize: 10; font.bold: true
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.filterMode = modelData.id
                                            root.applyFilter()
                                        }
                                    }
                                }
                            }
                            Item { Layout.fillWidth: true }
                        }

                        ListView {
                            visible: root.viewMode === "networks" && !root.pwdPromptOpen && !root.hiddenOpen
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 5
                            model: root.filteredNetworks
                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width
                                height: 42
                                radius: 10
                                color: modelData.inuse ? Qt.rgba(Theme.cyan.r, Theme.cyan.g, Theme.cyan.b, 0.22) : Qt.rgba(1, 1, 1, 0.04)
                                border.width: 1
                                border.color: modelData.inuse ? Theme.cyan : Qt.rgba(Theme.violet.r, Theme.violet.g, Theme.violet.b, 0.32)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 8
                                    // Crisp 4-Bar Signal Indicator matching Web Preview
                                    RowLayout {
                                        spacing: 2
                                        Layout.alignment: Qt.AlignVCenter
                                        Layout.preferredHeight: 14
                                        Repeater {
                                            model: 4
                                            delegate: Rectangle {
                                                required property int index
                                                readonly property int lvl: modelData.signal >= 75 ? 4 : (modelData.signal >= 50 ? 3 : (modelData.signal >= 25 ? 2 : 1))
                                                Layout.preferredWidth: 3
                                                Layout.preferredHeight: 5 + index * 3
                                                implicitWidth: 3
                                                implicitHeight: 5 + index * 3
                                                radius: 1
                                                Layout.alignment: Qt.AlignBottom
                                                color: modelData.inuse ? Theme.emerald : Theme.cyan
                                                opacity: index < lvl ? 1.0 : 0.22
                                            }
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: modelData.ssid
                                        color: "#FFFFFF"
                                        font.pixelSize: 12
                                        font.bold: modelData.inuse
                                    }
                                    Rectangle {
                                        width: 44; height: 20; radius: 6
                                        color: Qt.rgba(0, 0, 0, 0.38)
                                        Text { anchors.centerIn: parent; text: modelData.band; color: Theme.cyan; font.pixelSize: 9; font.bold: true }
                                    }
                                    Text {
                                        text: modelData.signal + "%"
                                        color: modelData.inuse ? Theme.emerald : Theme.textSecondary
                                        font.pixelSize: 11
                                        font.bold: true
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (modelData.inuse) return
                                        if (modelData.secured) {
                                            root.pwdTargetSsid = modelData.ssid
                                            root.pwdInput = ""
                                            root.pwdPromptOpen = true
                                        } else {
                                            root.connectTo(modelData.ssid, "", false)
                                        }
                                    }
                                }
                            }
                        }

                        ColumnLayout {
                            visible: root.viewMode === "vault" && !root.pwdPromptOpen && !root.hiddenOpen
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 10

                            Text {
                                text: "Contraseña guardada (" + (root.activeSsid || "Sin red activa") + "):"
                                color: Theme.cyan; font.pixelSize: 12; font.bold: true
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 34; implicitHeight: 34; radius: 8
                                    color: Theme.bgDeep; border.width: 1; border.color: Theme.cyan
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left; anchors.leftMargin: 10
                                        text: root.savedPassword.length > 0
                                            ? (root.revealPassword ? root.savedPassword : "••••••••••••")
                                            : "No encontrada en NetworkManager"
                                        color: Theme.textPrimary; font.pixelSize: 12
                                    }
                                }
                                Rectangle {
                                    Layout.preferredWidth: 70; Layout.preferredHeight: 34; implicitWidth: 70; implicitHeight: 34; radius: 8
                                    color: Theme.bgElevated; border.width: 1; border.color: Theme.cyan
                                    Text { anchors.centerIn: parent; text: root.revealPassword ? "Ocultar" : "Ver"; color: Theme.textPrimary; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.revealPassword = !root.revealPassword }
                                }
                                Rectangle {
                                    Layout.preferredWidth: 66; Layout.preferredHeight: 34; implicitWidth: 66; implicitHeight: 34; radius: 8
                                    color: Theme.bgElevated; border.width: 1; border.color: Theme.violet
                                    Text { anchors.centerIn: parent; text: "Copiar"; color: Theme.textPrimary; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.copySavedPassword() }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Text { text: "DNS:"; color: Theme.textSecondary; font.pixelSize: 11 }
                                Repeater {
                                    model: [
                                        { id: "auto", label: "Auto" },
                                        { id: "cloudflare", label: "1.1.1.1" },
                                        { id: "google", label: "8.8.8.8" }
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        Layout.preferredWidth: 64; Layout.preferredHeight: 26; implicitWidth: 64; implicitHeight: 26; radius: 6
                                        color: root.dnsPreset === modelData.id ? Theme.violet : Theme.bgElevated
                                        Text { anchors.centerIn: parent; text: modelData.label; color: Theme.textPrimary; font.pixelSize: 10; font.bold: true }
                                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.setDns(modelData.id) }
                                    }
                                }
                                Item { Layout.fillWidth: true }
                                Rectangle {
                                    Layout.preferredWidth: 92; Layout.preferredHeight: 26; implicitWidth: 92; implicitHeight: 26; radius: 6
                                    color: Qt.rgba(Theme.danger.r, Theme.danger.g, Theme.danger.b, 0.25)
                                    border.width: 1; border.color: Theme.danger
                                    Text { anchors.centerIn: parent; text: "Olvidar red"; color: Theme.textPrimary; font.pixelSize: 10; font.bold: true }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.forgetNetwork(root.activeSsid) }
                                }
                            }
                            Item { Layout.fillHeight: true }
                        }

                        ColumnLayout {
                            visible: root.pwdPromptOpen
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 8
                            Item { Layout.fillHeight: true }
                            Text { Layout.alignment: Qt.AlignHCenter; text: "Contraseña para " + root.pwdTargetSsid; color: Theme.textPrimary; font.pixelSize: 13; font.bold: true }
                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 280; Layout.preferredHeight: 36; implicitWidth: 280; implicitHeight: 36; radius: 8
                                color: Theme.bgDeep; border.width: 1; border.color: Theme.cyan
                                TextInput {
                                    anchors.fill: parent; anchors.margins: 8
                                    color: Theme.textPrimary; font.pixelSize: 12
                                    text: root.pwdInput
                                    onTextChanged: root.pwdInput = text
                                }
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter; spacing: 8
                                Rectangle {
                                    width: 96; height: 30; radius: 8; color: Theme.bgElevated
                                    Text { anchors.centerIn: parent; text: "Cancelar"; color: Theme.textPrimary; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; onClicked: root.pwdPromptOpen = false }
                                }
                                Rectangle {
                                    width: 96; height: 30; radius: 8; color: Theme.violet; border.width: 1; border.color: Theme.cyan
                                    Text { anchors.centerIn: parent; text: "Conectar"; color: Theme.textPrimary; font.pixelSize: 11; font.bold: true }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: {
                                            root.connectTo(root.pwdTargetSsid, root.pwdInput, false)
                                            root.pwdPromptOpen = false
                                        }
                                    }
                                }
                            }
                            Item { Layout.fillHeight: true }
                        }

                        ColumnLayout {
                            visible: root.hiddenOpen
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 8
                            Item { Layout.fillHeight: true }
                            Text { Layout.alignment: Qt.AlignHCenter; text: "Conectar a red oculta"; color: Theme.textPrimary; font.pixelSize: 13; font.bold: true }
                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 280; Layout.preferredHeight: 34; implicitWidth: 280; implicitHeight: 34; radius: 8
                                color: Theme.bgDeep; border.width: 1; border.color: Theme.cyan
                                TextInput {
                                    anchors.fill: parent; anchors.margins: 8
                                    color: Theme.textPrimary; font.pixelSize: 12
                                    text: root.hiddenSsid
                                    onTextChanged: root.hiddenSsid = text
                                }
                            }
                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 280; Layout.preferredHeight: 34; implicitWidth: 280; implicitHeight: 34; radius: 8
                                color: Theme.bgDeep; border.width: 1; border.color: Theme.violet
                                TextInput {
                                    anchors.fill: parent; anchors.margins: 8
                                    color: Theme.textPrimary; font.pixelSize: 12
                                    text: root.hiddenPwd
                                    onTextChanged: root.hiddenPwd = text
                                }
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter; spacing: 8
                                Rectangle {
                                    width: 96; height: 30; radius: 8; color: Theme.bgElevated
                                    Text { anchors.centerIn: parent; text: "Cancelar"; color: Theme.textPrimary; font.pixelSize: 11 }
                                    MouseArea { anchors.fill: parent; onClicked: root.hiddenOpen = false }
                                }
                                Rectangle {
                                    width: 96; height: 30; radius: 8; color: Theme.violet; border.width: 1; border.color: Theme.cyan
                                    Text { anchors.centerIn: parent; text: "Conectar"; color: Theme.textPrimary; font.pixelSize: 11; font.bold: true }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: {
                                            root.connectTo(root.hiddenSsid, root.hiddenPwd, true)
                                            root.hiddenOpen = false
                                        }
                                    }
                                }
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }
                }

                // Bottom Advanced Options Card (fixed 54px)
                GlassPanel {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.minimumHeight: 54
                    Layout.preferredHeight: 54
                    Layout.maximumHeight: 54
                    cornerRadius: 16
                    surfaceOpacity: 0.78
                    borderAccent: Theme.cyan

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 12

                        Rectangle {
                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 8
                            color: root.airplaneOn ? Qt.rgba(Theme.violet.r, Theme.violet.g, Theme.violet.b, 0.35) : Theme.bgElevated
                            border.width: 1; border.color: root.airplaneOn ? Theme.violet : Theme.cyan
                            Text { anchors.centerIn: parent; text: "Modo Avión: " + (root.airplaneOn ? "ON" : "OFF"); color: Theme.textPrimary; font.pixelSize: 11; font.bold: true }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleAirplane() }
                        }

                        Rectangle {
                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 8
                            color: root.hotspotOn ? Qt.rgba(Theme.emerald.r, Theme.emerald.g, Theme.emerald.b, 0.25) : Theme.bgElevated
                            border.width: 1; border.color: root.hotspotOn ? Theme.emerald : Theme.cyan
                            Text {
                                anchors.centerIn: parent
                                text: root.hotspotOn ? "Hotspot: MINATO-Hotspot · minato2026" : "Zona Wi-Fi: OFF"
                                color: Theme.textPrimary
                                font.pixelSize: 11
                                font.bold: true
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.toggleHotspot() }
                        }
                    }
                }
            }
        }
    }
}
