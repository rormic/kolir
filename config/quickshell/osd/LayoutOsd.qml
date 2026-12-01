pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "../services"
import "../theme"

// Bottom-center keyboard-layout OSD.
//
// The pill lists every layout the main keyboard can switch between and one
// primary capsule travels between them exactly like the workspace capsule in
// the bar: each layout is a cell, the leading edge of the capsule crosses the
// gap first and the trailing edge closes later, so a switch reads as one
// travelling light instead of a chip jumping from side to side. While the pill
// is hidden the capsule keeps resting on the previous layout, so the travel is
// the story of the switch the user just made.
Scope {
    Connections {
        target: LayoutService

        function onSwitched() {
            osd.show();
        }
    }

    OsdPanel {
        id: osd

        layerNamespace: "layout-osd"

        // The body owns the pill width so the OSD grows with the number of
        // layouts instead of always reserving the volume OSD's 200 px.
        implicitWidth: body.implicitWidth

        Item {
            id: body

            // Fills the pill: the row below is centred on the pill, not on a
            // zero-sized item, which is what keeps the capsule on the strip
            // instead of hanging above it.
            anchors.fill: parent

            readonly property int cellWidth: 38
            readonly property int cellHeight: 26
            readonly property int pillWidth: 30
            readonly property int pillHeight: 24
            readonly property int pillInset: (cellWidth - pillWidth) / 2
            // The cells carry their own inset, so a small padding is all the
            // pill needs to read as a capsule around them.
            readonly property int padHorizontal: 12

            implicitWidth: 2 * padHorizontal + cells.implicitWidth

            Item {
                id: cells

                // Skip the travel on the first known index (shell start, or
                // the first switch of a session): there is no previous cell
                // worth travelling from, so the capsule appears in place.
                property bool settledOnce: false
                // Cell the capsule currently targets.
                property int lastIndex: 0
                // Glow lag behind the capsule while it travels, in pixels.
                // Negative trails a rightward move.
                property real trail: 0

                // Centred on the pill: without this the row sits at the pill's
                // left edge and the padding shows up as dead space on the right.
                anchors.centerIn: parent
                implicitWidth: layoutRow.implicitWidth
                implicitHeight: layoutRow.implicitHeight

                Behavior on trail {
                    NumberAnimation {
                        duration: Motion.durationShort2
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.standardDecelerateCurve
                    }
                }

                function applyIndex(index, animate) {
                    if (index < 0)
                        return;

                    const nextLeft = index * body.cellWidth + body.pillInset;
                    const nextRight = nextLeft + body.pillWidth;

                    if (!cells.settledOnce || !animate) {
                        cells.settledOnce = true;
                        cells.lastIndex = index;
                        leadAnim.stop();
                        trailAnim.stop();
                        cells.trail = 0;
                        thumb.leftEdge = nextLeft;
                        thumb.rightEdge = nextRight;
                        return;
                    }

                    if (index === cells.lastIndex)
                        return;

                    const distance = Math.abs(index - cells.lastIndex);
                    const movingRight = index > cells.lastIndex;
                    const duration = Math.min(400, Motion.workspace + (distance - 1) * 24);
                    const leadDuration = Math.max(90, Math.round(duration * 0.55));
                    const trailDelay = Math.round(duration * 0.12);

                    // Retarget both edges from their current values, so a
                    // second switch during a travel continues from where the
                    // capsule is instead of jumping back to a stale edge.
                    leadAnim.stop();
                    trailAnim.stop();

                    leadAnim.property = movingRight ? "rightEdge" : "leftEdge";
                    leadAnim.to = movingRight ? nextRight : nextLeft;
                    leadAnim.duration = leadDuration;

                    trailMove.property = movingRight ? "leftEdge" : "rightEdge";
                    trailMove.to = movingRight ? nextLeft : nextRight;
                    trailMove.duration = Math.max(80, duration - trailDelay);
                    trailPause.duration = trailDelay;

                    leadAnim.start();
                    trailAnim.start();

                    cells.trail = movingRight ? -5 : 5;
                    cells.lastIndex = index;
                }

                Component.onCompleted: cells.applyIndex(LayoutService.activeIndex, false)

                Connections {
                    target: LayoutService

                    function onActiveIndexChanged() {
                        cells.applyIndex(LayoutService.activeIndex, true);
                    }
                }

                // The single highlight. Declared before the row so the
                // labels stay on top while the capsule passes underneath.
                Item {
                    id: thumb

                    // Defined by its two edges rather than a centre and a
                    // fixed width: the lead/trail effect stretches it across
                    // the gap and then closes it onto the destination cell.
                    property real leftEdge: body.pillInset
                    property real rightEdge: body.pillInset + body.pillWidth

                    readonly property real stretch: Math.max(0, width - body.pillWidth)
                    // A capsule spanning several cells thins its halo, so a
                    // long jump does not paint a solid beam over the row.
                    readonly property real glowFade: 1 - Math.min(0.45, stretch * 0.004)

                    x: leftEdge
                    y: (cells.height - height) / 2
                    width: rightEdge - leftEdge
                    height: body.pillHeight
                    visible: LayoutService.activeIndex >= 0

                    // Neon glow layer 1 (outermost, most diffuse)
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.horizontalCenterOffset: cells.trail
                        anchors.verticalCenter: parent.verticalCenter
                        width: thumb.width + 10
                        height: thumb.height + 3
                        radius: height / 2
                        color: Colors.withAlpha(Colors.primary, 0.07)
                        opacity: thumb.glowFade
                    }

                    // Neon glow layer 2
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.horizontalCenterOffset: cells.trail
                        anchors.verticalCenter: parent.verticalCenter
                        width: thumb.width + 4
                        height: thumb.height + 1
                        radius: height / 2
                        color: Colors.withAlpha(Colors.primary, 0.13)
                        opacity: thumb.glowFade
                    }

                    // Main indicator
                    Rectangle {
                        anchors.fill: parent
                        radius: height / 2
                        color: Colors.withAlpha(Colors.primaryContainer, 0.85)
                    }
                }

                Row {
                    id: layoutRow
                    anchors.centerIn: parent
                    spacing: 0

                    Repeater {
                        model: LayoutService.layouts

                        delegate: Item {
                            id: layoutCell

                            required property int index
                            required property var modelData

                            // True while the travelling capsule covers this
                            // cell's centre, so the label flips to the
                            // on-primary ink as the light passes over it.
                            readonly property bool underThumb: {
                                const center = (layoutCell.index + 0.5) * body.cellWidth;
                                return center >= thumb.leftEdge && center <= thumb.rightEdge;
                            }

                            implicitWidth: body.cellWidth
                            implicitHeight: body.cellHeight

                            Text {
                                anchors.centerIn: parent
                                text: layoutCell.modelData.label
                                color: layoutCell.underThumb
                                    ? Colors.onPrimaryContainer
                                    : Colors.withAlpha(Colors.onSurfaceVariant, 0.85)
                                font.family: Typography.barFont
                                font.pixelSize: Typography.size.labelSmall
                                font.weight: Typography.weight.bold

                                Behavior on color {
                                    ColorAnimation {
                                        duration: Motion.color
                                        easing.type: Motion.themeEasing
                                        easing.bezierCurve: Motion.themeCurve
                                    }
                                }
                            }
                        }
                    }
                }

                // The outline rides above the labels so an ink-flipped
                // numeral can never hide the selection edge.
                Rectangle {
                    x: thumb.leftEdge - 1
                    y: thumb.y - 1
                    width: thumb.width + 2
                    height: thumb.height + 2
                    radius: height / 2
                    color: "transparent"
                    border.width: 1
                    border.color: Colors.primary
                    visible: thumb.visible
                }

                // Declared after the thumb so the targets already exist. The
                // leading edge runs first; the trailing edge holds the
                // capsule stretched for a beat and then closes it.
                NumberAnimation {
                    id: leadAnim
                    target: thumb
                    property: "rightEdge"
                    easing.type: Easing.Bezier
                    easing.bezierCurve: Motion.emphasizedDecelerateCurve
                }

                SequentialAnimation {
                    id: trailAnim

                    // `SequentialAnimation` is the animation that completes
                    // last; a child NumberAnimation inside it does not
                    // deliver its own `onFinished` here.
                    onFinished: cells.trail = 0

                    PauseAnimation { id: trailPause }

                    NumberAnimation {
                        id: trailMove
                        target: thumb
                        property: "leftEdge"
                        easing.type: Easing.Bezier
                        easing.bezierCurve: Motion.emphasizedCurve
                    }
                }
            }
        }
    }
}
