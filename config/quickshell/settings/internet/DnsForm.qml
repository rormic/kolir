pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../../theme"
import "../../bar/components"

// Inline editor for the manual DNS servers of one NetworkManager connection
// profile, shared by the Wi-Fi, Ethernet and VPN cards. The owning controller
// runs nmcli and owns the error text; this form only collects the list and
// reports what the user asked for.
//
// `Automatic` clears the manual list, `Save` writes what is typed and an empty
// field is the same as automatic. It reveals like the QR card (container first,
// content fading in after it) so the card around it grows instead of jumping.
Rectangle {
    id: root

    property bool open: false
    // Current manual list, comma separated; empty means automatic.
    property string value: ""
    property bool busy: false
    property string error: ""
    // Extra line under the default hint (for example "Reconnect the tunnel to
    // apply." for an active VPN profile).
    property string hint: ""

    property real reveal: 0
    property real contentOpacity: 0
    readonly property real bodyHeight: formColumn.implicitHeight + 24

    signal saveRequested(string servers)
    signal automaticRequested()
    signal cancelRequested()

    Layout.fillWidth: true
    Layout.preferredHeight: root.reveal * root.bodyHeight
    visible: root.open || root.reveal > 0.001
    clip: true
    radius: Dimensions.radius.medium
    color: Colors.withAlpha(Colors.surfaceContainerLowest, 0.5)
    border.width: 1
    border.color: Colors.withAlpha(Colors.outlineVariant, 0.14)

    Component.onCompleted: {
        root.reveal = root.open ? 1 : 0;
        root.contentOpacity = root.open ? 1 : 0;
    }

    onOpenChanged: {
        if (root.open) {
            dnsField.text = root.value;
            Qt.callLater(() => dnsField.forceFocus());
        } else {
            dnsField.text = "";
        }
        root.animate();
    }

    function animate() {
        const opening = root.open;

        revealAnim.stop();
        revealAnim.from = root.reveal;
        revealAnim.to = opening ? 1 : 0;
        revealAnim.duration = opening ? Motion.durationMedium2 : Motion.durationShort4;
        revealAnim.easing.bezierCurve = opening
            ? Motion.emphasizedCurve
            : Motion.emphasizedAccelerateCurve;
        revealAnim.start();

        fadeAnim.stop();
        if (opening) {
            fadeDelay.interval = Math.round(Motion.durationMedium2 * 0.25);
            fadeDelay.restart();
        } else {
            fadeAnim.from = root.contentOpacity;
            fadeAnim.to = 0;
            fadeAnim.duration = Motion.durationShort3;
            fadeAnim.easing.bezierCurve = Motion.standardAccelerateCurve;
            fadeAnim.start();
        }
    }

    Timer {
        id: fadeDelay

        onTriggered: {
            fadeAnim.from = root.contentOpacity;
            fadeAnim.to = root.open ? 1 : 0;
            fadeAnim.duration = Motion.durationShort3;
            fadeAnim.easing.bezierCurve = Motion.standardDecelerateCurve;
            fadeAnim.start();
        }
    }

    NumberAnimation {
        id: revealAnim

        target: root
        property: "reveal"
    }

    NumberAnimation {
        id: fadeAnim

        target: root
        property: "contentOpacity"
    }

    ColumnLayout {
        id: formColumn

        anchors { top: parent.top; left: parent.left; right: parent.right; margins: 12 }
        spacing: 8
        opacity: root.contentOpacity

        Text {
            Layout.fillWidth: true
            text: "DNS servers"
            color: Colors.onSurface
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelMedium
            font.weight: Typography.weight.medium
        }

        TextField {
            id: dnsField

            Layout.fillWidth: true
            placeholder: "1.1.1.1, 2606:4700:4700::1111"
            invalid: root.error !== ""
            onAccepted: root.saveRequested(dnsField.text)
            onCanceled: root.cancelRequested()
        }

        Text {
            Layout.fillWidth: true
            text: "Comma or space separated. Empty means automatic."
                + (root.hint !== "" ? " " + root.hint : "")
            color: Colors.onSurfaceVariant
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelSmall
            wrapMode: Text.Wrap
        }

        Text {
            Layout.fillWidth: true
            visible: root.error !== ""
            text: root.error
            color: Colors.error
            font.family: Typography.barFont
            font.pixelSize: Typography.size.labelSmall
            wrapMode: Text.Wrap
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                id: autoButton

                Layout.preferredWidth: autoLabel.implicitWidth + 20
                Layout.preferredHeight: 30
                radius: Dimensions.radius.full
                color: "transparent"
                border.width: 1
                border.color: Colors.withAlpha(Colors.outlineVariant, 0.4)
                opacity: root.busy ? 0.6 : 1.0

                Text {
                    id: autoLabel

                    anchors.centerIn: parent
                    text: "Automatic"
                    color: Colors.onSurface
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.automaticRequested()
                }
            }

            Item { Layout.fillWidth: true }

            Rectangle {
                Layout.preferredWidth: cancelLabel.implicitWidth + 20
                Layout.preferredHeight: 30
                radius: Dimensions.radius.full
                color: "transparent"
                border.width: 1
                border.color: Colors.withAlpha(Colors.outlineVariant, 0.4)

                Text {
                    id: cancelLabel

                    anchors.centerIn: parent
                    text: "Cancel"
                    color: Colors.onSurface
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.cancelRequested()
                }
            }

            Rectangle {
                Layout.preferredWidth: saveLabel.implicitWidth + 20
                Layout.preferredHeight: 30
                radius: Dimensions.radius.full
                color: Colors.primary
                opacity: root.busy ? 0.7 : 1.0

                Text {
                    id: saveLabel

                    anchors.centerIn: parent
                    text: root.busy ? "Saving…" : "Save"
                    color: Colors.onPrimary
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                    font.weight: Typography.weight.medium
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.busy
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.saveRequested(dnsField.text)
                }
            }
        }
    }
}
