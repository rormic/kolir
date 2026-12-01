import QtQuick
import "../../services"
import "../../theme"

// Compact keyboard layout label, used inside the clock pill.
//
// The state lives in LayoutService, which the bottom-center layout OSD reads
// too, so the chip and the OSD always spell the layout the same way. The label
// only exists when the keyboard actually has something to switch between: a
// single-layout setup has no state worth drawing, so the whole item (and the
// Clock's separator before it) disappears. `layoutCount` starts at 0 (unknown)
// and fills from the first `hyprctl devices` read, which is why a multi-layout
// machine sees the label appear once that read lands instead of a single-layout
// machine flashing it for a frame.
Item {
    id: root

    implicitWidth: label.implicitWidth
    implicitHeight: label.implicitHeight
    visible: root.layoutCount > 1

    // Kept as properties so Clock.qml can gate its separator without knowing
    // about the service.
    readonly property string layoutName: LayoutService.activeLabel
    readonly property int layoutCount: LayoutService.count

    Text {
        id: label
        anchors.centerIn: parent
        text: root.layoutName
        color: Colors.onSurfaceVariant
        font.family: Typography.barFont
        font.pixelSize: Typography.size.labelSmall
        font.weight: Typography.weight.bold
    }
}
