import QtQuick
import "../../theme"

// Material 3 Expressive slider: a thick capsule track split by a vertical
// handle, with a stop indicator dot at the end of the inactive track.
Item {
    id: slider

    property real value: 0
    // Upper end of the track. Audio sliders raise this above 100% (PipeWire
    // amplification), so the handle keeps a proportional position instead of
    // pinning at the right edge. Whenever maxValue is above 100, a unity tick
    // marks where the normal level sits.
    property real maxValue: 100
    property bool muted: false
    property bool interactive: true

    // Opt-in spring for the displayed value. The night-light temperature card
    // turns it on so presets, wheel steps and service updates settle with a
    // spring while a pointer drag still tracks one-to-one. Off by default: the
    // volume sheet keeps the direct track.
    //
    // The motion is Material 3 Expressive's default spatial spring (stiffness
    // 380, damping ratio 0.8), converted for Qt's 16 ms spring step in
    // Motion.qml. It is a spatial change (the handle moves), so the position
    // epsilon applies.
    property bool springValue: false

    readonly property real springForce: Motion.spatialSpring
    readonly property real springDamping: Motion.spatialSpringDamping
    readonly property real springEpsilon: Motion.springPositionEpsilon

    // What the track and the handle follow. `value` stays the input, so a
    // spring overshoot never feeds back into the owner or the service.
    property real shownValue: slider.value
    Behavior on shownValue {
        enabled: slider.springValue && !slider.dragging
        SpringAnimation {
            spring: slider.springForce
            damping: slider.springDamping
            epsilon: slider.springEpsilon
        }
    }

    signal moved(real value)
    signal dragStarted(real value)
    signal dragUpdated(real value)
    signal wheelMoved(real value)

    implicitHeight: slider.preferredHeight
    implicitWidth: slider.preferredWidth
    opacity: slider.interactive ? 1.0 : slider.disabledOpacity

    readonly property int preferredHeight: 32
    readonly property int preferredWidth: 200
    readonly property real disabledOpacity: 0.45
    readonly property int wheelStep: 2
    readonly property int trackHeight: 16
    readonly property int handleWidth: 4
    readonly property int handleHeight: 24
    readonly property int gap: 4
    readonly property int dotSize: 4
    readonly property int dotInset: 6

    readonly property real effectiveMax: slider.maxValue > 0 ? slider.maxValue : 100
    readonly property real clampedValue: Math.max(0, Math.min(slider.effectiveMax, slider.shownValue))

    // The pointer owns the handle while it is held, so the spring stays off
    // for that one gesture (wheel steps keep it).
    readonly property bool dragging: area.pressed

    // The handle travels between the two ends of the track, keeping half a
    // handle width of inset on each side.
    readonly property real travel: Math.max(0, slider.width - slider.handleWidth)
    readonly property real handleCenter: slider.handleWidth / 2
        + slider.travel * slider.clampedValue / slider.effectiveMax
    readonly property real handleX: slider.handleCenter - slider.handleWidth / 2

    readonly property real activeWidth: Math.max(0, slider.handleX - slider.gap)
    readonly property real inactiveStart: Math.min(slider.width, slider.handleX + slider.handleWidth + slider.gap)
    readonly property real inactiveWidth: Math.max(0, slider.width - slider.inactiveStart)

    readonly property color activeColor: slider.muted
        ? Colors.withAlpha(Colors.error, 0.8)
        : Colors.primary

    // Filled part of the track. Rounded on the left edge, flat on the handle
    // side so the split meets the gap cleanly.
    Rectangle {
        id: activeTrack

        x: 0
        y: (slider.height - height) / 2
        width: slider.activeWidth
        height: slider.trackHeight
        visible: width > 0
        color: slider.activeColor
        topLeftRadius: Math.min(slider.trackHeight / 2, width / 2)
        bottomLeftRadius: Math.min(slider.trackHeight / 2, width / 2)
        topRightRadius: 0
        bottomRightRadius: 0

        Behavior on color {
            ColorAnimation {
                duration: Motion.fade
                easing.type: Easing.Bezier
                easing.bezierCurve: Motion.standardDecelerateCurve
            }
        }
    }

    // Empty part of the track. Flat on the handle side, rounded on the far end.
    Rectangle {
        id: inactiveTrack

        x: slider.inactiveStart
        y: (slider.height - height) / 2
        width: slider.inactiveWidth
        height: slider.trackHeight
        visible: width > 0
        color: Colors.surfaceContainerHighest
        topLeftRadius: 0
        bottomLeftRadius: 0
        topRightRadius: Math.min(slider.trackHeight / 2, width / 2)
        bottomRightRadius: Math.min(slider.trackHeight / 2, width / 2)
    }

    // Unity mark for an extended slider: without it the handle position alone
    // no longer says where the normal 100% level sits. It sits under the handle,
    // so at exactly 100% the handle covers it.
    Rectangle {
        id: unityMark

        readonly property real center: slider.handleWidth / 2
            + slider.travel * 100 / slider.effectiveMax

        visible: slider.effectiveMax > 100
        x: center - width / 2
        y: (slider.height - height) / 2
        width: 2
        height: slider.trackHeight + 8
        radius: width / 2
        color: Colors.onSurfaceVariant
        opacity: 0.55
    }

    // The vertical handle sits in the gap between the two track halves.
    Rectangle {
        id: handle

        x: slider.handleX
        y: (slider.height - slider.handleHeight) / 2
        width: slider.handleWidth
        height: slider.handleHeight
        radius: slider.handleWidth / 2
        color: Colors.onSurface
    }

    // Stop indicator at the end of the inactive track.
    Rectangle {
        id: stopIndicator

        x: slider.width - slider.dotSize - slider.dotInset
        y: (slider.height - slider.dotSize) / 2
        width: slider.dotSize
        height: slider.dotSize
        radius: slider.dotSize / 2
        color: slider.activeColor
        opacity: 0.8
        visible: slider.inactiveWidth > slider.dotSize + slider.dotInset + 2
    }

    MouseArea {
        id: area

        anchors.fill: parent
        enabled: slider.interactive
        hoverEnabled: true
        cursorShape: slider.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
        // A slider inside a Flickable (the settings pages, the mixer rows) must
        // keep the drag itself instead of letting the ancestor scroll.
        preventStealing: true

        // Convert pointer X to a value using the handle's travel range, so
        // the handle center follows the cursor at both ends.
        function posToValue(mouseX) {
            const travel = slider.travel;
            if (travel <= 0)
                return 0;
            return Math.max(0, Math.min(slider.effectiveMax,
                (mouseX - slider.handleWidth / 2) / travel * slider.effectiveMax));
        }

        onPressed: mouse => {
            const v = area.posToValue(mouse.x);
            slider.value = v;
            slider.dragStarted(v);
        }

        onMouseXChanged: {
            if (!pressed)
                return;
            const v = area.posToValue(mouseX);
            slider.value = v;
            slider.dragUpdated(v);
        }

        onWheel: wheel => {
            if (!slider.interactive)
                return;
            const delta = wheel.angleDelta.y;
            if (delta === 0)
                return;
            const step = slider.wheelStep;
            const next = Math.max(0, Math.min(slider.effectiveMax,
                slider.value + (delta > 0 ? step : -step)));
            wheel.accepted = true;
            slider.value = next;
            slider.wheelMoved(next);
        }

        onReleased: mouse => {
            const v = area.posToValue(mouse.x);
            slider.value = v;
            slider.moved(v);
        }
    }
}
