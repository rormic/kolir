pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import "../services"
import "../theme"

// Frozen-frame screenshot overlay. SUPER+X captures the focused monitor to a
// PNG, this surface shows that still image full-screen and also owns the
// selection: dragging cuts a clear hole in the dimmed veil, a plain click grabs
// the window under the pointer (its rect comes from the `hyprctl clients`
// snapshot), the loupe follows the cursor with an 8x view of the frozen pixels,
// and the finished rectangle goes back to the shell script through a one-line
// result file (`ShellPaths.screenshotSelection`), which crops and copies it.
// Selecting over a frozen frame means the content behind the choice cannot
// move, which is the whole point of the feature.
//
// The surface lives on the Overlay layer, takes the pointer (the whole surface
// is its input region) and grabs the keyboard exclusively so Escape reaches it
// and the screen underneath cannot be clicked mid-selection. Both are released
// when it closes. slurp is only used by the script's fallback path, where no
// shell is running to draw an overlay.
//
// Overlay, not Top: Hyprland hides every Top-layer surface while a covering
// fullscreen window is up (`isHiddenByFullscreen()`), so a SUPER+X over a
// fullscreen mpv mapped the surface, took the pointer and drew nothing. Only
// Overlay layers are always rendered above fullscreen.
Scope {
    id: root

    property string imagePath: ""
    property string monitorName: ""
    property real monitorScale: 1

    // Pointer position in this surface's coordinates, straight from the pointer
    // events: the overlay owns the pointer, so the loupe needs no polling.
    property real pointerX: 0
    property real pointerY: 0
    property bool pointerSeen: false

    // Drag state. The hole is the rectangle between the press point and the
    // pointer; outside it the veil dims the frozen frame.
    property bool dragging: false
    property real anchorX: 0
    property real anchorY: 0
    // Press point of the current click, used to tell a window click from a
    // region drag.
    property real pressX: 0
    property real pressY: 0
    // Set once the result has been written; the surface closes right after.
    property bool answering: false

    // Color of the screenshot pixel under the crosshair ("#rrggbb"), read from
    // the frozen PNG so the loupe doubles as a color picker.
    property string pixelColor: ""

    // Windows snapshot (`hyprctl clients`) for click-to-capture. The focused
    // monitor's index, offset and visible workspaces are resolved from the
    // `hyprctl monitors` probe, so a click can map a window rect into this
    // surface's own coordinates.
    property var windows: []
    property int monitorIndex: 0
    property real monitorX: 0
    property real monitorY: 0
    property int activeWorkspaceId: 0
    property string specialWorkspaceName: ""
    property int borderSize: 2
    // `decoration:rounding`, the corner radius Hyprland gives a window frame.
    property int windowRounding: 0

    // Rect of the window under the pointer, in surface coordinates. An empty
    // width/height means the pointer is over the desktop or the bar. The radius
    // is the window's own rounding, 0 when the capture cannot keep it (a
    // fullscreen window has square corners, and a rect clamped by the screen
    // edge no longer matches the window's corners).
    property rect hoverRect: Qt.rect(0, 0, 0, 0)
    property int hoverRadius: 0

    // A press/release that moves less than this is a click, not a drag. The
    // same distance decides when the hover highlight gives way to the region.
    readonly property int clickSlop: 4
    readonly property real dragDistance: root.dragging
        ? Math.max(Math.abs(root.pointerX - root.anchorX), Math.abs(root.pointerY - root.anchorY))
        : 0
    readonly property bool regionActive: root.dragging && root.dragDistance >= root.clickSlop
    // Only a region drag punches the veil. A hovered window stays dimmed and
    // only gains the outline: un-dimming it made a tiled window swallow the
    // whole veil, which read as "the overlay is not there".
    readonly property rect dragRect: Qt.rect(
        Math.min(root.anchorX, root.pointerX), Math.min(root.anchorY, root.pointerY),
        Math.abs(root.pointerX - root.anchorX), Math.abs(root.pointerY - root.anchorY))
    readonly property bool hasHole: root.regionActive
        && root.dragRect.width >= 1 && root.dragRect.height >= 1
    readonly property real holeX: root.hasHole ? root.dragRect.x : 0
    readonly property real holeY: root.hasHole ? root.dragRect.y : 0
    readonly property real holeWidth: root.hasHole ? root.dragRect.width : 0
    readonly property real holeHeight: root.hasHole ? root.dragRect.height : 0
    // The outlined target: the dragged region, or the window a click would
    // capture. A hovered window keeps its rounding so the outline previews the
    // shape the saved image will have; a drag region stays square.
    readonly property rect highlightRect: root.regionActive ? root.dragRect : root.hoverRect
    readonly property int highlightRadius: root.regionActive ? 0 : root.hoverRadius
    readonly property bool hasHighlight: root.highlightRect.width >= 1
        && root.highlightRect.height >= 1

    // The M3 scrim at 45 %: a theme role, so the dim follows the palette, and
    // dark rather than white, which is what makes the hole stand out in the
    // dark theme (a white veil turns into a bright wash there) and reads as a
    // normal screenshot dim over bright content too.
    readonly property color veilColor: Colors.withAlpha(Colors.scrim, 0.45)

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

    property double lastSampleAt: 0

    function open(path) {
        root.imagePath = path;
        root.dragging = false;
        root.answering = false;
        root.pointerSeen = false;
        root.pixelColor = "";
        root.windows = [];
        root.hoverRect = Qt.rect(0, 0, 0, 0);
        root.hoverRadius = 0;
        // Resolve the monitor before mapping the surface: a layer surface that
        // is moved to another output afterwards is unmapped and remapped, which
        // flickers the frozen frame. The 250 ms fallback keeps a hanging
        // `hyprctl` from swallowing the overlay. The window list and the frame
        // metrics load alongside it so a click can answer immediately.
        monitorProc.running = true;
        clientsProc.running = true;
        borderProc.running = true;
        roundingProc.running = true;
        showFallback.restart();
    }

    function close() {
        // A probe or its fallback timer may still be in flight; clearing the
        // path keeps them from mapping the surface after the selection ended.
        showFallback.stop();
        root.imagePath = "";
        root.dragging = false;
        root.answering = false;
        root.pointerSeen = false;
        root.pixelColor = "";
        root.windows = [];
        root.hoverRect = Qt.rect(0, 0, 0, 0);
        root.hoverRadius = 0;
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

        root.monitorName = String(monitor.name || "");
        root.monitorScale = Number(monitor.scale) || 1;
        root.monitorIndex = Math.max(0, monitors.indexOf(monitor));
        root.monitorX = Number(monitor.x) || 0;
        root.monitorY = Number(monitor.y) || 0;
        root.activeWorkspaceId = monitor.activeWorkspace
            ? Number(monitor.activeWorkspace.id) || 0 : 0;
        root.specialWorkspaceName = monitor.specialWorkspace
            ? String(monitor.specialWorkspace.name || "") : "";

        const screen = Quickshell.screens.find(s => s.name === root.monitorName);
        if (screen && win.screen !== screen)
            win.screen = screen;
        root.updateHover();
    }

    function parseClients(text) {
        try {
            const list = JSON.parse(text);
            root.windows = Array.isArray(list) ? list : [];
        } catch (error) {
            root.windows = [];
        }
        root.updateHover();
    }

    // Window geometry in this surface's coordinates. `at`/`size` are the
    // client's content rect in logical layout coordinates, so the monitor
    // offset is subtracted and `general:border_size` is added on every side to
    // include the window frame. The rect is clamped to the frozen frame, which
    // is also what keeps a window hanging off the screen croppable.
    //
    // The radius is the window's corner rounding, and it is only reported when
    // the whole frame is on screen: a clamped rect no longer has the window's
    // corners, so cutting them would eat content instead of the desktop.
    function windowTarget(client) {
        const at = client.at || [];
        const size = client.size || [];
        if (at.length < 2 || size.length < 2)
            return null;

        const border = root.borderSize;
        const left = Math.round(Number(at[0]) - root.monitorX - border);
        const top = Math.round(Number(at[1]) - root.monitorY - border);
        const right = Math.round(Number(at[0]) - root.monitorX + Number(size[0]) + border);
        const bottom = Math.round(Number(at[1]) - root.monitorY + Number(size[1]) + border);
        if (!isFinite(left) || !isFinite(top) || !isFinite(right) || !isFinite(bottom))
            return null;

        const x = Math.max(0, left);
        const y = Math.max(0, top);
        const w = Math.min(win.width, right) - x;
        const h = Math.min(win.height, bottom) - y;
        if (w < 1 || h < 1)
            return null;

        const clipped = x !== left || y !== top || w !== right - left || h !== bottom - top;
        const square = Number(client.fullscreen) > 0;
        const radius = clipped || square ? 0 : root.windowRounding;
        return {
            rect: Qt.rect(x, y, w, h),
            radius: Math.max(0, Math.min(radius, Math.floor(Math.min(w, h) / 2)))
        };
    }

    // Topmost window under a surface point, or null over the desktop and the
    // bar. Only windows of this monitor and of a visible workspace qualify
    // (the active one, a pinned one, or the open scratchpad). Hyprland stacks a
    // fullscreen window above everything, floating windows above tiled ones,
    // and ties follow focus order (`focusHistoryID`, lower = raised later) —
    // the only z-order the clients snapshot exposes.
    function windowAt(px, py) {
        let best = null;
        let bestRank = 0;
        let bestFocus = 0;

        for (let i = 0; i < root.windows.length; i++) {
            const client = root.windows[i];
            if (!client || client.mapped === false || client.hidden === true)
                continue;
            if (Number(client.monitor) !== root.monitorIndex)
                continue;

            const workspace = client.workspace || {};
            const visible = client.pinned === true
                || Number(workspace.id) === root.activeWorkspaceId
                || (root.specialWorkspaceName !== ""
                    && String(workspace.name || "") === root.specialWorkspaceName);
            if (!visible)
                continue;

            const target = root.windowTarget(client);
            if (!target)
                continue;
            const rect = target.rect;
            if (px < rect.x || py < rect.y || px >= rect.x + rect.width || py >= rect.y + rect.height)
                continue;

            const rank = Number(client.fullscreen) > 0 ? 0 : (client.floating ? 1 : 2);
            const focus = Number(client.focusHistoryID);
            const focusOrder = isFinite(focus) ? focus : Number.MAX_SAFE_INTEGER;
            if (!best || rank < bestRank || (rank === bestRank && focusOrder < bestFocus)) {
                best = target;
                bestRank = rank;
                bestFocus = focusOrder;
            }
        }

        return best;
    }

    function updateHover() {
        if (root.dragging)
            return;
        const target = root.windowAt(root.pointerX, root.pointerY);
        root.hoverRect = target ? target.rect : Qt.rect(0, 0, 0, 0);
        root.hoverRadius = target ? target.radius : 0;
    }

    function trackPointer(x, y) {
        root.pointerX = x;
        root.pointerY = y;
        root.pointerSeen = true;
        root.samplePixel();
        root.updateHover();
    }

    function commit() {
        // A click captures the window under the press point; the desktop, the
        // gaps and the bar still cancel, exactly like slurp did.
        if (!root.regionActive) {
            const target = root.windowAt(root.pressX, root.pressY);
            if (target) {
                const rect = target.rect;
                // The radius is the fourth field, so the script can cut the
                // corners the compositor rounded off.
                root.answer(rect.x + "," + rect.y + " " + rect.width + "x" + rect.height
                    + (target.radius > 0 ? " r" + target.radius : ""));
                return;
            }
            root.cancel();
            return;
        }

        const width = Math.round(root.holeWidth);
        const height = Math.round(root.holeHeight);
        if (width < 2 || height < 2) {
            root.cancel();
            return;
        }
        root.answer(Math.round(root.holeX) + "," + Math.round(root.holeY)
            + " " + width + "x" + height);
    }

    function cancel() {
        root.answer("cancelled");
    }

    // The script waits for this file. One line keeps the "x,y WxH" format the
    // crop step already parses, and "cancelled" tells it to exit silently.
    function answer(text) {
        if (root.answering)
            return;
        root.answering = true;
        answerProc.command = ["sh", "-c", "printf '%s\\n' \"$1\" > \"$2\"",
            "screenshot", text, ShellPaths.screenshotSelection];
        answerProc.running = true;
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
        // Pointer events arrive at the device rate (1 kHz mice are common) while
        // a color sample only has to follow the visible frame.
        const now = Date.now();
        if (now - root.lastSampleAt < 30)
            return;
        root.lastSampleAt = now;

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
        WlrLayershell.layer: WlrLayer.Overlay
        // The overlay owns the pointer and the keyboard while it is up: the
        // drag needs the pointer, Escape needs the keys, and the screen
        // underneath must not react to a click that starts a selection.
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        WlrLayershell.namespace: "screenshot"

        onVisibleChanged: {
            if (!visible) {
                root.imagePath = "";
                root.dragging = false;
                root.pointerSeen = false;
                root.pixelColor = "";
                root.hoverRect = Qt.rect(0, 0, 0, 0);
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

        // Veil with the selection hole punched out: four rectangles around the
        // hole cover the rest of the frame, so the selected area keeps its true
        // colors while everything else is dimmed.
        Rectangle {
            x: 0
            y: 0
            width: win.width
            height: root.holeY
            color: root.veilColor
        }

        Rectangle {
            x: 0
            y: root.holeY + root.holeHeight
            width: win.width
            height: Math.max(0, win.height - root.holeY - root.holeHeight)
            color: root.veilColor
        }

        Rectangle {
            x: 0
            y: root.holeY
            width: root.holeX
            height: root.holeHeight
            color: root.veilColor
        }

        Rectangle {
            x: root.holeX + root.holeWidth
            y: root.holeY
            width: Math.max(0, win.width - root.holeX - root.holeWidth)
            height: root.holeHeight
            color: root.veilColor
        }

        // Selection border: the theme's primary role, 2 px, over a one pixel
        // scrim ring. The accent carries the contrast on both bright and dark
        // content, and the dark ring keeps the edge readable where the primary
        // happens to match the pixels under it.
        Rectangle {
            x: Math.round(root.highlightRect.x) - 1
            y: Math.round(root.highlightRect.y) - 1
            width: Math.round(root.highlightRect.width) + 2
            height: Math.round(root.highlightRect.height) + 2
            radius: root.highlightRadius > 0 ? root.highlightRadius + 1 : 0
            visible: root.hasHighlight
            color: "transparent"
            border.width: 1
            border.color: Colors.withAlpha(Colors.scrim, 0.55)
        }

        Rectangle {
            x: Math.round(root.highlightRect.x)
            y: Math.round(root.highlightRect.y)
            width: Math.round(root.highlightRect.width)
            height: Math.round(root.highlightRect.height)
            radius: root.highlightRadius
            visible: root.hasHighlight
            color: "transparent"
            border.width: 2
            border.color: Colors.primary
        }

        // Loupe: zoomed pixels of the frozen frame around the pointer.
        ClippingRectangle {
            id: loupe

            // Logical loupe pixels per screenshot pixel
            // (magnification / devicePixelRatio).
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

        // The selection itself: dragging selects a region, a plain click grabs
        // the window under the pointer, a right click or Escape cancels, and a
        // click on the desktop still cancels like slurp does. The surface owns
        // the pointer, so no polling is involved and the loupe follows at the
        // device's own rate.
        MouseArea {
            id: input

            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            hoverEnabled: true
            // One cursor for the whole overlay: it is a selection surface, so
            // the crosshair stays over windows too and the primary outline is
            // what marks the click target.
            cursorShape: Qt.CrossCursor

            onEntered: root.trackPointer(mouseX, mouseY)
            onPositionChanged: root.trackPointer(mouseX, mouseY)
            onExited: {
                if (!root.dragging) {
                    root.pointerSeen = false;
                    root.hoverRect = Qt.rect(0, 0, 0, 0);
                }
            }
            onPressed: mouse => {
                root.trackPointer(mouse.x, mouse.y);
                if (mouse.button === Qt.RightButton) {
                    root.cancel();
                    return;
                }
                if (mouse.button !== Qt.LeftButton)
                    return;
                root.anchorX = mouse.x;
                root.anchorY = mouse.y;
                root.pressX = mouse.x;
                root.pressY = mouse.y;
                root.dragging = true;
            }
            onReleased: mouse => {
                if (mouse.button !== Qt.LeftButton || !root.dragging)
                    return;
                root.trackPointer(mouse.x, mouse.y);
                root.commit();
            }
        }

        Item {
            anchors.fill: parent
            focus: true
            Keys.onEscapePressed: root.cancel()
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

    // Window list for click-to-capture. Loaded with the monitor probe so a
    // click answers without waiting on another `hyprctl`.
    Process {
        id: clientsProc

        command: ["hyprctl", "-j", "clients"]
        stdout: StdioCollector {
            onStreamFinished: root.parseClients(text)
        }
    }

    // The window frame width: `at`/`size` hold the client rect without it.
    Process {
        id: borderProc

        command: ["hyprctl", "-j", "getoption", "general:border_size"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const option = JSON.parse(text);
                    const size = Number(option.int);
                    if (isFinite(size) && size >= 0)
                        root.borderSize = Math.round(size);
                } catch (error) {
                    root.borderSize = 2;
                }
            }
        }
    }

    // Corner radius of a window frame, used to keep the rounding in a window
    // capture instead of saving a square block of desktop at the corners.
    Process {
        id: roundingProc

        command: ["hyprctl", "-j", "getoption", "decoration:rounding"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const option = JSON.parse(text);
                    const radius = Number(option.int);
                    if (isFinite(radius) && radius >= 0)
                        root.windowRounding = Math.round(radius);
                } catch (error) {
                    root.windowRounding = 0;
                }
            }
        }
    }

    Timer {
        id: showFallback

        interval: 250
        repeat: false
        onTriggered: root.reveal()
    }

    // Writes the answer the script is waiting for, then closes the surface.
    Process {
        id: answerProc

        command: ["true"]
        onExited: root.close()
    }
}
