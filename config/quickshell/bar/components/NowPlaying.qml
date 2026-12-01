import QtQuick
import QtQuick.Shapes
import QtQuick.Layouts
import Quickshell.Io
import Quickshell.Widgets
import "../../theme"
import "media"
import "media/TrackText.js" as TrackText

// Now Playing: Material 3 expanding media island with a poured bar notch.
//
// A single morphing card that starts as a compact pill inside the bar strip
// and smoothly grows vertically downward into a full Android 13/14-style
// media card.  The notch frame (surfaceContainerLow) pours out of the bar
// strip in sync, wrapping the card with shoulder arcs and rounded corners.
//
// Stage 1 — Idle:   muted "No media" pill, no notch.
// Stage 2 — Playing: compact pill in the bar, track text + play button.
// Stage 3 — Hover:   the pill morphs into the expanded card below the bar.
//
// A left click on the capsule pauses or resumes playback instead of opening
// the island; the card opens on hover (and through the `media` IPC target), so
// the click is free for the transport. The capsule hit area also covers the
// bar-strip part of the expanded card, because the pointer is already there
// when hovering opens it.
Item {
    id: root

    // Set from Bar.qml. Named `shown` (not `enabled`) so it does not shadow
    // QQuickItem.enabled and disable every child handler.
    property bool shown: true
    property int slotWidth: 0

    // State 3 toggle
    property bool expanded: false

    MprisController {
        id: controller

        pollActive: root.visible
    }

    CoverPalette {
        id: coverPalette

        artUrl: controller.trackCoverUrl
        active: root.visible && root.hasPlayer && controller.trackCoverUrl !== ""
    }

    readonly property var player: controller.player
    readonly property bool hasPlayer: controller.hasPlayer
    readonly property bool interactive: controller.interactive
    readonly property string trackTitle: controller.trackTitle
    readonly property string trackArtist: controller.trackArtist
    readonly property string trackText: controller.trackText
    readonly property string trackCoverUrl: controller.trackCoverUrl

    // Idle state: no player or no active metadata
    readonly property bool idle: !hasPlayer || trackText === ""

    // A live broadcast. The controller confirms an "infinite" mpris:length
    // sentinel or, for a markerless YouTube live, a raw MPRIS Position frozen
    // at the live edge for 10 s with no usable duration. A missing length
    // alone is never LIVE, because Firefox/Zen drop it for ordinary videos too.
    readonly property bool liveTrack: !root.idle && controller.live

    // No duration has been exposed for this track yet. Hide the scrubber and
    // times instead of drawing a full bar with a "0:00" total; the length
    // usually arrives within a second, while a real broadcast is confirmed by
    // liveTrack above.
    readonly property bool lengthUnknown: !root.idle && !root.liveTrack
        && controller.length <= 0

    // Optimistic ratio while dragging the compact progress line (-1 = idle)
    property real compactDragProgress: -1
    readonly property real compactLineProgress: compactDragProgress >= 0
        ? compactDragProgress
        : controller.progress

    // 1: Idle, 2: Compact Playing, 3: Expanded Playing
    readonly property int stateIndex: idle ? 1 : (expanded ? 3 : 2)

    visible: shown

    // Dynamic cover palette with fallback to standard Colors
    readonly property bool paletteActive: coverPalette.paletteReady
    readonly property color foregroundColor: paletteActive
        ? coverPalette.containerTextColor
        : Colors.onSurface
    readonly property color accentColor: paletteActive
        ? coverPalette.accentColor
        : Colors.primary
    readonly property color accentTextColor: paletteActive
        ? coverPalette.accentTextColor
        : Colors.onPrimary
    readonly property color cardSurfaceColor: paletteActive
        ? coverPalette.containerColor
        : Colors.surfaceContainerHigh

    // Cover art source resolution
    readonly property string artSource: trackCoverUrl === ""
        ? ""
        : (trackCoverUrl.startsWith("/") ? "file://" + trackCoverUrl : trackCoverUrl)
    readonly property bool artReady: artSource !== "" && artImageCache.status === Image.Ready
    readonly property bool appIconReady: appIconCache.ready
    readonly property bool showNoteIcon: !artReady && !appIconReady

    // Hidden image / appIcon for status caching. It only exists so `artReady`
    // can watch an Image status, so decode it as a 1x1 thumbnail instead of the
    // full cover art.
    Image {
        id: artImageCache
        source: root.artSource
        sourceSize: Qt.size(1, 1)
        visible: false
    }

    // Texture size for the expanded cover. The cover provider hands out the
    // original artwork, so without a sourceSize the card decodes it at native
    // resolution (a 3000x3000 cover is ~36 MB of RGBA) while only the painted
    // card is visible. Derived from the fully expanded card, not the animated
    // height, so the texture is decoded once instead of on every expand frame.
    readonly property size expandedArtSize: Qt.size(
        Math.round((root.fixedWidth - 16) * Screen.devicePixelRatio),
        Math.round((Dimensions.control.height + root.expandedBodyHeight) * Screen.devicePixelRatio))

    AppIcon {
        id: appIconCache
        appClass: root.player ? root.player.desktopEntry : ""
        visible: false
    }

    // Fixed width: strictly constant so there is NEVER any horizontal resize
    readonly property int fixedWidth: Math.max(340, Math.min(380, root.slotWidth > 0 ? root.slotWidth : 350))
    implicitWidth: fixedWidth
    implicitHeight: Dimensions.bar.height + (expanded ? (expandedBodyHeight + 40) : Math.max(0, notchDrop))

    // Notch metrics
    readonly property int notchShoulderRadius: 16
    readonly property int notchBottomRadius: 20

    // How far the expanded card body extends below the bar strip
    readonly property int expandedBodyHeight: 126

    // Single fluid expand driver: 0.0 (compact pill) -> 1.0 (expanded card)
    property real expandProgress: 0.0
    readonly property real targetExpandProgress: (root.stateIndex === 3) ? 1.0 : 0.0

    onTargetExpandProgressChanged: expandProgress = targetExpandProgress

    // Island morph: one progress value drives the notch, radius and content
    // fades in sync. Opening uses the popup enter token, closing the shorter
    // exit token with the accelerating curve.
    Behavior on expandProgress {
        NumberAnimation {
            duration: root.expanded ? Motion.durationMedium2 : Motion.durationShort4
            easing.type: Easing.Bezier
            easing.bezierCurve: root.expanded
                ? Motion.emphasizedDecelerateCurve
                : Motion.emphasizedAccelerateCurve
        }
    }

    // The morphCard top y stays constant; height grows vertically downward.
    readonly property real cardY: (Dimensions.bar.height - Dimensions.control.height) / 2
    readonly property real cardHeight: Dimensions.control.height
        + root.expandProgress * root.expandedBodyHeight

    // The portion of the card that extends below the bar strip,
    // plus padding so the surfaceContainerLow frame is even on all sides.
    readonly property real notchDrop: Math.max(0,
        root.cardY + root.cardHeight - Dimensions.bar.height
        + 8 * root.expandProgress)
    readonly property real notchWidth: root.fixedWidth
    readonly property real notchX: root.x

    // Radius morphs from pill (half-height) to card corners
    readonly property real cardRadius: Dimensions.control.height / 2
        + root.expandProgress * (root.notchBottomRadius - Dimensions.control.height / 2)

    function openExpanded() {
        if (!root.idle) {
            root.expanded = true;
            root.forceActiveFocus();
        }
    }

    function closeExpanded() {
        root.expanded = false;
    }

    function toggleExpanded() {
        if (root.expanded)
            closeExpanded();
        else
            openExpanded();
    }

    IpcHandler {
        target: "media"

        function toggle() {
            root.toggleExpanded();
        }

        function open() {
            root.openExpanded();
        }

        function close() {
            root.closeExpanded();
        }
    }

    // Keeps the dragged compact ratio on screen until the player reports the
    // new position back.
    Timer {
        id: compactSeekReset

        interval: 700
        repeat: false
        onTriggered: root.compactDragProgress = -1
    }

    // If playback stops while expanded, collapse automatically. A short delay
    // keeps a transient MPRIS metadata gap (track change, a player briefly
    // dropping its metadata) from snapping the card shut.
    Timer {
        id: idleCloseTimer

        interval: 1200
        repeat: false
        onTriggered: {
            if (root.idle)
                root.closeExpanded();
        }
    }

    onIdleChanged: {
        if (root.idle && root.expanded)
            idleCloseTimer.restart();
        else
            idleCloseTimer.stop();
    }

    Keys.onEscapePressed: event => {
        if (root.expanded) {
            root.closeExpanded();
            event.accepted = true;
        }
    }

    // Hover zone covering the bar slot and the downward pour
    Item {
        id: hoverZone

        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
        }
        width: root.fixedWidth + root.notchShoulderRadius * 2
        // Cover the strip and the poured body, not the layout reserve below
        // the notch, so leaving the silhouette closes the card at once.
        height: Math.max(Dimensions.bar.height, root.notchDrop)
        z: 2

        HoverHandler {
            id: mainHover

            onHoveredChanged: {
                if (hovered) {
                    if (!root.idle)
                        root.expanded = true;
                } else if (!cardHover.hovered) {
                    // Leaving the island starts closing immediately.
                    root.expanded = false;
                }
            }
        }
    }

    // SVG Notch path dipping smoothly down from the bar line
    readonly property string notchSvgPath: {
        const w = root.fixedWidth;
        const h = Math.max(0, root.notchDrop);
        if (h <= 0.5)
            return "";

        const sr = root.notchShoulderRadius;
        const cr = root.notchBottomRadius;
        const scale = (sr + cr > h) ? (h / (sr + cr)) : 1.0;
        const safeSr = Math.max(1.0, Math.min(sr * scale, w / 4));
        const safeCr = Math.max(1.0, Math.min(cr * scale, w / 4));
        const yShoulder = safeSr;
        const yCornerStart = h - safeCr;

        return `M ${-safeSr.toFixed(2)} 0 `
            + `A ${safeSr.toFixed(2)} ${safeSr.toFixed(2)} 0 0 1 0 ${yShoulder.toFixed(2)} `
            + `V ${yCornerStart.toFixed(2)} `
            + `A ${safeCr.toFixed(2)} ${safeCr.toFixed(2)} 0 0 0 ${safeCr.toFixed(2)} ${h.toFixed(2)} `
            + `H ${(w - safeCr).toFixed(2)} `
            + `A ${safeCr.toFixed(2)} ${safeCr.toFixed(2)} 0 0 0 ${w.toFixed(2)} ${yCornerStart.toFixed(2)} `
            + `V ${yShoulder.toFixed(2)} `
            + `A ${safeSr.toFixed(2)} ${safeSr.toFixed(2)} 0 0 1 ${(w + safeSr).toFixed(2)} 0 `
            + `Z`;
    }

    // The poured notch shape (melts from bar with surfaceContainerLow)
    Shape {
        id: notchShape

        anchors {
            left: parent.left
            right: parent.right
        }
        y: Dimensions.bar.height
        height: Math.max(0, root.notchDrop)
        visible: root.notchDrop > 0.5
        preferredRendererType: Shape.CurveRenderer
        z: 5

        ShapePath {
            fillColor: Colors.surfaceContainerLow
            strokeWidth: 0

            PathSvg {
                path: root.notchSvgPath
            }
        }
    }

    // --- State 1: Idle Pill (Visible when no music is active) ---
    Surface {
        id: idlePill

        anchors.horizontalCenter: parent.horizontalCenter
        y: (Dimensions.bar.height - Dimensions.control.height) / 2
        implicitHeight: Dimensions.control.height
        // Same painted width as the playing morph card so idle<->playing
        // crossfades never resize the pill.
        implicitWidth: root.fixedWidth - 16
        radius: Dimensions.radius.full
        surfaceColor: Colors.surfaceContainerHigh
        borderColor: Colors.withAlpha(Colors.outlineVariant, 0.18)
        opacity: root.stateIndex === 1 ? 0.45 : 0.0
        visible: opacity > 0.001
        z: 6

        Behavior on opacity {
            NumberAnimation {
                duration: Motion.fade
                easing.type: Easing.Bezier
                easing.bezierCurve: Motion.standardDecelerateCurve
            }
        }

        Row {
            anchors.centerIn: parent
            spacing: 6

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Icons.musicNote
                color: Colors.onSurfaceVariant
                font.family: Typography.iconFont
                font.pixelSize: Dimensions.icon.small
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "No media"
                color: Colors.onSurfaceVariant
                font.family: Typography.barFont
                font.pixelSize: Typography.size.labelMedium
            }
        }
    }

    // ================================================================
    // Single morphing card: pill ➜ expanded card in one continuous shape
    // ================================================================
    // ClippingRectangle clips children to the rounded corners so the
    // album art, scrim and content never poke past the card edge.
    ClippingRectangle {
        id: morphCard

        anchors.horizontalCenter: parent.horizontalCenter
        width: root.fixedWidth - 16
        y: root.cardY
        height: root.cardHeight
        radius: root.cardRadius
        color: root.cardSurfaceColor

        opacity: root.stateIndex !== 1 ? 1.0 : 0.0
        visible: opacity > 0.001
        z: 8

        Behavior on opacity {
            NumberAnimation {
                duration: Motion.fade
                easing.type: Easing.Bezier
                easing.bezierCurve: Motion.standardDecelerateCurve
            }
        }

        HoverHandler {
            id: cardHover

            onHoveredChanged: {
                if (hovered) {
                    if (!root.idle)
                        root.expanded = true;
                } else if (!mainHover.hovered) {
                    // Leaving the island starts closing immediately.
                    root.expanded = false;
                }
            }
        }

        // Thin accent border on top of everything
        Rectangle {
            anchors.fill: parent
            radius: root.cardRadius
            color: "transparent"
            border.width: 1
            border.color: Colors.withAlpha(root.accentColor,
                0.25 * (1.0 - root.expandProgress) + 0.15 * root.expandProgress)
            z: 20
        }

        // Full album artwork background (fades in with expansion)
        Image {
            anchors.fill: parent
            source: root.artSource
            sourceSize: root.expandedArtSize
            visible: root.artReady && root.expandProgress > 0.01
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            opacity: root.expandProgress
        }

        // Dark dimming scrim over artwork for readability
        Rectangle {
            anchors.fill: parent
            color: Colors.withAlpha(Colors.scrim, 0.50)
            opacity: root.expandProgress
            visible: root.artReady && opacity > 0.001
        }

        // Tint overlay with cover palette
        Rectangle {
            anchors.fill: parent
            color: Colors.withAlpha(root.cardSurfaceColor, 0.45)
            opacity: root.expandProgress
            visible: root.artReady && opacity > 0.001
        }

        // Capsule hit area for the expanded card. Hover opens the island while
        // the pointer is still over the compact pill, which then fades out, so
        // this invisible strip keeps the capsule clickable there: a click
        // toggles playback and the wheel skips tracks, exactly like the pill.
        MouseArea {
            id: capsuleArea

            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
            }
            height: Dimensions.bar.height - root.cardY
            enabled: root.interactive
            cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: controller.togglePlaying()
            onWheel: wheel => {
                if (wheel.angleDelta.y > 0)
                    controller.nextTrack();
                else if (wheel.angleDelta.y < 0)
                    controller.prevTrack();
            }
        }

        // ==========================================
        // COMPACT CONTENT (top 24px, fades out early)
        // ==========================================
        Item {
            id: compactContent

            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
            }
            height: Dimensions.control.height
            opacity: Math.max(0, 1.0 - root.expandProgress * 2.5)
            visible: opacity > 0.001

            // Click the pill to pause/resume. Expansion is hover-driven (or
            // the `media` IPC), so a click never opens the card.
            MouseArea {
                anchors.fill: parent
                cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
                enabled: root.interactive
                onClicked: controller.togglePlaying()
                onWheel: wheel => {
                    if (wheel.angleDelta.y > 0)
                        controller.nextTrack();
                    else if (wheel.angleDelta.y < 0)
                        controller.prevTrack();
                }
            }

            // Seek strip over the compact line. Declared after the body
            // MouseArea (so it wins over the pill body) but before the content
            // Row, so the transport button still gets its clicks.
            MouseArea {
                id: compactSeekArea

                anchors {
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                height: 10
                enabled: controller.progressSupported
                cursorShape: Qt.PointingHandCursor

                function ratioAt(x) {
                    const inner = Math.max(1, width - Dimensions.media.progressInset * 2);
                    return Math.max(0, Math.min(1, (x - Dimensions.media.progressInset) / inner));
                }

                onPressed: mouse => {
                    root.compactDragProgress = ratioAt(mouse.x);
                    controller.seekToPercent(root.compactDragProgress);
                }

                onPositionChanged: mouse => {
                    if (pressed)
                        root.compactDragProgress = ratioAt(mouse.x);
                }

                onReleased: mouse => {
                    root.compactDragProgress = ratioAt(mouse.x);
                    controller.seekToPercent(root.compactDragProgress);
                    compactSeekReset.restart();
                }

                onCanceled: root.compactDragProgress = -1

                onWheel: wheel => {
                    if (wheel.angleDelta.y > 0)
                        controller.nextTrack();
                    else if (wheel.angleDelta.y < 0)
                        controller.prevTrack();
                }
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 6
                anchors.rightMargin: 8
                spacing: Dimensions.media.coverSpacing

                // 16:9 cover thumbnail
                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Dimensions.media.coverWidth
                    height: Dimensions.media.coverHeight

                    ClippingRectangle {
                        anchors.fill: parent
                        radius: Dimensions.media.coverRadius
                        color: Colors.withAlpha(root.accentColor, 0.14)

                        Text {
                            anchors.centerIn: parent
                            visible: root.showNoteIcon
                            text: Icons.musicNote
                            color: root.accentColor
                            font.family: Typography.iconFont
                            font.pixelSize: Dimensions.icon.small
                        }

                        AppIcon {
                            anchors.fill: parent
                            iconSize: Dimensions.media.coverHeight
                            appClass: root.player ? root.player.desktopEntry : ""
                            fallbackIcon: ""
                            visible: !root.artReady && ready
                        }

                        Image {
                            anchors.fill: parent
                            source: root.artSource
                            sourceSize: Qt.size(Math.round(width * Screen.devicePixelRatio),
                                Math.round(height * Screen.devicePixelRatio))
                            visible: root.artReady
                            fillMode: Image.PreserveAspectCrop
                        }
                    }
                }

                // Single-line track text
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - Dimensions.media.coverWidth - Dimensions.media.coverSpacing - compactTransport.width
                    text: root.trackText
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    color: root.foregroundColor
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelMedium
                    font.weight: Typography.weight.bold
                }

                // Compact play button
                Row {
                    id: compactTransport
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    // Live broadcast pill. It lives inside the transport row so
                    // the title width (which subtracts compactTransport.width)
                    // keeps the play button at the same right edge, and it names
                    // the state instead of relying on a 5px dot.
                    LiveBadge {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.liveTrack
                        playing: controller.reallyPlaying
                        compact: true
                    }

                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: controller.reallyPlaying ? Icons.pause : Icons.playArrow
                        iconSize: Dimensions.icon.medium
                        iconColor: root.accentColor
                        iconHoverColor: root.accentColor
                        stateColor: root.accentColor
                        opacity: root.interactive ? 1.0 : 0.4
                        onClicked: controller.togglePlaying()
                    }
                }
            }

            // Compact thin bottom progress line (click/drag to seek)
            Rectangle {
                x: Dimensions.media.progressInset
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Dimensions.media.progressBottomMargin
                width: Math.max(0, (parent.width - Dimensions.media.progressInset * 2) * root.compactLineProgress)
                height: Dimensions.media.progressThickness
                radius: Dimensions.media.progressThickness / 2
                visible: controller.progressSupported
                color: controller.reallyPlaying
                    ? Colors.withAlpha(root.accentColor, 0.75)
                    : Colors.withAlpha(root.accentColor, 0.3)
            }
        }

        // ==========================================
        // EXPANDED CONTENT (fills card, fades in)
        // ==========================================
        // Positioned so the visible part starts just below the bar strip.
        // barOffset = bar.height - morphCard.y ≈ 27px from morphCard top.
        Item {
            id: expandedContent

            // Start just below the bar strip line
            readonly property int barOffset: Dimensions.bar.height - root.cardY

            anchors.fill: parent
            opacity: Math.max(0, (root.expandProgress - 0.25) / 0.75)
            visible: opacity > 0.001

            // --- Top Row: Platform Badge + Audio Device Chip ---
            Item {
                id: topRow
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    topMargin: expandedContent.barOffset + 4
                    leftMargin: 12
                    rightMargin: 12
                }
                height: 20

                // Platform / Player Badge on Left
                Rectangle {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    height: 20
                    width: badgeContent.width + 14
                    radius: 10
                    color: Colors.withAlpha(Colors.surfaceContainerHighest, 0.65)
                    border.width: 1
                    border.color: Colors.withAlpha(Colors.outlineVariant, 0.2)

                    Row {
                        id: badgeContent
                        anchors.centerIn: parent
                        spacing: 4

                        AppIcon {
                            id: badgeAppIcon
                            anchors.verticalCenter: parent.verticalCenter
                            iconSize: 13
                            appClass: root.player ? root.player.desktopEntry : ""
                            fallbackIcon: ""
                            visible: ready
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !badgeAppIcon.ready
                            text: Icons.musicNote
                            font.family: Typography.iconFont
                            font.pixelSize: 11
                            color: Colors.onSurface
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.player
                                ? (root.player.identity || root.player.desktopEntry || "Media")
                                : "Media"
                            font.family: Typography.barFont
                            font.pixelSize: 10
                            font.weight: Typography.weight.medium
                            color: Colors.onSurface
                            elide: Text.ElideRight
                            width: Math.min(80, implicitWidth)
                        }
                    }
                }


            }

            // --- Middle Row: Bold Title & Artist + Play/Pause Squircle ---
            Item {
                id: middleRow
                anchors {
                    left: parent.left
                    right: parent.right
                    top: topRow.bottom
                    topMargin: 4
                    leftMargin: 12
                    rightMargin: 12
                }
                height: 46

                // Title and Artist Column
                Column {
                    anchors {
                        left: parent.left
                        right: transport.left
                        rightMargin: 10
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 2

                    Text {
                        width: parent.width
                        text: root.trackTitle !== ""
                            ? root.trackTitle
                            : root.trackText
                        font.family: Typography.barFont
                        font.pixelSize: 15
                        font.weight: Typography.weight.bold
                        color: Colors.onSurface
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: root.trackArtist !== ""
                            ? root.trackArtist
                            : (root.player ? (root.player.identity || "") : "")
                        font.family: Typography.barFont
                        font.pixelSize: 12
                        color: Colors.withAlpha(Colors.onSurface, 0.75)
                        elide: Text.ElideRight
                        visible: text !== ""
                    }
                }

                // Transport: previous / play-pause / next, grouped on the right
                Row {
                    id: transport

                    anchors {
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 4

                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: Icons.skipPrevious
                        iconSize: Dimensions.icon.medium
                        iconColor: Colors.onSurface
                        iconHoverColor: root.accentColor
                        stateColor: root.accentColor
                        opacity: root.interactive && root.player && root.player.canGoPrevious ? 1.0 : 0.4
                        onClicked: controller.prevTrack()
                    }

                    // Large Play/Pause Squircle Button
                    Rectangle {
                        id: playSquircle

                        anchors.verticalCenter: parent.verticalCenter
                        width: 42
                        height: 42
                        radius: 14
                        color: root.accentColor
                        opacity: root.interactive ? 1.0 : 0.4
                        scale: playMouseArea.containsMouse ? 1.08 : 1.0

                        Behavior on scale {
                            SpringAnimation {
                                spring: Motion.spatialSpringFast
                                damping: Motion.spatialSpringFastDamping
                                epsilon: Motion.springScaleEpsilon
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            text: controller.reallyPlaying ? Icons.pause : Icons.playArrow
                            font.family: Typography.iconFont
                            font.pixelSize: 20
                            color: root.accentTextColor
                        }

                        MouseArea {
                            id: playMouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: root.interactive
                            cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: controller.togglePlaying()
                        }
                    }

                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        icon: Icons.skipNext
                        iconSize: Dimensions.icon.medium
                        iconColor: Colors.onSurface
                        iconHoverColor: root.accentColor
                        stateColor: root.accentColor
                        opacity: root.interactive && root.player && root.player.canGoNext ? 1.0 : 0.4
                        onClicked: controller.nextTrack()
                    }
                }
            }

            // --- Bottom: Wavy Scrubber + Elapsed / Total Times, or Live badge ---
            Item {
                id: bottomRow

                anchors {
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                    leftMargin: 12
                    rightMargin: 12
                    bottomMargin: 6
                }
                height: 39

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 2
                    visible: !root.liveTrack && !root.lengthUnknown

                    WaveformProgress {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        progress: controller.progress
                        length: controller.length
                        playing: controller.reallyPlaying
                        active: root.expanded && root.shown && !root.liveTrack
                        indicatorColor: Colors.onSurface
                        trackColor: Colors.withAlpha(Colors.onSurface, 0.25)
                        onSeekRequested: ratio => controller.seekToPercent(ratio)
                    }

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: TrackText.formatDuration(controller.position)
                            font.family: Typography.barFont
                            font.pixelSize: 10
                            color: Colors.withAlpha(Colors.onSurface, 0.6)
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: TrackText.formatDuration(controller.length)
                            font.family: Typography.barFont
                            font.pixelSize: 10
                            color: Colors.withAlpha(Colors.onSurface, 0.6)
                        }
                    }
                }

                // A broadcast has no meaningful position or duration, so it
                // shows a live badge instead of a scrubber that would look
                // stuck at the end of the stale duration. The badge alone
                // marks the state; the play glyph already communicates a
                // local pause, so no extra caption is needed.
                LiveBadge {
                    anchors {
                        left: parent.left
                        verticalCenter: parent.verticalCenter
                    }
                    visible: root.liveTrack
                    playing: controller.reallyPlaying
                    compact: false
                }

                // Audio activity for the broadcast: a small signal that stops
                // moving when the stream is paused. A paused broadcast has no
                // signal to show, so it disappears instead of freezing into
                // five dots that read like an ellipsis.
                LiveEqualizer {
                    anchors {
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    visible: root.liveTrack && controller.reallyPlaying
                    playing: controller.reallyPlaying
                    active: root.expanded && root.shown
                }
            }
        }
    }
}
