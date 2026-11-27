# Screen frame styles

Two styles, one stored choice. `FrameService` owns the value and the state file;
`Frame.qml` paints it; `hyprland.lua` reads the same file so a reload already
starts in the right style.

```sh
kolir ipc frame status                  # prints: ring   (or: corners)
kolir ipc frame setStyle ring|corners
kolir ipc frame toggle
cat ~/.cache/quickshell/frame.json      # {"style":"corners"}
```

## Geometry contract

| Value | ring | corners |
| --- | --- | --- |
| `general:gaps_out` | `4 4 4 4` | `0 0 0 0` |
| Side/bottom strips | painted, `surfaceContainerLow` | hidden |
| Top corners | `surfaceContainerLow` | `surfaceContainerLow` (same as the bar) |
| Bottom corners | `surfaceContainerLow` | pure black (`Colors.frameCorner`) |
| Ring thickness | `Dimensions.frame.thickness` = 4 | 0 |

Shared, both styles:

- Corner radius `Dimensions.frame.radius` = `decoration.rounding + border_size`
  = 28 + 2 = 30.
- The frame path starts at `Dimensions.bar.height` (30), because `Bar.qml` paints
  the bar strip above it.
- `Frame.qml` sits on `WlrLayer.Bottom` with an empty input mask, so windows are
  composited above it and their borders are never clipped.

## What `corners.sh` checks

It grabs one full-monitor frame, crops 8×8 physical pixels at each screen corner
(the window's own 30 px rounding leaves the extreme corner empty, so the crop sees
only the frame), and prints each corner's mean luma via ffmpeg `signalstats`.

- `ring` — all four corners must match each other (delta ≤ 6).
- `corners` — top pair matches, bottom pair matches **and** is dark (< 24).
- Either style — the printed gaps must equal the table above; a mismatch is a
  failure even when the pixels look right, because the next `hyprctl reload` will
  show the other value.

Dark theme reference: `surfaceContainerLow` reads around 40–50 YAVG, black around
16, a light theme's `surfaceContainerLow` is 200+.

```sh
sh .opencode/skills/kolir-visual-check/scripts/corners.sh              # assert + crops
sh .opencode/skills/kolir-visual-check/scripts/corners.sh --size 40    # eyeball crops
```

`--size` above ~8 starts including the window border and the window's shadow, so
keep it small for assertions and large only for a visual check.

## Failure modes, in the order they actually happen

1. **Gaps and style disagree** — `frame.json` says corners but
   `hyprctl getoption general:gaps_out` still reports `4 4 4 4`. The shell's
   `hyprctl eval` did not run: check `FrameService` and the log.
2. **Translucent ring or sheet** — the ring tinted with the wallpaper. Both the
   ring and every sheet body must use the opaque `surfaceContainerLow`; 6 % alpha
   is clearly visible in the dark theme.
3. **Blur on `bar`** — adds a blur rule to the `bar` namespace and the strip's
   painted edge softens, letting the wallpaper bleed along the shoulder and pour.
4. **Shoulder ledge** — a vertical 4 px step before the sheet's concave fillet.
   The arc must start exactly at the bar's bottom edge, not
   `Dimensions.frame.thickness` below it.
5. **Bottom corners grey in `corners` style** — the black spandrel is painting
   `surfaceContainerLow` (a copy-paste regression), or the black corner is behind
   it.
6. **Restart flash** — after `kolir reload` the ring style appears for a beat
   before the saved corners paint. `hyprland.lua` must read `frame.json` before
   `hl.config`, not only the shell after startup.
7. **Clipped window border** — the frame was moved into the top-layer `bar`
   surface, so windows can no longer draw over it.

## After changing the frame

Run the corners script in both styles, and also check an edge sheet (battery or
notification) in both: the `floating`/`corner` branch must not change the edge
sheets' shoulder or pour.

```sh
kolir ipc frame setStyle corners && sh .opencode/skills/kolir-visual-check/scripts/corners.sh
kolir ipc frame setStyle ring    && sh .opencode/skills/kolir-visual-check/scripts/corners.sh
hyprctl reload && hyprctl getoption general:gaps_out      # must keep the saved value
```
