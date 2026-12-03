import QtQuick
import Quickshell.Bluetooth
import Quickshell.Io
import "../bar/components"
import "../services"
import "../theme"

// Main settings grid. Entries are data-driven so future categories only
// need an object here plus their own page component.
//
// Each row's subtitle is the live state of its page, so the menu answers
// "what is on?" before it is opened; the `subtitle` field in the data is only
// the fallback for a page that has no status yet.
Item {
    id: root

    signal open(string page)

    property int revealTick: 0
    property int topInset: 0
    // True only while the settings sheet itself is open. `visible` stays true
    // on the main page even after the sheet closes (the page is still
    // "main"), so the Internet poll keys off this instead.
    property bool active: false

    implicitWidth: 388
    implicitHeight: 560

    // Version string for the footer, read from <root>/.version. Empty on a
    // checkout without `kolir setup`, which hides the footer.
    property string version: ""

    readonly property var entries: [
        {
            icon: Icons.bluetooth,
            title: "Bluetooth",
            subtitle: "Devices & pairing",
            page: "bluetooth",
        },
        {
            icon: Icons.wifi,
            title: "Internet",
            subtitle: "Networks & Ethernet",
            page: "internet",
        },
        {
            icon: Icons.palette,
            title: "Appearance",
            subtitle: "Palette & theme mode",
            page: "appearance",
        },
        {
            icon: Icons.fontDownload,
            title: "Fonts",
            subtitle: "Interface, terminal & Obsidian",
            page: "fonts",
        },
        {
            icon: Icons.calendar,
            title: "Calendar",
            subtitle: "Google Calendar sync",
            page: "calendar",
        },
    ]

    // Live Internet state for the row. Polled only while the sheet is open, so
    // closing settings does not keep nmcli running behind it.
    property string internetStatus: "Not connected"

    function statusFor(page) {
        if (page === "bluetooth") {
            const adapter = Bluetooth.defaultAdapter;
            if (!adapter)
                return "No adapter";
            if (!adapter.enabled)
                return "Off";

            const count = BluetoothDevicesService.count;
            return count > 0
                ? "On · " + count + (count === 1 ? " device" : " devices")
                : "On";
        }

        if (page === "internet")
            return root.internetStatus;

        if (page === "appearance") {
            const mode = AppearanceService.mode;
            const resolved = AppearanceService.currentTheme === "light"
                ? "Light"
                : "Dark";
            const theme = mode === "light" ? "Light"
                : mode === "dark" ? "Dark"
                : resolved;
            return (mode === "auto" ? "Auto · " : "")
                + theme + " · " + AppearanceService.schemeLabel;
        }

        if (page === "fonts")
            return FontService.resolvedInterfaceFont
                + " · " + FontService.resolvedTerminalFont;

        if (page === "calendar") {
            if (CalendarService.googleConnected)
                return CalendarService.googleAccount !== ""
                    ? CalendarService.googleAccount
                    : "Google Calendar";
            if (CalendarService.googleNeedsReauth)
                return "Reconnect needed";
            if (CalendarService.googleConfigured)
                return "Not connected";
            return "Local events only";
        }

        return "";
    }

    function refreshInternet() {
        if (internetProc.running)
            return;

        internetProc.buffer = "";
        internetProc.running = true;
    }

    Timer {
        id: internetPoll

        interval: 3000
        repeat: true
        running: root.active
        triggeredOnStart: true

        onTriggered: root.refreshInternet()
    }

    // Same device summary the Internet page reads, reduced to the one line the
    // row needs. `nmcli -t` escapes ":" as "\:"; an SSID may contain one.
    Process {
        id: internetProc

        property string buffer: ""

        command: ["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "device", "status"]

        stdout: SplitParser {
            onRead: line => internetProc.buffer += line + "\n"
        }

        onExited: code => {
            if (code !== 0) {
                root.internetStatus = "Unavailable";
                internetProc.buffer = "";
                return;
            }

            const lines = internetProc.buffer.split("\n");
            let wifi = "";
            let ethernet = false;

            for (let index = 0; index < lines.length; index++) {
                const line = lines[index];
                if (line === "")
                    continue;

                const parts = line.split(":");
                if ((parts[1] || "") !== "connected")
                    continue;

                const type = parts[0] || "";
                if (type === "wifi") {
                    const name = parts.slice(2).join(":").replace(/\\:/g, ":");
                    if (name !== "" && name !== "--")
                        wifi = name;
                } else if (type === "ethernet") {
                    ethernet = true;
                }
            }

            root.internetStatus = wifi !== ""
                ? "Wi-Fi · " + wifi
                : ethernet ? "Ethernet" : "Not connected";
            internetProc.buffer = "";
        }
    }

    FileView {
        path: ShellPaths.version
        __printErrors: false

        onLoaded: root.version = this.text().trim()
    }

    Column {
        anchors.fill: parent
        anchors.margins: 16
        anchors.topMargin: root.topInset
        spacing: 12

        Text {
            text: "Settings"
            color: Colors.onSurface
            font.family: Typography.barFont
            font.pixelSize: Typography.size.titleLarge
            font.weight: Typography.weight.bold
        }

        Column {
            width: parent.width
            spacing: 8

            Repeater {
                model: root.entries

                delegate: Item {
                    id: row

                    required property var modelData
                    required property int index

                    readonly property bool hovered: rowMouse.containsMouse

                    property real appear: 0

                    width: parent.width
                    height: 58

                    opacity: row.appear
                    transform: Translate { y: (1.0 - row.appear) * 8 }

                    SequentialAnimation {
                        id: enterAnim

                        PauseAnimation { duration: 20 + row.index * 25 }
                        NumberAnimation {
                            target: row
                            property: "appear"
                            to: 1
                            duration: Motion.listEnter
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.emphasizedDecelerateCurve
                        }
                    }

                    Connections {
                        target: root

                        function onRevealTickChanged() {
                            row.appear = 0;
                            enterAnim.restart();
                        }
                    }

                    Component.onCompleted: {
                        if (root.revealTick > 0)
                            enterAnim.start();
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: Dimensions.radius.medium
                        color: Colors.surfaceContainerHigh
                        // Same hairline the subpage cards and the Keep awake
                        // card use, so the rows read as one family.
                        border.width: 1
                        border.color: Colors.withAlpha(Colors.outlineVariant, 0.22)

                        Behavior on color {
                            ColorAnimation {
                                duration: Motion.color
                                easing.type: Easing.Bezier
                                easing.bezierCurve: Motion.standardDecelerateCurve
                            }
                        }
                    }

                    StateLayer {
                        shown: row.hovered
                        strength: 0.14
                        // The parent is the bare row Item, which has no radius
                        // to inherit; match the card underneath.
                        radius: Dimensions.radius.medium
                    }

                    Rectangle {
                        id: iconBox

                        anchors {
                            left: parent.left
                            leftMargin: 10
                            verticalCenter: parent.verticalCenter
                        }
                        width: 38
                        height: 38
                        radius: Dimensions.radius.small + 2
                        color: Colors.withAlpha(Colors.primary, row.hovered ? 0.2 : 0.11)

                        Behavior on color {
                            ColorAnimation {
                                duration: Motion.hover
                                easing.type: Easing.Bezier
                                easing.bezierCurve: Motion.standardDecelerateCurve
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: row.modelData.icon
                            color: Colors.primary
                            font.family: Typography.iconFont
                            font.pixelSize: Dimensions.icon.large
                        }
                    }

                    Column {
                        anchors {
                            left: iconBox.right
                            leftMargin: 12
                            right: chevron.left
                            rightMargin: 8
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: 2

                        Text {
                            text: row.modelData.title
                            color: Colors.onSurface
                            font.family: Typography.barFont
                            font.pixelSize: Typography.size.labelLarge
                            font.weight: Typography.weight.medium
                            elide: Text.ElideRight
                            width: parent.width
                        }

                        Text {
                            text: root.statusFor(row.modelData.page)
                                || row.modelData.subtitle
                            color: Colors.onSurfaceVariant
                            font.family: Typography.barFont
                            font.pixelSize: Typography.size.labelSmall
                            elide: Text.ElideRight
                            width: parent.width
                        }
                    }

                    Text {
                        id: chevron

                        anchors {
                            right: parent.right
                            rightMargin: 12
                            verticalCenter: parent.verticalCenter
                        }
                        text: Icons.chevronRight
                        color: Colors.withAlpha(Colors.onSurfaceVariant, row.hovered ? 0.95 : 0.55)
                        font.family: Typography.iconFont
                        font.pixelSize: Dimensions.icon.medium
                        // Nudges toward the row edge on hover, like the state
                        // layer it joins.
                        x: row.hovered ? 2 : 0

                        Behavior on x {
                            NumberAnimation {
                                duration: Motion.hover
                                easing.type: Easing.Bezier
                                easing.bezierCurve: Motion.standardDecelerateCurve
                            }
                        }

                        Behavior on color {
                            ColorAnimation {
                                duration: Motion.hover
                                easing.type: Easing.Bezier
                                easing.bezierCurve: Motion.standardDecelerateCurve
                            }
                        }
                    }

                    MouseArea {
                        id: rowMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (row.modelData.page)
                                root.open(row.modelData.page);
                        }
                    }
                }
            }
        }

        CaffeineCard {
            width: parent.width
        }

        Text {
            width: parent.width
            visible: root.version !== ""
            text: "kolir · " + root.version
            color: Colors.onSurfaceVariant
            opacity: 0.7
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelSmall
            horizontalAlignment: Text.AlignHCenter
        }
    }
}
