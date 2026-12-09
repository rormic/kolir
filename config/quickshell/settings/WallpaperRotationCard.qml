import QtQuick
import QtQuick.Layouts
import "../bar/components"
import "../services"
import "../theme"

// Automatic wallpaper rotation card at the bottom of the Appearance page.
// The schedule is owned by WallpaperRotationService; this card only renders it
// and forwards the choices. A chip click also enables rotation, so "turn it on
// and pick 30 min" stays a single gesture.
Rectangle {
    id: root

    // Settings is open and this page is the visible one: the library summary
    // is refreshed then, not on every page the user visits.
    property bool pageActive: false

    // The theme filter only shapes an automatic pick, so it reads as disabled
    // while rotation itself is off instead of pretending to do something.
    readonly property bool themeFilterActive: WallpaperRotationService.enabled

    implicitHeight: content.implicitHeight + 24
    radius: Dimensions.radius.medium
    color: Colors.surfaceContainerHigh
    border.width: 1
    border.color: Colors.withAlpha(Colors.outlineVariant, 0.22)

    function refreshStatus() {
        if (root.pageActive)
            WallpaperRotationService.refreshStatus();
    }

    Component.onCompleted: root.refreshStatus()
    onPageActiveChanged: root.refreshStatus()

    ColumnLayout {
        id: content

        anchors {
            fill: parent
            margins: 12
        }
        spacing: 10

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 36
                Layout.preferredHeight: 36
                Layout.alignment: Qt.AlignVCenter
                radius: Dimensions.radius.small + 2
                color: WallpaperRotationService.enabled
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
                    text: Icons.wallpaper
                    color: WallpaperRotationService.enabled
                        ? Colors.onPrimaryContainer
                        : Colors.onSurfaceVariant
                    font.family: Typography.iconFont
                    font.pixelSize: Dimensions.icon.large
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: "Random wallpapers"
                    color: Colors.onSurface
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.bodyMedium
                    font.weight: Typography.weight.medium
                }

                Text {
                    Layout.fillWidth: true
                    text: WallpaperRotationService.statusText
                    color: WallpaperRotationService.lastError !== ""
                        && WallpaperRotationService.enabled
                        && !WallpaperRotationService.running
                        ? Colors.error
                        : WallpaperRotationService.enabled
                            ? Colors.primary
                            : Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                    elide: Text.ElideRight
                }
            }

            // «Change now»: manual intent bypasses the CPU gate, so a paused
            // schedule can still be advanced on demand.
            IconButton {
                Layout.alignment: Qt.AlignVCenter
                icon: Icons.refresh
                iconSize: Dimensions.icon.medium
                visible: WallpaperRotationService.enabled
                onClicked: WallpaperRotationService.triggerNow()
            }

            Toggle {
                Layout.alignment: Qt.AlignVCenter
                checked: WallpaperRotationService.enabled
                onToggled: value => WallpaperRotationService.setEnabled(value)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: WallpaperRotationService.intervals

                delegate: Rectangle {
                    id: chip

                    required property var modelData

                    readonly property bool selected: WallpaperRotationService.enabled
                        && WallpaperRotationService.intervalMinutes === chip.modelData
                    readonly property bool hovered: chipMouse.containsMouse

                    implicitWidth: chipLabel.implicitWidth + 16
                    implicitHeight: 24
                    radius: Dimensions.radius.full
                    color: Colors.surfaceContainerHighest
                    border.width: 1
                    border.color: chip.selected
                        ? Colors.withAlpha(Colors.primary, 0.7)
                        : chip.hovered
                            ? Colors.withAlpha(Colors.primary, 0.45)
                            : Colors.withAlpha(Colors.outlineVariant, 0.25)

                    Behavior on color {
                        ColorAnimation {
                            duration: Motion.hover
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.standardDecelerateCurve
                        }
                    }
                    Behavior on border.color {
                        ColorAnimation {
                            duration: Motion.hover
                            easing.type: Easing.Bezier
                            easing.bezierCurve: Motion.standardDecelerateCurve
                        }
                    }

                    StateLayer {
                        shown: chip.selected || chip.hovered
                        strength: chip.selected ? 0.22 : 0.12
                    }

                    Text {
                        id: chipLabel

                        anchors.centerIn: parent
                        text: WallpaperRotationService.intervalLabel(chip.modelData)
                        color: chip.selected
                            ? Colors.primary
                            : chip.hovered
                                ? Colors.primary
                                : Colors.onSurfaceVariant
                        font.family: Typography.barFont
                        font.pixelSize: Typography.size.labelSmall
                        font.weight: Typography.weight.medium
                    }

                    MouseArea {
                        id: chipMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            WallpaperRotationService.setInterval(chip.modelData);
                            // Choosing a rhythm turns rotation on: no second
                            // trip to the switch for the common first setup.
                            if (!WallpaperRotationService.enabled)
                                WallpaperRotationService.setEnabled(true);
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: "Match the theme"
                    color: root.themeFilterActive
                        ? Colors.onSurface
                        : Colors.withAlpha(Colors.onSurface, 0.38)
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                    font.weight: Typography.weight.medium
                }

                Text {
                    Layout.fillWidth: true
                    // Dark theme gets dark wallpapers; the library summary sits
                    // in the same line instead of costing another row.
                    text: WallpaperRotationService.libraryText !== ""
                        ? WallpaperRotationService.libraryText
                        : "Dark theme → dark wallpapers"
                    color: root.themeFilterActive
                        ? Colors.onSurfaceVariant
                        : Colors.withAlpha(Colors.onSurfaceVariant, 0.5)
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                    elide: Text.ElideRight
                }
            }

            Toggle {
                Layout.alignment: Qt.AlignVCenter
                checked: WallpaperRotationService.matchTheme
                interactive: root.themeFilterActive
                onToggled: value => WallpaperRotationService.setMatchTheme(value)
            }
        }
    }
}
