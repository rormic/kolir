---
name: Kolir Visual Check
description: Verify a change to kolir's Quickshell/Hyprland config without damaging the live session — static gates (tools/check.sh, qmllint against its baseline), a shell restart with a log diff against the known-good baseline, structural checks (layer namespaces, frame gaps, configerrors, IPC smoke calls), and grim frame captures of the screen corners and sheets. Use after editing anything under config/quickshell/**, config/hypr/**, config/matugen/** or tools/kolir.py.
---

# Kolir Visual Check

One change, four gates. Run them in order and stop at the first FAIL — a broken
palette is noise, a broken shell is a lost session.

| Gate | Catches | Cost |
| --- | --- | --- |
| 1. Static | syntax, undefined properties, QML type errors | ~20 s |
| 2. Restart | runtime errors, binding loops, failed service startup | ~5 s |
| 3. Structure | wrong layer, wrong gaps, config errors, dead IPC | ~5 s |
| 4. Visual | wrong colours, clipped corners, missing/extra surfaces | ~30 s |

Everything the gates write goes to `/tmp/opencode/` (or `$TMPDIR`). Never create
test state in `~/.config`, `~/.cache/quickshell` or `~/.cache/kolir`.

## 0. Preconditions

- `hyprctl`, `qs`, `grim`, `ffmpeg`, `qmllint`, `python3` on `PATH`.
- Baselines exist: `~/.cache/kolir/qml-baseline.log` (startup log) and
  `~/.cache/kolir/qml-lint-baseline.txt` (full qmllint output). If either is
  missing, capture it **before** editing, otherwise gate 2 cannot tell a new
  warning from old noise.
- The shell is running: `pgrep -af '[q]s -p'` must show one process. Two shells
  fight over IPC target names (Quickshell keeps the first registration and logs
  `another handler is registered for target …`), so never start a second
  full config next to the live one.
- Commands below are relative to the repository root. The skill's own files live
  in `.opencode/skills/kolir-visual-check/` (`references/`, `scripts/`).

## 1. Static gate

```sh
sh tools/check.sh
```

It stops at the first failing category (qmllint, `py_compile`, shell syntax) and
lists every failing file. A `skip` means the tool is missing, not that the
category passed.

Then diff the lint output against the baseline to catch categories the baseline
already carries:

```sh
QMLLINT=/usr/lib/qt6/bin/qmllint; [ -x "$QMLLINT" ] || QMLLINT=qmllint
"$QMLLINT" $(find config/quickshell -name '*.qml' | sort) \
  > /tmp/opencode/lint-now.txt 2>&1 || true
norm() { sed -E 's/^[^:]+:[0-9]+:[0-9]+: //' | sort -u; }
comm -13 <(norm < ~/.cache/kolir/qml-lint-baseline.txt) \
         <(norm < /tmp/opencode/lint-now.txt)
```

Empty output = only known warnings. Anything printed is new: drop the `norm`
filter and re-run qmllint on the touched files to get line numbers.
Known false positives: `missing-property` and `unqualified-access` for
`Dimensions` / `Typography` / `Icons` singleton members.

## 2. Restart gate

```sh
kolir reload                      # or: kolir shell   (foreground, first look)
sh .opencode/skills/kolir-visual-check/scripts/log-gate.sh
```

`log-gate.sh` slices `~/.cache/kolir/shell.log` from the last shell launch,
normalises volatile parts (ANSI, pointers, shell IDs), and prints only the lines
the baseline does not already contain. It exits 1 on a new critical line:
`ReferenceError`, `TypeError`, `is not a type`, `module … is not installed`,
`binding loop`, `Unable to assign`, `Cannot read property`, `is not defined`,
`is not a function`. Use `--warn` to also list new `WARN` lines (icon lookups and
`qt.qpa.*` chatter are usually harmless, but a new `qml:` warning is not).

Anything that changes palette, theme or font must be re-checked after the
restart: the log alone does not prove `Colors` resolved.

## 3. Structural gate

```sh
hyprctl configerrors                                   # must print nothing
hyprctl layers | awk '/^Monitor/{m=$2} /Layer level/{lvl=$3}
  /namespace:/{for(i=1;i<=NF;i++) if($i=="namespace:") print m, "level", lvl, $(i+1)}'
sh .opencode/skills/kolir-visual-check/scripts/corners.sh
```

