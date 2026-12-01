pragma Singleton

import QtQuick
import Quickshell.Hyprland
import Quickshell.Io

// Keyboard layout state shared by the bar's clock chip and the bottom-center
// layout OSD.
//
// `hyprctl devices -j` is the only place that maps a layout back to its index
// (`active_layout_index`), so it is read once at startup and re-read after
// every `activelayout` event instead of guessing the next index: Hyprland can
// also jump straight to a layout (`switchxkblayout <device> <index>`), not just
// cycle, and a guessed index would animate to the wrong cell. Both consumers
// draw `activeLabel`, so the chip and the OSD can never spell it differently.
//
// Hyprland keeps a layout per keyboard and its `main` flag follows whichever
// keyboard was used last, so a snapshot of that flag cannot be used to filter
// events for long: the keyboard that reports a switch may be any of the
// receiver's event nodes (`…-keyboard`) or a second keyboard entirely. The
// service therefore follows the device from the event and reads that device's
// index, using Hyprland's `main` keyboard only as the startup fallback.
QtObject {
    id: root

    // [{ code: "us", label: "US" }] of the followed keyboard. Empty until the
    // first read lands and on a single-layout machine, which is what keeps the
    // bar label hidden and the OSD from appearing.
    property var layouts: []
    // Index of the active layout, -1 while it is unknown.
    property int activeIndex: -1
    // Human keymap name of the active layout ("English (US)"), as reported by
    // Hyprland. The IPC status line carries it.
    property string activeKeymap: ""
    // Keyboard whose layout the chip and the OSD follow: the one that last
    // reported a switch, empty until then (Hyprland's `main` keyboard is used).
    property string followedDevice: ""
    // Hyprland's current `main` keyboard, informational only. It moves with
    // focus, so it is never used to drop an event.
    property string mainDevice: ""
    // Code list of the last applied model, so an unchanged layout list keeps
    // the same array instance and the OSD's Repeater does not rebuild.
    property string layoutSignature: ""
    // One physical press can report several keyboards (hyprctl's `all`), so a
    // burst shows the pill once instead of restarting its reveal per device.
    property string lastEventName: ""
    property real lastEventAt: 0

    readonly property int count: root.layouts.length
    readonly property bool available: root.count > 1
    readonly property string activeLabel: {
        const entry = root.layouts[root.activeIndex];
        return entry ? entry.label : root.labelFromKeymap(root.activeKeymap);
    }

    // The layout switched; the OSD reveals itself. Emitted as soon as the event
    // arrives, before the re-read lands, so the pill is already on screen while
    // the capsule resolves its target.
    signal switched()

    property bool rereadPending: false

    function labelFromCode(code) {
        const raw = (code ?? "").trim().toUpperCase();
        return raw.length > 3 ? raw.substring(0, 3) : raw;
    }

    // Before the layout list is known (or on a machine where the read never
    // lands) the chip keeps the spelling it always used: the first two letters
    // of the keymap name.
    function labelFromKeymap(name) {
        const raw = (name ?? "").trim();
        if (raw.length === 0)
            return "";
        return raw.length > 3 ? raw.substring(0, 2).toUpperCase() : raw.toUpperCase();
    }

    function applyDevices(text) {
        let data = null;
        try {
            data = JSON.parse(text);
        } catch (error) {
            console.warn("LayoutService: invalid hyprctl devices output:", error);
            return;
        }

        const keyboards = data && Array.isArray(data.keyboards) ? data.keyboards : [];
        let main = null;
        for (let i = 0; i < keyboards.length; i++) {
            if (keyboards[i] && keyboards[i].main) {
                main = keyboards[i];
                break;
            }
        }
        if (!main)
            main = keyboards.length > 0 ? keyboards[0] : null;

        if (!main) {
            root.mainDevice = "";
            root.activeKeymap = "";
            root.layouts = [];
            root.layoutSignature = "";
            root.activeIndex = -1;
            return;
        }

        root.mainDevice = main.name ?? "";

        // Follow the keyboard that reported the switch (per-device layouts),
        // falling back to Hyprland's `main` one when it is not in the list any
        // more — an unplugged keyboard must not freeze the chip.
        let followed = null;
        if (root.followedDevice.length > 0) {
            for (let i = 0; i < keyboards.length; i++) {
                if (keyboards[i] && keyboards[i].name === root.followedDevice) {
                    followed = keyboards[i];
                    break;
                }
            }
        }
        if (!followed) {
            // The followed keyboard is gone (unplugged, a test device); forget
            // it so the status line does not name a ghost.
            followed = main;
            root.followedDevice = "";
        }

        root.activeKeymap = (followed.active_keymap ?? "").trim();

        const codes = typeof followed.layout === "string" ? followed.layout.split(",") : [];
        const next = [];
        for (let i = 0; i < codes.length; i++) {
            const code = codes[i].trim();
            if (code.length === 0)
                continue;
            next.push({ code: code, label: root.labelFromCode(code) });
        }

        let signature = "";
        for (let i = 0; i < next.length; i++)
            signature += next[i].code + ",";
        if (signature !== root.layoutSignature) {
            root.layoutSignature = signature;
            root.layouts = next;
        }

        const index = Number(followed.active_layout_index);
        root.activeIndex = index >= 0 && index < next.length ? Math.floor(index) : -1;
    }

    // Hyprland's event socket is already open for the rest of the bar, so a
    // switch costs one `hyprctl devices` read rather than a polling timer.
    property Connections hyprlandEvents: Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name === "configreloaded") {
                root.refresh();
                return;
            }

            if (event.name !== "activelayout")
                return;

            // "<device>,<human layout name>". The device is the keyboard that
            // received the key, which is often an event node of the receiver
            // rather than the entry Hyprland flags as `main`.
            const parts = event.data.split(",");
            const device = (parts[0] ?? "").trim();
            const name = parts.slice(1).join(",").trim();

            if (device.length > 0)
                root.followedDevice = device;
            if (name.length > 0)
                root.activeKeymap = name;

            // A burst of events for one press (hyprctl's `all`) must reveal the
            // pill once, but an actual second switch may arrive quickly too, so
            // only an identical layout name within the debounce is swallowed.
            const now = Date.now();
            if (name !== root.lastEventName || now - root.lastEventAt > 150) {
                root.lastEventName = name;
                root.lastEventAt = now;
                root.switched();
            }

            // Coalesce the reads: the whole burst is answered by one probe.
            root.probeTimer.restart();
        }
    }

    // One probe per burst instead of one per keyboard node. The pill is already
    // on screen, so a 40 ms delay is invisible while it keeps `hyprctl` quiet.
    property Timer probeTimer: Timer {
        interval: 40
        repeat: false
        onTriggered: root.refresh()
    }

    property Process probe: Process {
        command: ["hyprctl", "devices", "-j"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: root.applyDevices(text)
        }

        stderr: StdioCollector {
            onStreamFinished: {
                const message = text.trim();
                if (message.length > 0)
                    console.warn("LayoutService:", message);
            }
        }

        onExited: (exitCode, exitStatus) => {
            if (root.rereadPending) {
                root.rereadPending = false;
                root.probe.running = true;
            }
        }
    }

    function refresh() {
        if (root.probe.running) {
            // A second switch during a read only needs one more probe; the
            // latest state is what the caller wants either way.
            root.rereadPending = true;
            return;
        }
        root.probe.running = true;
    }

    // Seed the label and the layout list before the first switch, so the chip
    // is correct from startup and the OSD's capsule starts where it belongs.
    Component.onCompleted: root.refresh()

    property IpcHandler ipc: IpcHandler {
        target: "layout"

        function status(): string {
            return JSON.stringify({
                index: root.activeIndex,
                label: root.activeLabel,
                keymap: root.activeKeymap,
                device: root.followedDevice.length > 0
                    ? root.followedDevice : root.mainDevice,
                layouts: root.layouts.map(entry => entry.label),
            });
        }

        function refresh(): void {
            root.refresh();
        }
    }
}
