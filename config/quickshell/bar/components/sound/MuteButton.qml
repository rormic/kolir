import QtQuick
import "../../../theme"
import ".."

// 28 px circular mute toggle shared by the sound sheet's device cards and its
// application rows: a themed glyph in a hairline ring that turns error-red
// while muted. The caller owns the layout slot and the action.
Rectangle {
    id: root

    property bool muted: false
    property bool interactive: true
    property string mutedIcon: Icons.volumeOff
    property string normalIcon: Icons.volumeUp

    signal clicked()

    readonly property bool hovered: hover.hovered

    implicitWidth: 28
    implicitHeight: 28
    radius: Dimensions.radius.full
    color: Colors.surfaceContainerLowest
    border.width: 1
    border.color: root.muted
        ? Colors.withAlpha(Colors.error, 0.7)
        : root.hovered
            ? Colors.withAlpha(Colors.primary, 0.6)
            : Colors.withAlpha(Colors.outlineVariant, 0.35)
    opacity: root.interactive ? 1.0 : 0.45

    Behavior on border.color {
        ColorAnimation {
            duration: Motion.color
            easing.type: Easing.Bezier
            easing.bezierCurve: Motion.standardDecelerateCurve
        }
    }

    StateLayer {
        shown: root.hovered
        strength: 0.16
    }

    Text {
        anchors.centerIn: parent
        text: root.muted ? root.mutedIcon : root.normalIcon
        color: root.muted ? Colors.error : Colors.onSurface
        font.family: Typography.iconFont
        font.pixelSize: Dimensions.icon.small + 2
    }

    HoverHandler {
        id: hover
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.interactive
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
