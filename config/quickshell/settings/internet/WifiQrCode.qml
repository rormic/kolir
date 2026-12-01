pragma ComponentBehavior: Bound

import QtQuick
import "../../theme"

// One QR symbol built from the matrix scripts/wifi-qr.py produces. The
// component owns only the drawing: the module rows arrive as strings ("1010…"),
// the quiet zone and the paper are added here.
//
// The modules are plain Rectangles instead of a Canvas. A Canvas repaints on
// its own schedule, and this symbol is created empty and filled a moment later
// (the helper answers asynchronously) inside a sheet that opens at the same
// time; that left the canvas with a partial or blank paint. Rectangles are
// scene-graph nodes, so they always show what the matrix says. Only dark
// modules get a delegate, which keeps a version-7 code at a few hundred items.
//
// The paper and the ink come from the palette (Colors.qrPaper/qrInk): a light
// theme paints onSurface ink on surfaceContainerLowest, a dark theme uses M3's
// inverse pair, so the code stays dark-on-light in both modes — an inverted
// symbol is not decodable by most scanners — while it still belongs to the
// wallpaper's palette.
Item {
    id: root

    // One string per module row, "1" for a dark module. Empty while loading.
    property var matrix: []

    // Modules of light margin around the symbol. The standard asks for four;
    // phones need at least that to find the finder patterns.
    property int quietZone: 4

    readonly property int moduleCount: matrix ? matrix.length : 0
    // Whole pixels per module, so no module is ever half a device pixel wider
    // than its neighbour (that is what makes a scanned code shimmer).
    readonly property int moduleSize: moduleCount > 0
        ? Math.max(1, Math.floor(Math.min(width, height) / (moduleCount + quietZone * 2)))
        : 0
    readonly property int symbolSize: moduleSize * (moduleCount + quietZone * 2)

    // Flat list of dark cells, one entry per module as `row * columns + column`.
    // Rebuilt only when the matrix changes, so the delegates never rebind.
    property var cells: []

    implicitWidth: 208
    implicitHeight: 208

    onMatrixChanged: root.rebuild()
    Component.onCompleted: root.rebuild()

    function rebuild() {
        const rows = root.matrix || [];
        const out = [];
        for (let y = 0; y < rows.length; y++) {
            const row = rows[y];
            for (let x = 0; x < row.length; x++) {
                if (row[x] === "1")
                    out.push(y * row.length + x);
            }
        }
        root.cells = out;
    }

    Rectangle {
        id: paper

        // Whole-pixel placement, so the module grid is not resampled.
        x: Math.round((root.width - root.symbolSize) / 2)
        y: Math.round((root.height - root.symbolSize) / 2)
        width: root.symbolSize
        height: root.symbolSize
        radius: 6
        color: Colors.qrPaper
        // Hairline edge only: it separates the palette-tinted paper from the
        // card in both themes, and it sits outside the four-module quiet zone,
        // so it cannot affect scanning.
        border.width: 1
        border.color: Colors.withAlpha(Colors.qrInk, 0.16)

        Repeater {
            model: root.cells

            delegate: Rectangle {
                required property int modelData

                x: (root.quietZone + modelData % root.moduleCount) * root.moduleSize
                y: (root.quietZone + Math.floor(modelData / root.moduleCount)) * root.moduleSize
                width: root.moduleSize
                height: root.moduleSize
                color: Colors.qrInk
            }
        }
    }
}
