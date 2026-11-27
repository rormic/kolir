# Layer namespaces

`hyprctl layers` nests everything per monitor and per layer level, so read it as
`Monitor → level → namespace`. The shell owns twelve namespaces; the wallpaper
engine owns its own.

| Namespace | Surface | Level | Mapped when |
| --- | --- | --- | --- |
| `awww-daemon` | awww | background (0) | an image wallpaper is active |
| `mpvpaper` | mpvpaper | background, above awww | a video wallpaper is playing |
| `frame` | `bar/Frame.qml` | bottom (1) | always (ring or corners) |
| `bar` | `bar/Bar.qml` | top (2) | always |
| `workspace-wash` | `bar/components/Workspaces.qml` | top | scratchpad rainbow is showing |
| `screenshot` | `screenshot/ScreenshotOverlay.qml` | top | inside `screenshot-region.sh` only |
| `launcher` | `launcher/Launcher.qml` | overlay (3) | launcher open |
| `notifications` | `notification/Notification.qml` | overlay | a live card is on screen |
| `volume-osd` | `osd/VolumeOsd.qml` | overlay | volume OSD visible |
| `brightness-osd` | `osd/BrightnessOsd.qml` | overlay | brightness OSD visible |
| `recording-setup` | `recording/RecordingSetup.qml` | overlay | setup panel open |
| `shortcuts` | `shortcuts/Shortcuts.qml` | overlay | cheat sheet open |
| `filepicker` | `filepicker/FilePicker.qml` | overlay | portal request or wallpaper grid |
| `capture-history` | `capture/CaptureHistory.qml` | overlay | history open |

Everything from `launcher` down is transient: if it is still in `hyprctl layers`
after the panel closed, the surface is mapped but hidden, and the shell is leaking
a window (usually a `visible:` binding that no longer tracks the panel state).

## Reading the layers in one line

```sh
hyprctl layers | awk '/^Monitor/{m=$2} /Layer level/{lvl=$3}
  /namespace:/{for(i=1;i<=NF;i++) if($i=="namespace:") print m, "level", lvl, $(i+1)}'
```

Level numbers: `0` background, `1` bottom, `2` top, `3` overlay. Namespaces are
per monitor — a two-monitor session lists `frame` and `bar` once per output.

## Layer rules that depend on the namespace

Declared in `config/hypr/hyprland.lua`; the namespace string is the key, so
renaming a namespace silently drops its blur.

- `launcher`, `recording-setup`, `shortcuts`, `filepicker` — blur.
- `notifications-no-anim`, `screenshot-no-anim` — `no_anim`. For `notifications`
  the same rule carries `blur = true` + `ignore_alpha = 0`, so the frosted cards
  and the "no ghost band" fix live together.
- `filepicker-blur` — blur on the panel area only; the transparent outside stays
  sharp and click-through.
- `bar` and `frame` must never get blur: both are opaque, and Hyprland's blur eats
  the painted edge, exposing the wallpaper along the shoulder and the ring.
- `capture-history` and `workspace-wash` are opaque and need no blur rule.

## What a wrong namespace looks like

- `frame` missing → the ring/corner decoration vanished; check `Frame.qml` loaded
  and that `FrameService` did not crash (`log-gate.sh` would have caught it).
- `bar` present but the strip is empty → the shell is alive but `Bar.qml` failed to
  build; look for a `TypeError` in gate 2.
- Two `filepicker`/`wallpaper` handlers → Quickshell keeps the first registration
  and warns; the second panel never opens.
- `screenshot` still mapped after a capture → the overlay was not closed, which
  also leaves the frozen frame on top of the desktop.
