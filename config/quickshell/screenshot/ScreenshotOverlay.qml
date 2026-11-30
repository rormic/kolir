pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "../services"
import "../theme"

// Frozen-frame screenshot overlay. SUPER+X captures the focused monitor to a
// PNG, this surface shows that still image full-screen, and slurp draws the
// selection rectangle on top of it. Selecting over a frozen frame means the
// content behind the choice cannot move, which is the whole point of the
// feature.
//
// The surface lives on the Top layer (below slurp's Overlay layer), is
// click-through (empty mask) and does not take keyboard focus, so the pointer
// and Escape both reach slurp. The shell script owns the capture, the slurp
// invocation and the final crop.
//
// slurp never reports pointer motion, so the loupe reads the cursor from
// `hyprctl cursorpos` while the surface is visible: it shows the frozen pixels
// around the pointer at 8x, marks the exact pixel under the crosshair and reads
// that pixel's color. The poll only exists for the few seconds a selection
// lasts and stops with the surface.
Scope {
    id: root

    property string imagePath: ""

    // `hyprctl cursorpos` reports global coordinates; this surface is laid out
    // in the captured monitor's local ones. Both values come from the one-shot
    // monitor probe in open(), so a capture of a secondary output is shown (and
    // measured) on that output instead of on the default one.
    property real originX: 0
    property real originY: 0
    property string monitorName: ""
    property real monitorScale: 1

    // Pointer position in this surface's coordinates.
    property real pointerX: 0
    property real pointerY: 0
    property bool pointerSeen: false

    // Color of the screenshot pixel under the crosshair ("#rrggbb"), read from
    // the frozen PNG so the loupe doubles as a color picker.
    property string pixelColor: ""

    // Screenshot pixels per surface pixel: the PNG holds physical pixels while
    // the layer surface is logical. The frozen image is decoded synchronously,
    // so its natural size is known before the surface maps; the monitor scale
    // is only a fallback for the very first paint.
    readonly property real imageScale: frozen.implicitWidth > 0 && win.width > 0
        ? frozen.implicitWidth / win.width
        : (root.monitorScale > 0 ? root.monitorScale : 1)
    // Captured PNG size in screenshot pixels, used to keep the loupe crop
    // inside the image.
    readonly property real imageWidth: frozen.implicitWidth > 0
        ? frozen.implicitWidth : win.width * root.imageScale
    readonly property real imageHeight: frozen.implicitHeight > 0
        ? frozen.implicitHeight : win.height * root.imageScale

    function open(path) {
        root.imagePath = path;
        root.pointerSeen = false;
        root.pixelColor = "";
        // Resolve the monitor before mapping the surface: a layer surface that
        // is moved to another output afterwards is unmapped and remapped, which
        // flickers the frozen frame. The 250 ms fallback keeps a hanging
        // `hyprctl` from swallowing the overlay.
        monitorProc.running = true;
        showFallback.restart();
    }

    function close() {
        // A probe or its fallback timer may still be in flight; clearing the
        // path keeps them from mapping the surface after the selection ended.
        showFallback.stop();
        root.imagePath = "";
        win.visible = false;
    }

    function toggle() {
        if (win.visible) {
            root.close();
        } else if (root.imagePath !== "") {
            root.open(root.imagePath);
        }
    }

    function reveal() {
        if (root.imagePath !== "" && !win.visible)
            win.visible = true;
    }

    function applyMonitors(text) {
        let monitors = [];
        try {
            monitors = JSON.parse(text);
        } catch (error) {
            monitors = [];
        }
        const monitor = monitors.find(m => m.focused) || monitors[0] || null;
        if (!monitor)
            return;

        root.originX = Number(monitor.x) || 0;
        root.originY = Number(monitor.y) || 0;
        root.monitorName = String(monitor.name || "");
        root.monitorScale = Number(monitor.scale) || 1;

        const screen = Quickshell.screens.find(s => s.name === root.monitorName);
        if (screen && win.screen !== screen)
            win.screen = screen;
    }

    function updatePointer(text) {
        const parts = text.trim().split(",");
        if (parts.length !== 2)
            return;        const globalX = Number(parts[0]);
        const globalY = Number(parts[1]);
        if (!isFinite(globalX) || !isFinite(globalY))
            return;

        root.pointerX = globalX - root.originX;
        root.pointerY = globalY - root.originY;
        root.pointerSeen = root.pointerX >= 0 && root.pointerY >= 0
            && root.pointerX <= win.width && root.pointerY <= win.height;

        if (root.pointerSeen)
            root.samplePixel();
    }

    // One 1x1 canvas blits the frozen PNG at the negated cursor offset and
    // reads the resulting pixel back, which is the cheapest way to get an exact
    // color out of an Image in QML (grabToImage is async and readOnly textures
    // cannot be sampled from JS). A pixel that is still transparent means the
    // PNG has not finished decoding into the canvas yet.
    //
    // The canvas is recreated for every overlay (see probeLoader): a Canvas
    // keeps one decoded copy per drawn URL for its whole lifetime, and a fresh
    // temp PNG per screenshot would otherwise pile up in memory.
    function samplePixel() {
        const probe = probeLoader.probe;
        if (!probe || !probe.available || root.imagePath === "")
            return;

        const context = probe.getContext("2d");
        if (!context)
            return;

        const x = Math.floor(root.pointerX * root.imageScale);
        const y = Math.floor(root.pointerY * root.imageScale);

        context.clearRect(0, 0, 1, 1);
        context.drawImage("file://" + root.imagePath, -x, -y);
        const data = context.getImageData(0, 0, 1, 1).data;
        if (data[3] === 0)
            return;

        root.pixelColor = "#" + hexByte(data[0]) + hexByte(data[1]) + hexByte(data[2]);
    }

    function hexByte(value) {
        const hex = Math.max(0, Math.min(255, Math.round(value))).toString(16);
        return hex.length < 2 ? "0" + hex : hex;
    }

    IpcHandler {
        target: "screenshot"

        function open(path: string): void {
            root.open(path);
        }

        function close(): void {
            root.close();
        }

        function toggle(): void {
            root.toggle();
        }
    }

    PanelWindow {
        id: win

        visible: false
        color: "transparent"

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Top
        // slurp owns the keyboard (Escape) and is composited above this surface
        // on the Overlay layer; the empty mask keeps the frozen image
        // click-through so the pointer reaches slurp as well.
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.namespace: "screenshot"
        mask: Region {}

        onVisibleChanged: {
            if (!visible) {
                root.imagePath = "";
                root.pointerSeen = false;
                root.pixelColor = "";
            }
        }

        Image {
            id: frozen

            anchors.fill: parent
            source: root.imagePath !== "" ? "file://" + root.imagePath : ""
            fillMode: Image.Stretch
            // Синхронне декодування: зображення готове до того, як поверхню
            // відображено, тож скрипт не чекає на асинхронний завантаження.
            asynchronous: false
            cache: false
        }

        // Selection veil. `screenshot-region.sh` asks slurp for a transparent
        // background (-b 00000000) and this surface paints slurp's usual white
        // 25% veil instead, below the loupe: the loupe then shows the frozen
        // pixels undimmed. The color is fixed rather than a palette role
        // because it covers the captured screen, not the shell: a theme-follow
        // veil would shift the frozen image's own colors between themes.
        Rectangle {
            anchors.fill: parent
            color: "#40ffffff"
        }

        // Loupe: zoomed pixels of the frozen frame around the pointer.
        ClippingRectangle {
            id: loupe

            // Loupe pixels per screenshot pixel. 8 keeps a 22x14 pixel window
            // readable at a glance without turning the loupe into a second
            // screen.
            readonly property int magnification: 8
            // Offset from the pointer and the margin the loupe keeps from the
            // screen edges; it flips to the other side instead of clipping.
            readonly property int gap: 24
            readonly property int edge: 10
            readonly property int footerHeight: 22

            // Source region shown in the viewport, in screenshot pixels.
            readonly property real cropWidth: Math.max(1,
                viewport.width * root.imageScale / magnification)
            readonly property real cropHeight: Math.max(1,
                viewport.height * root.imageScale / magnification)
            // Screenshot pixel under the pointer.
            readonly property real sourceX: root.pointerX * root.imageScale
            readonly property real sourceY: root.pointerY * root.imageScale
            // The crop stays inside the image, so the crosshair drifts instead
            // of the viewport showing an empty band at a screen edge.
            readonly property real cropX: Math.max(0, Math.min(
                Math.floor(root.imageWidth - cropWidth),
                Math.floor(sourceX - cropWidth / 2)))
            readonly property real cropY: Math.max(0, Math.min(
                Math.floor(root.imageHeight - cropHeight),
                Math.floor(sourceY - cropHeight / 2)))
            // Geometry of the pixel under the crosshair inside the viewport.
            readonly property real cellSize: viewport.width / cropWidth
            readonly property real cellX: (Math.floor(sourceX) - cropX) * cellSize
            readonly property real cellY: (Math.floor(sourceY) - cropY) * cellSize

            visible: root.pointerSeen
            width: 178
            height: viewport.height + footerHeight + 2 * border.width
            radius: Dimensions.radius.small
            color: Colors.surfaceContainerHigh
            border.width: 1
            border.color: Colors.withAlpha(Colors.primary, 0.9)

            x: {
                let value = root.pointerX + gap;
                if (value + width + edge > win.width)
                    value = root.pointerX - gap - width;
                return Math.round(Math.max(edge, Math.min(value, win.width - width - edge)));
            }
            y: {
                let value = root.pointerY + gap;
                if (value + height + edge > win.height)
                    value = root.pointerY - gap - height;
                return Math.round(Math.max(edge, Math.min(value, win.height - height - edge)));
            }

            Item {
                id: viewport

                width: parent.width
                height: 112
                clip: true

                // The whole frozen frame drawn at loupe scale inside the clipped
                // viewport. The image is bigger than the screen on purpose:
                // moving it by whole pixels is what shifts the view, and a
                // huge Image keeps one texture (the PNG) instead of uploading a
                // cropped one for every pointer sample. `sourceClipRect` looked
                // cleaner but repainted the viewport blank for a frame on every
                // change, which read as flicker while the mouse moved.
                Image {
                    id: zoomed

                    // Logical loupe pixels per screenshot pixel
                    // (magnification / devicePixelRatio).
                    readonly property real zoom: loupe.cellSize

                    x: -loupe.cropX * zoom
                    y: -loupe.cropY * zoom
                    width: root.imageWidth * zoom
                    height: root.imageHeight * zoom
                    source: root.imagePath !== "" ? "file://" + root.imagePath : ""
                    fillMode: Image.Stretch
                    // Nearest-neighbour: a loupe has to show the pixels, not a
                    // smoothed guess of them. Decoding is async so the second
                    // copy of the frozen PNG never delays the overlay itself;
                    // the loupe only appears once the pointer is known.
                    smooth: false
                    asynchronous: true
                    cache: false
                }

                // Crosshair. The white/black pair is fixed on purpose: it has
                // to stay readable over any wallpaper, so it does not follow
                // the palette. Each line gets a one pixel dark underlay, which
                // is what keeps it visible on white content too.
                Rectangle {
                    x: 0
                    y: Math.round(loupe.cellY + loupe.cellSize / 2) + 1
                    width: viewport.width
                    height: 1
                    color: "#66000000"
                }

                Rectangle {
                    x: 0
                    y: Math.round(loupe.cellY + loupe.cellSize / 2)
                    width: viewport.width
                    height: 1
                    color: "#f2ffffff"
                }

                Rectangle {
                    x: Math.round(loupe.cellX + loupe.cellSize / 2) + 1
                    y: 0
                    width: 1
                    height: viewport.height
                    color: "#66000000"
                }

                Rectangle {
                    x: Math.round(loupe.cellX + loupe.cellSize / 2)
                    y: 0
                    width: 1
                    height: viewport.height
                    color: "#f2ffffff"
                }

                // The exact pixel under the pointer: a dark ring with a white
                // outline on top, so the cell is legible on any content.
                Rectangle {
                    x: Math.round(loupe.cellX) - 1
                    y: Math.round(loupe.cellY) - 1
                    width: Math.max(3, Math.round(loupe.cellSize) + 2)
                    height: Math.max(3, Math.round(loupe.cellSize) + 2)
                    color: "transparent"
                    border.width: 1
                    border.color: "#66000000"
                }

                Rectangle {
                    x: Math.round(loupe.cellX)
                    y: Math.round(loupe.cellY)
                    width: Math.max(1, Math.round(loupe.cellSize))
                    height: Math.max(1, Math.round(loupe.cellSize))
                    color: "transparent"
                    border.width: 1
                    border.color: "#ffffffff"
                }
            }

            Item {
                id: footer

                y: viewport.height
                width: parent.width
                height: loupe.footerHeight

                Rectangle {
                    id: swatch

                    anchors.left: parent.left
                    anchors.leftMargin: 7
                    anchors.verticalCenter: parent.verticalCenter
                    width: 10
                    height: 10
                    radius: 2
                    // The picked pixel is the image's own color, not a token.
                    color: root.pixelColor !== "" ? root.pixelColor : "transparent"
                    border.width: 1
                    border.color: Colors.withAlpha(Colors.outline, 0.55)
                }

                Text {
                    anchors.left: swatch.right
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.pixelColor !== "" ? root.pixelColor.toUpperCase() : "—"
                    color: Colors.onSurface
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                    font.weight: Typography.weight.medium
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: Math.round(root.pointerX) + ", " + Math.round(root.pointerY)
                    color: Colors.onSurfaceVariant
                    font.family: Typography.barFont
                    font.pixelSize: Typography.size.labelSmall
                }
            }
        }

        // 1x1 off-screen canvas that reads the color of a single screenshot
        // pixel on demand (see root.samplePixel). It is rebuilt with every
        // overlay so its decoded-image cache cannot grow across screenshots.
        Loader {
            id: probeLoader

            // Typed accessor: `item` alone is a bare QObject, and the color
            // sampling below needs the Canvas API.
            readonly property Canvas probe: item as Canvas
            active: win.visible
            sourceComponent: Canvas {
                visible: false
                width: 1
                height: 1
            }
        }
    }

    Process {
        id: monitorProc

        command: ["hyprctl", "-j", "monitors"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.applyMonitors(text);
                root.reveal();
            }
        }
    }

    Timer {
        id: showFallback

        interval: 250
        repeat: false
        onTriggered: root.reveal()
    }

    // slurp does not expose pointer motion and Hyprland has no cursor event, so
    // one long-lived sampler streams the position while the overlay is up:
    // `hyprctl cursorpos` costs ~6 ms of process time per sample, which at
    // pointer rate both lags and burns CPU, while the helper reads the same
    // socket directly (~0.05 ms) and prints only on movement. Quickshell stops
    // it with the surface; the helper also exits on its own when the shell it
    // belongs to disappears.
    Process {
        id: pointerProc

        running: win.visible
        command: ["python3", ShellPaths.pointerWatch]
        stdout: SplitParser {
            onRead: line => root.updatePointer(line)
        }
    }
}
