pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import ".."
import "../../theme"
import "../../bar/components"

// The QR code of the connected Wi-Fi network, revealed by the icon in the
// card's summary row. Rendering only — the page's NetworkController reads the
// secret from NetworkManager and runs the encoder — so the Wi-Fi card stays a
// summary of the link.
//
// The card keeps one 208 px stage for every state, so opening it does not jump
// while the password is being read and the code is being built, and it reveals
// with the M3 expand: the container grows from zero on the emphasized
// decelerate curve while the content fades in just after it, and closes the
// other way (content fades out first, container follows). The content is
// anchored to the top instead of being stretched, so nothing is squashed while
// the height animates — the card clips it, exactly like the sound sheet's
// device rows.
Rectangle {
    id: root

    property bool open: false

    // "idle" | "loading" | "ready" | "password" | "enterprise" | "error"
    property string shareState: "idle"
    // {"matrix": [...], "version": n, "ecc": "M"} while ready.
    property var shareCode: null
    property string shareError: ""

    // Container height, 0 (closed) … 1 (open), and the content fade that
    // trails it. Both are driven by the animations below.
    property real reveal: 0
    property real contentOpacity: 0

    signal passwordSubmitted(string password)
    signal retryRequested()

    readonly property bool ready: root.shareState === "ready"
    readonly property bool failed: root.shareState === "error" || root.shareState === "enterprise"
    // Measured with the content anchored to the top, so it is the same while
    // the container is still closed.
    readonly property real bodyHeight: panelCol.implicitHeight + 24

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
        if (!root.open) {
            passwordField.text = "";
            passwordField.shown = false;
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
            // Let the container start first, then fade the content into it.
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
        id: panelCol

        anchors { top: parent.top; left: parent.left; right: parent.right; margins: 12 }
        spacing: 8
        opacity: root.contentOpacity

        Item {
            id: stage

            Layout.fillWidth: true
            Layout.preferredHeight: 208

            WifiQrCode {
                anchors.centerIn: parent
                width: 208
                height: 208
                matrix: root.shareCode ? root.shareCode.matrix : []
                // The code crossfades over the spinner once it is built, so a
                // finished helper does not swap the stage in one frame.
                opacity: root.ready ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: Motion.fade
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.standardDecelerateCurve
                    }
                }
            }

            // Reading the secret and encoding it are two short processes; the
            // spinner covers both.
            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 24
                spacing: 8
                visible: opacity > 0.001
                opacity: root.shareState === "loading" || root.shareState === "idle" ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        duration: Motion.fade
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.standardDecelerateCurve
                    }
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: Icons.refresh
                    color: Colors.primary
                    font.family: Typography.iconFont
                    font.pixelSize: Dimensions.icon.extraLarge

                    RotationAnimation on rotation {
                        from: 0; to: 360; duration: Motion.spin
                        loops: Animation.Infinite
                        running: root.shareState === "loading"
                    }
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: "Preparing the code…"
                    color: Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                }
            }

            // NetworkManager can hold a password the session may not read (a
            // system-owned profile without polkit rights), and a typed one is
            // also the way to share a network whose secret was changed
            // elsewhere. Either way the code is built from what the user types
            // here.
            ColumnLayout {
                anchors.fill: parent
                anchors.topMargin: 4
                anchors.bottomMargin: 4
                spacing: 8
                visible: root.shareState === "password"

                Text {
                    Layout.fillWidth: true
                    text: root.shareError
                    color: Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                    wrapMode: Text.Wrap
                }

                PasswordField {
                    id: passwordField

                    property bool shown: false

                    placeholder: "Wi-Fi password"
                    showPassword: passwordField.shown
                    onVisibilityToggled: passwordField.shown = !passwordField.shown
                    onSubmitRequested: root.passwordSubmitted(passwordField.text)
                }

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: showText.implicitWidth + 24
                    Layout.preferredHeight: 30
                    radius: Dimensions.radius.full
                    color: Colors.primary
                    opacity: passwordField.text ? 1.0 : 0.6

                    Text {
                        id: showText

                        anchors.centerIn: parent
                        text: "Show the code"
                        color: Colors.onPrimary
                        font.family: Typography.barFont
                        font.pixelSize: Typography.size.labelMedium
                        font.weight: Typography.weight.medium
                    }

                    MouseArea {
                        anchors.fill: parent
                        enabled: !!passwordField.text
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.passwordSubmitted(passwordField.text)
                    }
                }
            }

            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 24
                spacing: 8
                visible: root.failed

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: Icons.warning
                    color: Colors.error
                    font.family: Typography.iconFont
                    font.pixelSize: Dimensions.icon.extraLarge
                }

                Text {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: root.shareError
                    color: Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                    wrapMode: Text.Wrap
                }

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: retryText.implicitWidth + 24
                    Layout.preferredHeight: 30
                    visible: root.shareState === "error"
                    radius: Dimensions.radius.full
                    color: "transparent"
                    border.width: 1
                    border.color: Colors.withAlpha(Colors.outlineVariant, 0.4)

                    Text {
                        id: retryText

                        anchors.centerIn: parent
                        text: "Try again"
                        color: Colors.onSurface
                        font.family: Typography.barFont
                        font.pixelSize: Typography.size.labelMedium
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.retryRequested()
                    }
                }
            }
        }
    }
}