Expected baseline set with nothing open: `awww-daemon` or `mpvpaper` on level 0
(background), `frame` on level 1 (bottom), `bar` on level 2 (top). Every other
namespace in `references/layer-namespaces.md` appears only while its surface is
open — a namespace that stays mapped after the panel closed is the bug.

`corners.sh` reads `~/.cache/quickshell/frame.json`, prints
`hyprctl getoption general:gaps_out`, grabs one full-monitor frame, crops the four
corners and reports each corner's mean luma. It fails when the top pair or the
bottom pair disagree, or when the gaps do not match the saved style. Colour
expectations per style are in `references/frame-styles.md`.

IPC smoke calls for the area you touched, for example:

```sh
kolir ipc settings toggle; kolir ipc settings status
kolir ipc calendar open;  kolir ipc calendar status
kolir ipc frame toggle;   kolir ipc frame status
kolir ipc wallpaper backendStatus
```

A target that answers with an error string is worse than a missing panel: the
handler is registered but its method threw.

## 4. Visual gate

Corners are automated; everything else is one `grim` and a look.

```sh
# whole screen, then open the shot in any viewer
grim -o "$(hyprctl monitors | awk '/^Monitor/{n=$2} /focused: yes/{print n; exit}')" \
     /tmp/opencode/bar.png

# a sheet: open, capture, close
kolir ipc volume open
grim -o DP-1 /tmp/opencode/sound.png
kolir ipc volume close
```

Do not trust "it renders": check the specific thing that changed.

- **Frame**: run both styles, `kolir ipc frame setStyle ring|corners`, and look at
  all four corners. `scripts/corners.sh` asserts the pixels, the eye catches the
  ledge, the fringe and the clipped window border.
- **Sheets**: the body must be flush with the physical screen edge on its anchor
  side (settings left, the other sheets right), the shoulder fillet must be
  tangent to the bar and to the body, the pour must reach the corner. A closed
  sheet must leave no shadow, no scrim and no pointer-cursor weirdness.
- **Bar**: the controls sit in the control row, the statuses in the status zone,
  the workspaces pill stays on the true screen centre.
- **Palette**: sample the bar twice, before and after `kolir ipc appearance
  setMode light|dark`; the crossfade must pass through intermediate values, not
  jump from the placeholder constants.

## 5. Isolation gate

Do not test destructive states on the session. Frame styles, palette modes, battery
states, charging blooms, page layouts without hardware — all of these have a
throwaway-config recipe in `references/throwaway-config.md`: a `/tmp/opencode`
`PanelWindow` that imports the real component, an isolated `HOME`, `grim` frames,
and a `pkill` to clean up.

## 6. Traps that look like visual bugs

- `Hyprland.dispatch()` runs Lua: send `hl.dsp.focus({ workspace = 3 })`, never
  `workspace 3`.
- `hyprctl keyword` and `setprop` are rejected in Lua-config mode; `getprop` and
  `eval` work.
- `FilePicker.qml` is the only `wallpaper` IPC handler. A second one logs a
  "handler already registered" warning and silently does nothing.
- `EmbeddedSheet` is gated by `visible: modal`; removing that gate makes a closed
  sheet steal the pointing-hand cursor from the open one.
- `Colors` owns the palette crossfade, including the `_on*` alias trick for
  `onPrimary` and friends. Adding a `Behavior on color` to a component duplicates it.
- `general:gaps_out` must follow `frame.json` at runtime *and* after `hyprctl
  reload`; a mismatch is the first symptom of a broken `FrameService` write.
- `notifications` keeps `no_anim` **and** `blur` in one layer rule; splitting them
  either brings back the ghost band or kills the frost.
- The `wl-paste` / `pactl subscribe` / `udevadm` watchers run through their
  wrapper scripts. Replacing one with a plain command leaves an orphan per restart.

## 7. Report

State each gate as PASS / FAIL / SKIPPED, then the evidence:

```
1 static   PASS   sh tools/check.sh ok; 0 new lint categories
2 restart  PASS   0 new critical lines (log-gate.sh)
3 structure PASS  namespaces frame/bar; gaps 0 0 0 0 == corners; configerrors empty
4 visual   PASS   top pair Δ1.2, bottom pair Δ0.4 (corners), shots: /tmp/opencode/…
not covered: real charger plug (needs hardware), Google sync (needs account)
```

Never claim a gate passed from reading code. If a check could not run, say which
and why.
