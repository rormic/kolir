import QtQuick
import "../theme"
import "../bar/components"

// Shared header for the settings subpages: back button and title. There is no
// divider; the row sits above the sheet's content inset so the title does not
// float in the shoulder gap, and the page content follows it directly.
Item {
    id: root

    signal back()

    property string title: ""
    property int topInset: 0
    // How far the row rises above the sheet's content inset. The back button
    // is 40 px tall, so the header only needs that much room below the row.
    readonly property int lift: 16

    anchors {
        top: parent.top
        left: parent.left
        right: parent.right
        topMargin: Math.max(0, root.topInset - root.lift)
    }
    height: 40

    IconButton {
        id: backButton

        anchors {
            left: parent.left
            leftMargin: 8
            verticalCenter: parent.verticalCenter
        }
        icon: Icons.arrowBack
        iconSize: Dimensions.icon.medium
        onClicked: root.back()
    }

    Text {
        anchors {
            left: backButton.right
            leftMargin: 2
            verticalCenter: parent.verticalCenter
        }
        text: root.title
        color: Colors.onSurface
        font.family: Typography.barFont
        font.pixelSize: Typography.size.titleLarge
        font.weight: Typography.weight.bold
    }
}
