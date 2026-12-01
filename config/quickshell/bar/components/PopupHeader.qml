import QtQuick
import QtQuick.Layouts
import "../../theme"

// Title block shared by the embedded sheets: a bold title with an optional
// status line. The sheet owns the surrounding layout and height.
ColumnLayout {
    id: root

    property string title: ""
    property string subtitle: ""
    property color subtitleColor: Colors.onSurfaceVariant

    spacing: 2

    Text {
        Layout.fillWidth: true
        text: root.title
        color: Colors.onSurface
        font.family: Typography.barFont
        font.pixelSize: Typography.size.titleLarge
        font.weight: Typography.weight.bold
        elide: Text.ElideRight
    }

    // A sheet without a status line must not reserve one: an invisible Text is
    // ignored by the layout, so the title keeps the whole block.
    Text {
        Layout.fillWidth: true
        visible: root.subtitle !== ""
        text: root.subtitle
        color: root.subtitleColor
        font.family: Typography.barFont
        font.pixelSize: Typography.size.labelSmall
        elide: Text.ElideRight
    }
}
