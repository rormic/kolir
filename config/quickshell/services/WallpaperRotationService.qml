pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "."

// Automatic wallpaper rotation.
//
// This service owns *when* a wallpaper changes; rotate-wallpaper.sh owns
// *which* file comes next (a shuffle bag, optionally restricted to dark or
// light wallpapers) and applies it through set-wallpaper.sh. The split keeps
// every writer of wallpaper state in the scripts, exactly like the picker and
// the Random bind.
//
// Preferences live in ~/.cache/quickshell/wallpaper-rotation.json:
//   {"enabled":false,"intervalMinutes":60,"matchTheme":true,"nextChange":0}
// `nextChange` is an epoch-ms deadline, not a running Timer interval: a shell
// restart or `kolir reload` keeps the schedule instead of restarting it, and a
// machine asleep past the deadline reschedules instead of firing on wake.
//
// Two gates postpone a change:
//   - CPU load >= 60% (games, builds, renders) — retried after 5 minutes;
//   - the wallpaper picker is open — retried after a minute.
// A video backend pauses rotation entirely (restarting mpvpaper drops a frame)
// until Images is active again. Manual picks (picker, Random, `kolir
// wallpaper set`) reset the countdown through WallpaperService.
QtObject {
    id: root

    // Interval presets. The card renders these; setInterval only accepts one.
    readonly property var intervals: [15, 30, 60, 180, 360, 1440]
    // Zero renders twice this value as its "busy" threshold; keep it a single
    // number so the status line can show the measured percentage.
    readonly property int loadThreshold: 60
    // How long a postponed change waits before the next attempt.
    readonly property int deferMinutes: 5
    readonly property int pickerDeferMinutes: 1

    property bool enabled: false
    property int intervalMinutes: 60
    property bool matchTheme: true
    // Epoch ms of the next allowed change. 0 means "due now".
    property double nextChange: 0

    property bool loaded: false
    property bool stateReady: false
    property bool writeQueued: false
    // A rotation (and its palette regeneration) is running.
    property bool running: false
    // Measured CPU busy percentage; -1 means the helper could not answer.
    property int cpuPercent: -1
    // "cpu" or "videos" while a change is postponed, otherwise "".
    property string pauseReason: ""
    property string lastError: ""

    // Clock for statusText; refreshed by the 30 s tick and by every schedule
    // change, so "in 12 min" never freezes.
    property double now: Date.now()

    // Cache-only summary from rotate-wallpaper.sh --status.
    property var libraryStatus: ({})
    property bool statusRunning: false
    property bool statusQueued: false

    // Last theme seen, used to react to a real light/dark flip only.
    property string lastTheme: ""
    property string statusErrorText: ""

    // Resolved theme (Auto already applied); a plain binding so a manual mode
    // change and a sunrise/sunset boundary both invalidate it.
    readonly property string resolvedTheme: AppearanceService.effectiveMode()

    function intervalLabel(minutes) {
        if (minutes >= 1440)
            return Math.round(minutes / 1440) + " d";
        if (minutes >= 60)
            return Math.round(minutes / 60) + " h";
        return minutes + " min";
    }

    function timeLabel(milliseconds) {
        const minutes = Math.max(0, Math.ceil(milliseconds / 60000));
        if (minutes <= 1)
            return "in <1 min";
        if (minutes < 60)
            return "in " + minutes + " min";
        const hours = Math.floor(minutes / 60);
        const rest = minutes % 60;
        if (hours >= 24)
            return "in " + Math.round(hours / 24) + " d";
        return rest > 0 ? "in " + hours + " h " + rest + " min" : "in " + hours + " h";
    }

    // ── Scheduling ─────────────────────────────────────────────────────────
    function scheduleNext() {
        root.now = Date.now();
        if (!root.enabled) {
            root.nextChange = 0;
        } else {
            root.nextChange = root.now + root.intervalMinutes * 60000;
            root.pauseReason = "";
        }
        root.writeState();
    }

    function defer() {
        root.now = Date.now();
        root.nextChange = root.enabled
            ? root.now + root.deferMinutes * 60000 : 0;
        root.writeState();
    }

    function check(ignoreLoad) {
        if (!root.loaded || !root.enabled || root.running)
            return;

        root.now = Date.now();
        if (!ignoreLoad && root.nextChange > root.now)
            return;
        if (WallpaperService.switching)
            return;
        if (WallpaperService.pickerOpen) {
            root.now = Date.now();
            root.nextChange = root.now + root.pickerDeferMinutes * 60000;
            root.writeState();
            return;
        }
        if (WallpaperService.backend === "mpvpaper") {
            root.pauseReason = "videos";
            root.defer();
            return;
        }

        root.pauseReason = "";
        if (ignoreLoad) {
            root.startRotation();
            return;
        }

        root.cpuPercent = -1;
        root.cpuProc.running = true;
    }

    function startRotation() {
        if (root.running)
            return;

        root.running = true;
        root.lastError = "";
        root.pauseReason = "";
        root.statusErrorText = "";
        root.rotateProc.command = [
            "sh", ShellPaths.hyprScripts + "/rotate-wallpaper.sh",
            "--theme", root.resolvedTheme,
            "--match-theme", root.matchTheme ? "on" : "off",
        ];
        root.rotateProc.running = true;
    }

    // «Change now» from the card / IPC. Manual intent bypasses the CPU gate but
    // still honors the video-backend and picker rules.
    function triggerNow() {
        if (!root.loaded || !root.enabled)
            return;
        root.nextChange = 0;
        root.writeState();
        root.check(true);
    }

    function setEnabled(value) {
        if (root.enabled === value)
            return;

        root.enabled = value;
        if (value) {
            root.seedTheme();
            root.scheduleNext();
            root.refreshStatus();
        } else {
            root.now = Date.now();
            root.nextChange = 0;
            root.pauseReason = "";
            root.writeState();
        }
    }

    function setInterval(minutes) {
        if (!root.intervals.includes(minutes) || minutes === root.intervalMinutes)
            return;

        root.intervalMinutes = minutes;
        if (root.enabled)
            root.scheduleNext();
        else
            root.writeState();
    }

    function setMatchTheme(value) {
        if (root.matchTheme === value)
            return;

        root.matchTheme = value;
        root.writeState();
        root.refreshStatus();

        // Turning the filter on should not leave a light wallpaper in a dark
        // theme until the next tick: request a change through the same gates
        // (a busy CPU still postpones it).
        if (value && root.enabled) {
            root.nextChange = 0;
            root.writeState();
            root.check(false);
        }
    }

    // ── Theme changes ──────────────────────────────────────────────────────
    // A resolved light/dark flip (manual mode or Auto at sunrise/sunset) swaps
    // the wallpaper immediately when the filter is on, so the desktop never
    // keeps an opposite-theme image. The first resolved value only seeds
    // lastTheme; a shell start must not count as a flip. Until AppearanceService
    // has loaded the saved theme and mode the initial value may be a default,
    // so seeding waits for `themeLoaded`.
    function seedTheme() {
        const theme = root.resolvedTheme;
        root.lastTheme = AppearanceService.themeLoaded
            && (theme === "light" || theme === "dark") ? theme : "";
    }

    function handleThemeChange() {
        if (!AppearanceService.themeLoaded)
            return;

        const theme = root.resolvedTheme;
        if (theme !== "light" && theme !== "dark")
            return;

        if (root.lastTheme === "") {
            root.lastTheme = theme;
            return;
        }
        if (theme === root.lastTheme)
            return;

        root.lastTheme = theme;
        root.refreshStatus();

        if (!root.loaded || !root.enabled || !root.matchTheme)
            return;

        root.nextChange = 0;
        root.writeState();
        root.check(false);
    }

    // ── Library summary ────────────────────────────────────────────────────
    function refreshStatus() {
        if (!root.loaded)
            return;
        if (root.statusRunning) {
            root.statusQueued = true;
            return;
        }

        root.statusQueued = false;
        root.statusRunning = true;
        root.statusProc.command = [
            "sh", ShellPaths.hyprScripts + "/rotate-wallpaper.sh",
            "--status",
            "--theme", root.resolvedTheme,
            "--match-theme", root.matchTheme ? "on" : "off",
        ];
        root.statusProc.running = true;
    }

    // Human line under the controls: how many images the library holds and,
    // once classified, how they split between dark and light.
    readonly property string libraryText: {
        const status = root.libraryStatus;
        if (!status || typeof status.images !== "number")
            return "";

        if (status.images === 0)
            return "No images in " + ShellPaths.wallpaperDir;
        if (status.themeAvailable === false)
            return status.images + " images · theme filter needs ffmpeg";

        const known = typeof status.dark === "number" && typeof status.light === "number"
            ? status.dark + status.light : 0;
        const counts = known > 0
            ? " · " + status.dark + " dark / " + status.light + " light" : "";
        return status.images + (status.images === 1 ? " image" : " images") + counts;
    }

    readonly property string statusText: {
        if (!root.loaded)
            return "Loading…";
        if (!root.enabled)
            return "Off — the wallpaper changes only when you pick one";
        if (root.running)
            return "Changing wallpaper…";
        if (root.pauseReason === "videos")
            return "Paused while a video wallpaper is active";
        if (root.pauseReason === "cpu")
            return "Paused — CPU " + Math.max(0, root.cpuPercent) + "%";
        if (root.lastError !== "")
            return root.lastError;
        return "Next change " + root.timeLabel(root.nextChange - root.now);
    }

    // ── Persistence ────────────────────────────────────────────────────────
    function loadState(content) {
        if (content && content.trim() !== "") {
            try {
                const parsed = JSON.parse(content);
                if (typeof parsed.enabled === "boolean")
                    root.enabled = parsed.enabled;
                if (root.intervals.includes(parsed.intervalMinutes))
                    root.intervalMinutes = parsed.intervalMinutes;
                if (typeof parsed.matchTheme === "boolean")
                    root.matchTheme = parsed.matchTheme;
                if (typeof parsed.nextChange === "number" && isFinite(parsed.nextChange))
                    root.nextChange = parsed.nextChange;
            } catch (error) {
                console.warn("WallpaperRotationService: invalid state file:", error);
            }
        }

        root.loaded = true;
        root.seedTheme();

        // A deadline left over from a previous boot would fire at login; treat
        // a missed deadline as "start the interval fresh" instead.
        if (root.enabled && !(root.nextChange > Date.now()))
            root.nextChange = Date.now() + root.intervalMinutes * 60000;
        if (!root.enabled)
            root.nextChange = 0;

        root.writeState();
        root.refreshStatus();
    }

    function writeState() {
        if (!root.stateReady) {
            root.writeQueued = true;
            return;
        }

        root.writeQueued = false;
        root.stateFile.setText(JSON.stringify({
            enabled: root.enabled,
            intervalMinutes: root.intervalMinutes,
            matchTheme: root.matchTheme,
            nextChange: Math.round(root.nextChange),
        }));
    }

    // ── Processes ──────────────────────────────────────────────────────────
    property Process cpuProc: Process {
        command: ["sh", ShellPaths.hyprScripts + "/system-load.sh"]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const value = parseInt(text.trim(), 10);
                root.cpuPercent = isNaN(value) ? -1 : Math.max(0, Math.min(100, value));
            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                const message = text.trim();
                if (message !== "")
                    console.warn("WallpaperRotationService: system-load:", message);
            }
        }

        onExited: code => {
            if (code !== 0 || root.cpuPercent < 0) {
                // Fail open: an unreadable /proc/stat must not stop the
                // slideshow forever.
                root.startRotation();
                return;
            }
            if (root.cpuPercent >= root.loadThreshold) {
                root.pauseReason = "cpu";
                root.defer();
                return;
            }
            root.startRotation();
        }
    }

    property Process rotateProc: Process {
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                // The script prints the chosen path last; earlier lines are
                // inherited noise such as hyprctl's "ok" from the Matugen hook.
                const lines = text.trim().split("\n").filter(line => line !== "");
                if (lines.length > 0)
                    console.log("WallpaperRotationService: applied", lines[lines.length - 1]);
            }
        }

        stderr: StdioCollector {
            onStreamFinished: root.statusErrorText = text.trim()
        }

        onExited: code => {
            root.running = false;
            root.now = Date.now();

            if (code === 0) {
                root.lastError = "";
                root.scheduleNext();
                root.refreshStatus();
            } else {
                const message = root.statusErrorText.split("\n")[0].trim();
                root.lastError = message !== ""
                    ? message : "Could not change the wallpaper";
                console.warn("WallpaperRotationService:", root.lastError);
                root.defer();
            }

            root.statusErrorText = "";
        }
    }

    property Process statusProc: Process {
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const textValue = text.trim();
                if (textValue === "")
                    return;
                try {
                    const parsed = JSON.parse(textValue);
                    if (parsed && typeof parsed === "object")
                        root.libraryStatus = parsed;
                } catch (error) {
                    console.warn("WallpaperRotationService: status JSON:", error);
                }
            }
        }

        stderr: StdioCollector {
            onStreamFinished: {
                const message = text.trim();
                if (message !== "")
                    console.warn("WallpaperRotationService: status:", message);
            }
        }

        onExited: code => {
            root.statusRunning = false;
            if (root.statusQueued) {
                root.statusQueued = false;
                root.refreshStatus();
            }
        }
    }

    property Process ensureStateDir: Process {
        command: ["sh", "-c", "mkdir -p \"$1\" && touch \"$2\"",
            "wallpaper-rotation", ShellPaths.quickshellCache,
            ShellPaths.wallpaperRotationState]
        running: true

        onExited: code => {
            if (code !== 0) {
                console.warn("WallpaperRotationService: cannot create",
                    ShellPaths.wallpaperRotationState);
                return;
            }
            root.stateReady = true;
            if (root.writeQueued)
                root.writeState();
        }
    }

    property FileView stateFile: FileView {
        path: ShellPaths.wallpaperRotationState
        blockLoading: true
        atomicWrites: true
        printErrors: false

        onLoaded: root.loadState(this.text())
        onLoadFailed: root.loadState("")
    }

    // ── Connections ────────────────────────────────────────────────────────
    property Connections wallpaperConnection: Connections {
        target: WallpaperService

        // A picker/Random/CLI change resets the countdown, so a manual choice
        // is never overwritten a minute later. The rotation's own write is
        // ignored while `running`; its onExited schedules the next tick.
        function onImagePathChanged() {
            if (!root.enabled || root.running || !WallpaperService.loaded)
                return;
            root.scheduleNext();
        }

        // Switching back from Videos resumes the paused schedule.
        function onBackendChanged() {
            if (WallpaperService.backend === "awww" && root.pauseReason === "videos") {
                root.pauseReason = "";
                root.nextChange = 0;
                root.writeState();
                root.check(false);
            }
        }
    }

    // AppearanceService loads the saved mode/theme asynchronously; seed the
    // light/dark comparison baseline then, so the first real boundary is not
    // mistaken for a startup default (and a startup default is not a swap).
    property Connections appearanceConnection: Connections {
        target: AppearanceService

        function onThemeLoadedChanged() {
            if (AppearanceService.themeLoaded)
                root.seedTheme();
        }
    }

    onResolvedThemeChanged: root.handleThemeChange()

    property Timer tick: Timer {
        interval: 30000
        repeat: true
        running: root.enabled && root.loaded
        onTriggered: {
            root.now = Date.now();
            root.check(false);
        }
    }

    property IpcHandler ipc: IpcHandler {
        target: "wallpaperRotation"

        function setEnabled(value: string): void {
            root.setEnabled(value === "true" || value === "on" || value === "1");
        }

        function setInterval(value: string): void {
            root.setInterval(Number(value));
        }

        function setMatchTheme(value: string): void {
            root.setMatchTheme(value === "true" || value === "on" || value === "1");
        }

        function next(): void {
            root.triggerNow();
        }

        function reset(): void {
            root.scheduleNext();
        }

        function status(): string {
            return JSON.stringify({
                enabled: root.enabled,
                intervalMinutes: root.intervalMinutes,
                matchTheme: root.matchTheme,
                nextChange: Math.round(root.nextChange),
                running: root.running,
                pause: root.pauseReason,
                cpu: root.cpuPercent,
                theme: root.resolvedTheme,
                error: root.lastError,
                library: root.libraryStatus,
            });
        }
    }
}
