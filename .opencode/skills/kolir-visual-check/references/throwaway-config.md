# Throwaway config for states you cannot safely reproduce

Some things cannot be tested on the live session: a battery that is not there, a
charger being plugged in, a sheet layout for a charged laptop, a fourth frame
style, a page pressed against a 1280×800 screen. Do them in a second Quickshell
instance that imports the real components.

## Rules

1. **Own directory.** The probe lives in `/tmp/opencode/<name>/` with its own
   `shell.qml`. Nothing is written into the repo.
2. **Own HOME.** Services persist state; point `HOME` and `XDG_CACHE_HOME` at the
   probe so `~/.cache/quickshell/*.json` is never touched:
   `HOME=/tmp/opencode/<name>/home XDG_CACHE_HOME=/tmp/opencode/<name>/home/.cache`.
3. **Own namespace.** Use a `WlrLayershell.namespace` that is not in the shell's
   list (`kolir-probe`), otherwise a stale layer rule or a name clash hides the result.
4. **Never drive a colliding IPC target.** Every imported service registers its
   `IpcHandler`. Quickshell keeps the first registration and warns; the *live*
   shell would answer your `ipc call power reboot`. Drive the probe through its own
   `IpcHandler` (unique target name) or by writing a property from a `Timer`.
5. **Clean up.** `pkill -f "qs -p /tmp/opencode/<name>"` and check
   `hyprctl layers` no longer lists the probe namespace.

## Skeleton

```sh
root="${KOLIR_ROOT:-$(git rev-parse --show-toplevel)}"
tc=/tmp/opencode/kolir-probe
rm -rf "$tc"; mkdir -p "$tc/home"

cat > "$tc/shell.qml" <<EOF
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "file://$root/config/quickshell/theme"
import "file://$root/config/quickshell/services"

ShellRoot {
    PanelWindow {
        WlrLayershell.namespace: "kolir-probe"
        WlrLayershell.layer: WlrLayer.Top
        color: "transparent"
        anchors { top: true; bottom: true; left: true; right: true }

        Rectangle {
            anchors.centerIn: parent
            width: 424; height: 300
            color: Colors.surfaceContainerLow
            radius: 24
        }

        IpcHandler {
            target: "probe"
            function close() { Qt.quit() }
        }
    }
}
EOF

HOME=$tc/home XDG_CACHE_HOME=$tc/home/.cache qs -p "$tc" >"$tc/log" 2>&1 &
sleep 1
grim -o "$(hyprctl monitors | awk '/^Monitor/{n=$2} /focused: yes/{print n; exit}')" "$tc/shot.png"
qs -p "$tc" ipc call probe close
```

`import "file://…"` loads the directory's `qmldir`, so the `theme` and `services`
singletons resolve exactly as they do in the real shell. Import
`…/bar/components` the same way for `EmbeddedSheet`, `Pill`, `Surface` and the
widgets.

## Recipes that already have a known answer

- **Frame style / corners** — import `Frame` + `FrameService`, set
  `FrameService.style` from the probe's IPC, and compare `grim` corner crops
  against `frame-styles.md`. This is the honest way to check a third style before
  it exists in `FrameService.styles`.
- **Battery sheet and charge bloom** — this machine has no pack
  (`/sys/class/dmi/id/chassis_type` = 3). Import `BatteryDetails` / `Battery` /
  `ChargeBloom` and set `BatteryService.chassisType = 10` after the service loads,
  then feed fixed values. Never write sysfs.
- **Brightness backends** — put stub `brightnessctl` / `ddcutil` scripts first in
  `PATH`, import `BrightnessService`, and a burst of `adjust(1)` calls must
  produce at most two writes.
- **Modal height / scroll** — open a page in a small window (`width: 1280`) to see
  whether the resting content fits without a scrollbar.
- **Power actions** — stub `loginctl`, `systemctl`, `hyprctl` in `PATH` that log
  their argv; never run the real `reboot`.

## Reading the result

`grim` captures the composited screen, so the probe is in the shot together with
the real bar — that is fine and often useful (colour comparison). If you need just
the probe item, `grabToImage()` inside the config is the alternative.

Logs: the probe's stdout (`$tc/log`) is the equivalent of
`~/.cache/kolir/shell.log`; the same critical patterns apply, so
`sh …/scripts/log-gate.sh --log "$tc/log" --baseline /dev/null` gives a quick read
(no baseline = every critical line is new).
