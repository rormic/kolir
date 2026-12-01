import QtQuick
import QtQuick.Layouts
import "../../../theme"
import ".."

// One application in the sound sheet's mixer. The caller groups the pactl
// sink-inputs by application, so the row shows one shared level and applies it
// to every stream behind the group. A paused (corked) group stays interactive,
// just dimmed; the slider keeps a local position while the pointer is down so
// the 150 ms subscriber refresh cannot fight the drag.
Rectangle {
    id: root

    property string groupKey: ""
    property string title: ""
    property string subtitle: ""
    property string iconName: ""
    property int level: 0
    property bool muted: false
    property bool corked: false
    // Ceiling of the row slider; the mixer passes AudioService.maxVolume so an
    // application can be boosted past unity gain like the output device.
    property real maxValue: 100

    signal muteClicked(string key)
    signal volumeMoved(string key, real value)
    signal volumeDragStarted(string key, real value)
    signal volumeDragUpdated(string key, real value)
    signal volumeWheelMoved(string key, real value)

    property bool dragging: false
    property real dragValue: 0

    readonly property int displayVolume: root.dragging
        ? Math.round(root.dragValue)
        : root.level

    implicitHeight: 82
    radius: Dimensions.radius.small
    color: "transparent"
    opacity: root.corked ? 0.6 : 1.0

    HoverHandler {
        id: rowHover
    }

    StateLayer {
        shown: rowHover.hovered
        tint: Colors.onSurface
        strength: 0.08
    }

    Timer {
        id: settleTimer

        interval: 350
        repeat: false
        onTriggered: root.dragging = false
    }

    ColumnLayout {
        anchors {
            fill: parent
            margins: 6
        }
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                Layout.alignment: Qt.AlignVCenter
                radius: Dimensions.radius.small
                color: root.muted
                    ? Colors.surfaceContainerHighest
                    : Colors.primaryContainer

                Text {
                    anchors.centerIn: parent
                    visible: !appIcon.ready
                    text: Icons.apps
                    color: root.muted ? Colors.onSurfaceVariant : Colors.onPrimaryContainer
                    font.family: Typography.iconFont
                    font.pixelSize: Dimensions.icon.medium
                }

                AppIcon {
                    id: appIcon

                    anchors.centerIn: parent
                    // `application.icon_name` is usually a theme icon name; the
                    // app name is the fallback, because AppIcon resolves a
                    // desktop entry from a class like "Zen" better than from a
                    // binary like "zen-bin".
                    appClass: root.iconName !== "" ? root.iconName : root.title
                    iconSize: Dimensions.icon.extraLarge
                    fallbackIcon: ""
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 0

                Text {
                    Layout.fillWidth: true
                    text: root.title
                    color: Colors.onSurface
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.bodyMedium
                    font.weight: Typography.weight.medium
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: root.subtitle
                    color: Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                    elide: Text.ElideRight
                }
            }

            Text {
                Layout.alignment: Qt.AlignVCenter
                width: 38
                horizontalAlignment: Text.AlignRight
                text: root.muted ? "Mute" : (root.displayVolume + "%")
                color: root.muted ? Colors.error : Colors.onSurface
                font.family: Typography.barFont
                font.pixelSize: Typography.size.labelLarge
                font.weight: Typography.weight.bold
                elide: Text.ElideRight
            }

            MuteButton {
                Layout.preferredWidth: 28
                Layout.preferredHeight: 28
                Layout.alignment: Qt.AlignVCenter
                muted: root.muted
                mutedIcon: Icons.volumeOff
                normalIcon: Icons.volumeUp
                onClicked: root.muteClicked(root.groupKey)
            }
        }

        VolumeSlider {
            Layout.fillWidth: true
            springValue: true
            maxValue: root.maxValue
            value: root.dragging ? root.dragValue : root.level
            muted: root.muted
            onMoved: value => {
                root.dragValue = value;
                root.volumeMoved(root.groupKey, value);
                settleTimer.restart();
            }
            onDragStarted: value => {
                settleTimer.stop();
                root.dragging = true;
                root.dragValue = value;
                root.volumeDragStarted(root.groupKey, value);
            }
            onDragUpdated: value => {
                root.dragValue = value;
                root.volumeDragUpdated(root.groupKey, value);
            }
            onWheelMoved: value => {
                root.dragging = true;
                root.dragValue = value;
                root.volumeWheelMoved(root.groupKey, value);
                settleTimer.restart();
            }
        }
    }
}
