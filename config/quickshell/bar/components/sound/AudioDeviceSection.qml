import QtQuick
import QtQuick.Layouts
import "../../../theme"
import ".."

// One device section of the sound sheet: a header with the list size, then the
// list itself. The default device is expanded in place with its mute button and
// volume slider (plus optional extra content such as the Bluetooth codec
// chips); every other device is a compact row that selects it and expands it.
// The list scrolls inside a capped viewport, so a machine with many endpoints
// never pushes the sheet past the screen.
ColumnLayout {
    id: root

    property string title: ""
    property var devices: []
    property var activeDevice: null
    property var iconResolver: null
    // Device -> percent, so a row that is collapsing keeps its own level while
    // the sheet's active volume already points at the new device.
    property var volumeFor: null
    property string mutedIcon: ""
    property string normalIcon: ""

    // State of the active device, supplied by the sound sheet so this file
    // stays a pure list owner.
    property bool activeMuted: false
    property int activeVolume: 0
    // Ceiling of the expanded slider. The sound sheet raises it to
    // AudioService.maxVolume so a device can be boosted past unity gain.
    property real maxVolume: 100

    // Optional block rendered under the expanded device (the output card's
    // codec chips). The caller owns both the component and its visibility.
    property bool extraVisible: false
    property Component extraComponent: null

    property string emptyIcon: ""
    property string emptyLabel: ""

    signal deviceActivated(string name)
    signal muteClicked()
    signal volumeMoved(real value)
    signal volumeDragStarted(real value)
    signal volumeDragUpdated(real value)
    signal volumeWheelMoved(real value)

    // Local slider position while dragging, so the track doesn't fight the
    // service state mid-drag. After release we keep the local value briefly
    // until pactl reports the new volume back.
    property bool dragging: false
    property real dragValue: 0

    // The clicked device becomes the visual selection immediately, so the
    // expand animation starts on the press instead of waiting for the pactl
    // round-trip that confirms the new default. The service answer clears it.
    property string requestedName: ""

    readonly property bool requestPending: root.requestedName !== ""

    readonly property int deviceCount: root.devices ? root.devices.length : 0
    readonly property int displayVolume: root.dragging ? Math.round(root.dragValue) : root.activeVolume
    readonly property int maxListHeight: 232
    readonly property int emptyListHeight: 84
    readonly property real listContentHeight: root.deviceCount === 0
        ? root.emptyListHeight
        : listCol.implicitHeight

    // The service republishes its device array on every pactl refresh, often
    // with fresh objects and the same names. Feeding that array straight to the
    // Repeater would recreate every delegate (losing the expand animation and
    // the slider drag), so the repeater is driven by a stable name list that
    // only changes when the set or order of devices really changes. Delegates
    // resolve the live object by name, so values still follow the service.
    property var rows: []

    function syncRows() {
        const devices = root.devices || [];
        const names = [];
        for (let i = 0; i < devices.length; i++)
            names.push(devices[i].name);
        const current = root.rows.map(r => r.name);
        if (names.length === current.length && names.every((n, i) => n === current[i]))
            return;
        root.rows = names.map(n => ({ name: n }));
    }

    function deviceFor(name) {
        const devices = root.devices || [];
        for (let i = 0; i < devices.length; i++) {
            if (devices[i].name === name)
                return devices[i];
        }
        return null;
    }

    onDevicesChanged: root.syncRows()
    Component.onCompleted: root.syncRows()

    function isActive(device) {
        if (!device)
            return false;
        const name = root.requestedName !== ""
            ? root.requestedName
            : (root.activeDevice ? root.activeDevice.name : "");
        return device.name === name;
    }

    function requestDevice(name) {
        if (!name)
            return;
        root.requestedName = name;
        requestTimer.restart();
        root.deviceActivated(name);
    }

    function rowVolume(device) {
        if (!device)
            return 0;
        return root.volumeFor ? root.volumeFor(device) : 0;
    }

    function rowIcon(device) {
        if (device && device.muted && root.mutedIcon)
            return root.mutedIcon;
        return root.iconResolver ? root.iconResolver(device) : "";
    }

    // Reverts a request the service never confirmed (a failing nmcli/pactl
    // call), so the UI cannot stay on a device that did not become default.
    Timer {
        id: requestTimer
        interval: 1500
        repeat: false
        onTriggered: root.requestedName = ""
    }

    onActiveDeviceChanged: {
        if (root.requestedName !== "" && root.activeDevice
                && root.activeDevice.name === root.requestedName) {
            root.requestedName = "";
            requestTimer.stop();
        }
    }

    Timer {
        id: settleTimer

        interval: 350
        repeat: false
        onTriggered: root.dragging = false
    }

    Layout.fillWidth: true
    spacing: 8

    RowLayout {
        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.fillWidth: true
            text: root.title
            color: Colors.onSurface
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelMedium
            font.weight: Typography.weight.bold
        }

        Text {
            text: root.deviceCount + (root.deviceCount === 1 ? " device" : " devices")
            color: Colors.onSurfaceVariant
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelSmall
        }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: Math.min(root.maxListHeight, root.listContentHeight) + 12
        radius: Dimensions.radius.medium
        color: Colors.surfaceContainerHigh
        clip: true

        Flickable {
            id: flick

            anchors.fill: parent
            anchors.margins: 6
            contentWidth: width
            contentHeight: listCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            visible: root.deviceCount > 0

            ColumnLayout {
                id: listCol

                width: flick.width
                spacing: 4

                Repeater {
                    model: root.rows

                    delegate: Rectangle {
                        id: row

                        required property var modelData

                        readonly property var device: root.deviceFor(row.modelData.name)
                        readonly property bool active: root.isActive(row.device)
                        readonly property bool hovered: rowHover.hovered

                        // One driver for the expansion: 0 = compact row,
                        // 1 = row with its slider and extra content. Only the
                        // row's own height follows it; the body keeps its
                        // natural size and is clipped, so the slider is never
                        // squashed while the row opens. M3: a size change that
                        // begins and ends on screen uses Emphasized; the
                        // collapse exits, so it takes the shorter accelerate.
                        //
                        // The timeline is driven imperatively so each direction
                        // picks its own duration and curve at start time (a
                        // Behavior reading `active` would race the property
                        // change and sometimes reuse the other duration).
                        property real expand: 0
                        property real contentOpacity: 0

                        function applyState(animated) {
                            if (!animated) {
                                expandAnim.stop();
                                fadeDelay.stop();
                                fadeAnim.stop();
                                row.expand = row.active ? 1 : 0;
                                row.contentOpacity = row.active ? 1 : 0;
                                return;
                            }

                            const opening = row.active;
                            expandAnim.stop();
                            expandAnim.from = row.expand;
                            expandAnim.to = opening ? 1 : 0;
                            expandAnim.duration = opening ? Motion.durationMedium2
                                                          : Motion.durationShort4;
                            expandAnim.easing.bezierCurve = opening
                                ? Motion.emphasizedCurve
                                : Motion.emphasizedAccelerateCurve;
                            expandAnim.start();

                            // The body waits until the clip has opened (25% of
                            // the expand), then fades in; on collapse it fades
                            // out first, so the container never shows a
                            // half-shrunk slider.
                            fadeDelay.stop();
                            fadeAnim.stop();
                            if (opening) {
                                fadeDelay.interval = Math.round(Motion.durationMedium2 * 0.25);
                                fadeDelay.start();
                            } else {
                                fadeAnim.from = row.contentOpacity;
                                fadeAnim.to = 0;
                                fadeAnim.duration = Motion.durationShort3;
                                fadeAnim.easing.bezierCurve = Motion.standardAccelerateCurve;
                                fadeAnim.start();
                            }
                        }

                        function fadeBodyIn() {
                            fadeAnim.stop();
                            fadeAnim.from = row.contentOpacity;
                            fadeAnim.to = 1;
                            fadeAnim.duration = Motion.durationShort4;
                            fadeAnim.easing.bezierCurve = Motion.standardDecelerateCurve;
                            fadeAnim.start();
                        }

                        onActiveChanged: row.applyState(true)
                        Component.onCompleted: row.applyState(false)

                        NumberAnimation {
                            id: expandAnim
                            target: row
                            property: "expand"
                            easing.type: Easing.Bezier
                        }

                        Timer {
                            id: fadeDelay
                            repeat: false
                            onTriggered: row.fadeBodyIn()
                        }

                        NumberAnimation {
                            id: fadeAnim
                            target: row
                            property: "contentOpacity"
                            easing.type: Easing.Bezier
                        }
                        readonly property int headerHeight: 48
                        readonly property int sliderHeight: 32
                        readonly property int bodyGap: 8
                        readonly property real extraHeight: root.extraVisible
                            && extraLoader.item ? extraLoader.item.implicitHeight : 0
                        readonly property real bodyHeight: row.sliderHeight
                            + (row.extraHeight > 0 ? row.bodyGap + row.extraHeight : 0)

                        Layout.fillWidth: true
                        implicitHeight: row.headerHeight + row.bodyHeight * row.expand
                        radius: Dimensions.radius.small
                        // Filled tonal selection, no outline: a 1 px border on
                        // the animated row lands on fractional pixels and reads
                        // as a wobbly double line next to the card's rounded
                        // edge.
                        color: row.expand > 0.001
                            ? Colors.withAlpha(Colors.primary, 0.16 * row.expand)
                            : row.hovered
                                ? Colors.stateLayer(Colors.onSurface, 0.06)
                                : "transparent"
                        clip: true

                        Behavior on color {
                            ColorAnimation {
                                duration: Motion.hover
                                easing.type: Easing.Bezier
                                easing.bezierCurve: Motion.standardDecelerateCurve
                            }
                        }

                        HoverHandler { id: rowHover }

                        Item {
                            id: header

                            anchors {
                                top: parent.top
                                left: parent.left
                                right: parent.right
                            }
                            height: row.headerHeight

                            RowLayout {
                                anchors {
                                    fill: parent
                                    margins: 8
                                }
                                spacing: 10

                                Rectangle {
                                    Layout.preferredWidth: 32
                                    Layout.preferredHeight: 32
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: Dimensions.radius.small + 2
                                    color: row.expand > 0.001 && row.device && !row.device.muted
                                        ? Colors.primaryContainer
                                        : Colors.surfaceContainerHighest

                                    Behavior on color {
                                        ColorAnimation {
                                            duration: Motion.color
                                            easing.type: Easing.Bezier
                                            easing.bezierCurve: Motion.standardDecelerateCurve
                                        }
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        text: root.rowIcon(row.device)
                                        color: row.expand > 0.001 && row.device && !row.device.muted
                                            ? Colors.onPrimaryContainer
                                            : Colors.onSurfaceVariant
                                        font.family: Typography.iconFont
                                        font.pixelSize: Dimensions.icon.large

                                        Behavior on color {
                                            ColorAnimation {
                                                duration: Motion.color
                                                easing.type: Easing.Bezier
                                                easing.bezierCurve: Motion.standardDecelerateCurve
                                            }
                                        }
                                    }
                                }

                                Text {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: row.device ? (row.device.description || row.device.name || "Unknown device") : ""
                                    color: row.expand > 0.001 ? Colors.onSurface : Colors.onSurfaceVariant
                                    font.family: Typography.barFont
                                    font.pixelSize: Typography.size.labelMedium
                                    font.weight: row.active ? Typography.weight.bold
                                                            : Typography.weight.medium
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.alignment: Qt.AlignVCenter
                                    Layout.preferredWidth: 38
                                    visible: row.contentOpacity > 0.001
                                    opacity: row.contentOpacity
                                    horizontalAlignment: Text.AlignRight
                                    text: row.device && row.device.muted
                                        ? "Mute"
                                        : (row.active && !root.requestPending
                                            ? root.displayVolume
                                            : root.rowVolume(row.device)) + "%"
                                    color: row.device && row.device.muted
                                        ? Colors.error : Colors.onSurface
                                    font.family: Typography.barFont
                                    font.pixelSize: Typography.size.labelLarge
                                    font.weight: Typography.weight.bold
                                    elide: Text.ElideRight
                                }

                                MuteButton {
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28
                                    Layout.alignment: Qt.AlignVCenter
                                    visible: row.contentOpacity > 0.001
                                    opacity: row.contentOpacity
                                    muted: row.device && row.device.muted
                                    interactive: row.active
                                    mutedIcon: root.mutedIcon
                                    normalIcon: root.normalIcon
                                    onClicked: root.muteClicked()
                                }
                            }
                        }

                        // Natural-size body below the header. The row clips it
                        // while `expand` grows, so the slider slides into view
                        // instead of being resized frame by frame.
                        Item {
                            id: body

                            anchors {
                                top: header.bottom
                                left: parent.left
                                right: parent.right
                                leftMargin: 8
                                rightMargin: 8
                            }
                            height: row.bodyHeight
                            opacity: row.contentOpacity
                            visible: opacity > 0.001

                            VolumeSlider {
                                id: volumeSlider

                                anchors {
                                    top: parent.top
                                    left: parent.left
                                    right: parent.right
                                }
                                height: row.sliderHeight
                                springValue: true
                                interactive: row.active
                                maxValue: root.maxVolume
                                value: row.active && !root.requestPending
                                    ? (root.dragging ? root.dragValue : root.activeVolume)
                                    : root.rowVolume(row.device)
                                muted: row.device && row.device.muted
                                onMoved: value => {
                                    root.dragValue = value;
                                    root.volumeMoved(value);
                                    settleTimer.restart();
                                }
                                onDragStarted: value => {
                                    settleTimer.stop();
                                    root.dragging = true;
                                    root.dragValue = value;
                                    root.volumeDragStarted(value);
                                }
                                onDragUpdated: value => {
                                    root.dragValue = value;
                                    root.volumeDragUpdated(value);
                                }
                                onWheelMoved: value => {
                                    root.dragging = true;
                                    root.dragValue = value;
                                    root.volumeWheelMoved(value);
                                    settleTimer.restart();
                                }
                            }

                            Loader {
                                id: extraLoader

                                anchors {
                                    top: volumeSlider.bottom
                                    topMargin: row.bodyGap
                                    left: parent.left
                                    right: parent.right
                                }
                                height: item ? item.implicitHeight : 0
                                active: root.extraVisible && (row.active || row.expand > 0.001)
                                sourceComponent: root.extraComponent
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            visible: !row.active
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.requestDevice(row.modelData.name)
                        }
                    }
                }
            }
        }

        Column {
            anchors.centerIn: parent
            spacing: 6
            visible: root.deviceCount === 0

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.emptyIcon
                color: Colors.withAlpha(Colors.onSurfaceVariant, 0.5)
                font.family: Typography.iconFont
                font.pixelSize: 24
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.emptyLabel
                color: Colors.onSurfaceVariant
                font.family: Typography.barFont
                font.pixelSize: Typography.size.labelMedium
            }
        }
    }
}
