pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import "../../services"
import "../../theme"

// Notification center sheet for the bar bell. Like the night-light and sound
// sheets it grows out of the bar strip through EmbeddedSheet (mirrored to the
// right edge) and closes with Escape or an outside click. It shows the
// persisted history (newest first) in a framed list, per-entry delete buttons,
// a clear-all action and the do-not-disturb switch backed by
// NotificationService.
EmbeddedSheet {
    id: root

    mirror: true

    readonly property int actionSpacing: 10
    readonly property int listSpacing: 2
    readonly property int maxPanelHeight: Math.max(
        320, root.height - Dimensions.bar.height - 8)

    panelHeight: Math.min(560, root.maxPanelHeight)

    // Runs the user expanded in the history list, keyed by the run's oldest
    // entry. The key stays put when a new entry arrives above the run, so a
    // group stays open while messages keep coming.
    property var expandedRuns: ({})

    // True while the clear-all wipe plays: the rows fade out first, then the
    // history is emptied and the empty state fades in, so nothing snaps away
    // in a single frame.
    property bool clearing: false

    function groupAt(index) {
        const model = NotificationService.history;
        const first = model.get(index);
        if (!first)
            return [];

        const members = [first];
        for (let i = index + 1; i < model.count; i++) {
            const next = model.get(i);
            if (!next || next.appName !== first.appName)
                break;
            members.push(next);
        }

        return members;
    }

    function isLeader(index) {
        if (index <= 0)
            return true;

        const model = NotificationService.history;
        const current = model.get(index);
        const previous = model.get(index - 1);
        return !current || !previous || current.appName !== previous.appName;
    }

    function runKey(group) {
        return group.length > 0 ? String(group[group.length - 1].key) : "";
    }

    function isRunExpanded(group) {
        return root.expandedRuns[root.runKey(group)] === true;
    }

    function toggleRun(group) {
        const key = root.runKey(group);
        if (!key)
            return;

        const next = Object.assign({}, root.expandedRuns);
        if (next[key])
            delete next[key];
        else
            next[key] = true;
        root.expandedRuns = next;
    }

    readonly property string statusText: {
        const total = NotificationService.history.count;
        if (total === 0)
            return "No notifications";

        const label = total + (total === 1 ? " notification" : " notifications");
        return total >= NotificationService.maxHistory
            ? label + " · showing last " + NotificationService.maxHistory
            : label;
    }

    function scrollBy(dy) {
        const max = Math.max(0,
            listFlick.contentHeight - listFlick.height);
        listFlick.contentY = Math.max(0, Math.min(max,
            listFlick.contentY + dy));
    }

    // Clear-all press: fade the rows out, then empty the history on the next
    // frame after the wipe, so the sheet settles into its empty state instead
    // of dropping fifty rows at once. The IPC `clear` stays immediate.
    function clearAll() {
        if (root.clearing || NotificationService.history.count === 0)
            return;

        root.clearing = true;
        clearTimer.restart();
    }

    Timer {
        id: clearTimer

        interval: Motion.listExit
        onTriggered: {
            NotificationService.clear();
            root.clearing = false;
        }
    }

    function open() {
        if (root.opened)
            return;

        NotificationService.setPanelOpen(true);
        // Live popups would otherwise sit under the center sheet (and come
        // back when it closes); they are already in the history.
        NotificationService.suppressTracked();
        root.revealOpen();
    }

    function close() {
        if (!root.opened)
            return;

        root.revealClose();
    }

    function toggle() {
        if (root.opened)
            root.close();
        else
            root.open();
    }

    onDismissalRequested: root.close()

    onDidClose: NotificationService.setPanelOpen(false)

    Keys.onEscapePressed: function (event) {
        root.close();
        event.accepted = true;
    }

    Keys.onUpPressed: function (event) {
        root.scrollBy(-54);
        event.accepted = true;
    }

    Keys.onDownPressed: function (event) {
        root.scrollBy(54);
        event.accepted = true;
    }

    Keys.onPressed: function (event) {
        if (event.key === Qt.Key_PageUp) {
            root.scrollBy(-listFlick.height * 0.8);
            event.accepted = true;
        } else if (event.key === Qt.Key_PageDown) {
            root.scrollBy(listFlick.height * 0.8);
            event.accepted = true;
        }
    }

    IpcHandler {
        target: "notifications"

        function toggle(): void {
            root.toggle();
        }

        function open(): void {
            root.open();
        }

        function close(): void {
            root.close();
        }

        function clear(): void {
            NotificationService.clear();
        }

        function setDnd(enabled: bool): void {
            NotificationService.setDnd(enabled);
        }
    }

    ColumnLayout {
        anchors {
            fill: parent
            topMargin: root.contentTopInset + 14
            leftMargin: 14
            rightMargin: 14
            bottomMargin: 14
        }
        spacing: root.actionSpacing

        // ── Header ───────────────────────────────────────────────────────
        // Same title/status block as the night-light and sound sheets; the
        // do-not-disturb switch lives in the card below, while the clear
        // action moves up here so the list can use the whole panel height.
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                Text {
                    Layout.fillWidth: true
                    text: "Notifications"
                    color: Colors.onSurface
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.titleLarge
                    font.weight: Typography.weight.bold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: root.statusText
                    color: NotificationService.dnd
                        ? Colors.primary
                        : Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                    elide: Text.ElideRight

                    Behavior on color {
                        ColorAnimation {
                            duration: Motion.color
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.standardDecelerateCurve
                        }
                    }
                }
            }

            Pill {
                id: clearAllPill

                Layout.alignment: Qt.AlignVCenter
                icon: Icons.trash
                iconSize: Dimensions.icon.medium
                iconColor: Colors.onSurfaceVariant
                text: "Clear all"
                textSize: Typography.size.labelMedium
                textWeight: Typography.weight.medium
                horizontalPadding: Dimensions.padding.chipHorizontal + 2
                pressed: clearMouse.pressed
                opacity: NotificationService.history.count === 0 ? 0.5 : 1.0

                Behavior on opacity {
                    NumberAnimation {
                        duration: Motion.fade
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.standardDecelerateCurve
                    }
                }

                MouseArea {
                    id: clearMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: NotificationService.history.count > 0
                        && !root.clearing
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.clearAll()
                }
            }
        }

        // ── Do not disturb card ──────────────────────────────────────────
        // Styled like the blue-light filter row in the night-light sheet.
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: dndRow.implicitHeight + 24
            radius: Dimensions.radius.medium
            color: Colors.surfaceContainerHigh
            border.width: 1
            border.color: NotificationService.dnd
                ? Colors.withAlpha(Colors.primary, 0.35)
                : Colors.withAlpha(Colors.outlineVariant, 0.22)

            Behavior on border.color {
                ColorAnimation {
                    duration: Motion.hover
                    easing.type: Easing.Bezier
                    easing.bezierCurve: Motion.standardDecelerateCurve
                }
            }

            RowLayout {
                id: dndRow

                anchors {
                    fill: parent
                    margins: 12
                }
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    Layout.alignment: Qt.AlignVCenter
                    radius: Dimensions.radius.small + 2
                    color: NotificationService.dnd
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
                        text: NotificationService.dnd
                            ? Icons.notificationsOff
                            : Icons.notifications
                        color: NotificationService.dnd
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

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 1

                    Text {
                        Layout.fillWidth: true
                        text: "Do not disturb"
                        color: Colors.onSurface
                        font.family: Typography.barFont
                        font.pixelSize: Typography.size.bodyMedium
                        font.weight: Typography.weight.medium
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: NotificationService.dnd
                            ? "Live popups and chimes are silenced"
                            : "Silence live popups and chimes"
                        color: NotificationService.dnd
                            ? Colors.primary
                            : Colors.onSurfaceVariant
                        font.family: Typography.barFont
                        font.pixelSize: Typography.size.labelSmall
                        elide: Text.ElideRight

                        Behavior on color {
                            ColorAnimation {
                                duration: Motion.color
                                easing.type: Easing.Bezier
                                easing.bezierCurve: Motion.standardDecelerateCurve
                            }
                        }
                    }
                }

                Toggle {
                    Layout.alignment: Qt.AlignVCenter
                    checked: NotificationService.dnd
                    onToggled: checked => NotificationService.setDnd(checked)
                }
            }
        }

        // ── History list ─────────────────────────────────────────────────
        // One framed list, like the device lists in the sound sheet, instead
        // of free-floating cards over the sheet background.
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Dimensions.radius.medium
            color: Colors.withAlpha(Colors.surfaceContainerLowest, 0.5)
            border.width: 1
            border.color: Colors.withAlpha(Colors.outlineVariant, 0.14)
            clip: true

            // A ListView keeps only the delegates around the viewport alive.
            // The Repeater built every card the moment the sheet opened, and an
            // animating marquee costs ~2 % CPU per card, so a long history paid
            // for all fifty at once.
            ListView {
                id: listFlick

                anchors.fill: parent
                anchors.margins: 4
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // The gap lives inside each visible row (see listGap), so the
                // folded-in group members that are not laid out add no holes.
                spacing: 0
                // A row is ~58 px, so 120 px keeps two rows of slack above
                // and below the viewport. A wheel notch or a keyboard scroll
                // then lands on ready delegates instead of flashing an empty
                // row, while only a handful of rows exist at once.
                cacheBuffer: 120
                model: NotificationService.history

                // Kept at rest while idle so the list never pays for a fade it
                // does not use; the clear-all wipe fades and shrinks the rows
                // before the history is emptied and the empty state fades in.
                opacity: root.clearing ? 0 : 1
                scale: root.clearing ? 0.98 : 1.0
                transformOrigin: Item.Center

                Behavior on opacity {
                    NumberAnimation {
                        duration: Motion.listExit
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.emphasizedAccelerateCurve
                    }
                }

                Behavior on scale {
                    NumberAnimation {
                        duration: Motion.listExit
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.emphasizedAccelerateCurve
                    }
                }

                delegate: NotificationHistoryCard {
                    required property int index

                    width: ListView.view.width
                    // `modal` stays true through the close animation, so
                    // the marquee does not freeze mid-slide.
                    animationActive: root.modal
                    listGap: root.listSpacing
                    leader: root.isLeader(index)
                    // A run of adjacent entries from one app renders once,
                    // with the rest folded into the leader until expanded.
                    group: leader ? root.groupAt(index) : []
                    expanded: root.isRunExpanded(group)
                    onToggleGroup: root.toggleRun(group)
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: 8
                visible: NotificationService.history.count === 0
                opacity: NotificationService.history.count === 0 ? 1.0 : 0.0
                scale: NotificationService.history.count === 0 ? 1.0 : 0.96

                Behavior on opacity {
                    NumberAnimation {
                        duration: root.clearing ? Motion.listExit : Motion.listEnter
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.standardDecelerateCurve
                    }
                }

                Behavior on scale {
                    NumberAnimation {
                        duration: root.clearing ? Motion.listExit : Motion.listEnter
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.emphasizedDecelerateCurve
                    }
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Icons.notificationsNone
                    color: Colors.withAlpha(Colors.onSurfaceVariant, 0.55)
                    font.family: Typography.iconFont
                    font.pixelSize: 28
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "No notifications yet"
                    color: Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                }
            }
        }
    }
}

