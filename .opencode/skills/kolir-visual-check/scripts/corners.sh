#!/bin/sh
# corners.sh — assert the screen frame's four corners and the gaps that go with them.
#
# Grabs one full-monitor frame, crops 8x8 physical pixels at each screen corner
# (the window's own 30 px rounding keeps the extreme corner empty, so the crop
# sees only the frame), and reports each corner's mean luma.
#
# Usage:
#   corners.sh [--size N] [--out DIR] [--monitor NAME]
#
#   --size N        corner crop edge in physical pixels (default 8; above ~8 the
#                   window border and shadow creep in, so keep it small to assert)
#   --out DIR       where to write full.png and the corner crops
#                   (default: ${TMPDIR:-/tmp/opencode}/kolir-corners/<timestamp>)
#   --monitor NAME  check this output instead of $KOLIR_MONITOR / the focused one
#
# Exit: 0 all checks pass, 1 an assertion failed, 2 a prerequisite is missing.
#
# Expectations come from ~/.cache/quickshell/frame.json:
#   ring    -> gaps 4 4 4 4, all four corners share one colour
#   corners -> gaps 0 0 0 0, top pair matches, bottom pair matches and is dark
#
# See references/frame-styles.md for the geometry contract.

set -u

size=8
out=""
want_monitor=${KOLIR_MONITOR:-}

while [ $# -gt 0 ]; do
    case $1 in
        --size)    [ $# -ge 2 ] || { echo "corners.sh: --size needs a value" >&2; exit 2; }; size=$2; shift 2 ;;
        --out)     [ $# -ge 2 ] || { echo "corners.sh: --out needs a value" >&2; exit 2; }; out=$2; shift 2 ;;
        --monitor) [ $# -ge 2 ] || { echo "corners.sh: --monitor needs a value" >&2; exit 2; }; want_monitor=$2; shift 2 ;;
        -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "corners.sh: unknown argument: $1" >&2; exit 2 ;;
    esac
done

case $size in
    ''|*[!0-9]*) echo "corners.sh: --size must be a positive integer" >&2; exit 2 ;;
esac
[ "$size" -ge 1 ] || { echo "corners.sh: --size must be at least 1" >&2; exit 2; }

for tool in hyprctl grim ffmpeg; do
    command -v "$tool" >/dev/null 2>&1 || { echo "corners.sh: missing dependency: $tool" >&2; exit 2; }
done

monitor_name() {
    if [ -n "$want_monitor" ]; then
        printf '%s\n' "$want_monitor"
        return
    fi
    hyprctl monitors 2>/dev/null | awk '
        /^Monitor / { name = $2; if (first == "") first = name }
        /focused: yes/ { print name; found = 1; exit }
        END { if (!found) print (first != "" ? first : "DP-1") }'
}

state=${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/frame.json
style=""
if [ -r "$state" ]; then
    style=$(sed -n 's/.*"style"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' "$state" | head -1)
fi
if [ "$style" != "ring" ] && [ "$style" != "corners" ]; then
    [ -r "$state" ] || echo "corners.sh: $state is missing, assuming ring" >&2
    style=ring
fi

gaps=$(hyprctl getoption general:gaps_out 2>/dev/null | sed -n 's/^css gap data: //p' | head -1)
[ -n "$gaps" ] || gaps=$(hyprctl getoption general:gaps_out 2>/dev/null | sed -n 's/^int: //p' | head -1)
[ -n "$gaps" ] || gaps="unknown"

if [ "$style" = "ring" ]; then
    want_gaps="4 4 4 4"
else
    want_gaps="0 0 0 0"
fi

name=$(monitor_name)
[ -n "$name" ] || { echo "corners.sh: could not resolve a monitor" >&2; exit 2; }

if [ -z "$out" ]; then
    out=${TMPDIR:-/tmp/opencode}/kolir-corners/$(date +%Y%m%d-%H%M%S)
fi
mkdir -p "$out" || exit 2

full=$out/full.png
if ! grim -o "$name" "$full" 2>"$out/grim.err"; then
    echo "corners.sh: grim failed for output $name: $(cat "$out/grim.err")" >&2
    exit 2
fi

# crop <name> <x> <y> — x/y are ffmpeg expressions (iw/ih are available).
crop() {
    ffmpeg -v error -y -i "$full" -vf "crop=$size:$size:$2:$3" "$out/$1.png" ||
        echo "corners.sh: crop $1 failed" >&2
}

crop tl 0 0
crop tr "iw-$size" 0
crop bl 0 "ih-$size"
crop br "iw-$size" "ih-$size"

yavg() {
    ffmpeg -v error -i "$out/$1.png" -vf "format=gray,signalstats,metadata=print:file=-" \
        -f null - 2>&1 | sed -n 's/.*signalstats\.YAVG=//p' | head -1
}

tl=$(yavg tl); tr=$(yavg tr); bl=$(yavg bl); br=$(yavg br)
for v in "$tl" "$tr" "$bl" "$br"; do
    case $v in
        ''|*[!0-9.]*) echo "corners.sh: could not measure a corner (ffmpeg signalstats)" >&2; exit 2 ;;
    esac
done

delta() { awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = -d; printf "%.1f", d }'; }
le() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a <= b) }'; }
fmt() { awk -v v="$1" 'BEGIN { printf "%.1f", v }'; }

top_d=$(delta "$tl" "$tr")
bottom_d=$(delta "$bl" "$br")
all_d=$(delta "$tl" "$bl")
all_d2=$(delta "$tr" "$br")
bottom_max=$(awk -v a="$bl" -v b="$br" 'BEGIN { print (a > b ? a : b) }')

fail=0
checks=""

note() { checks="$checks$(printf '%-13s' "$1")$2\n"; }

# top pair — both styles paint the upper spandrels with the bar colour
if le "$top_d" 6; then note "top pair" "ok   Δ$top_d"; else note "top pair" "FAIL Δ$top_d"; fail=1; fi

if [ "$style" = "corners" ]; then
    if le "$bottom_d" 6; then note "bottom pair" "ok   Δ$bottom_d"; else note "bottom pair" "FAIL Δ$bottom_d"; fail=1; fi
    if le "$bottom_max" 24; then note "bottom dark" "ok   $(fmt "$bottom_max")"; else note "bottom dark" "FAIL $(fmt "$bottom_max") (expected < 24)"; fail=1; fi
else
    if le "$all_d" 6 && le "$all_d2" 6; then
        note "ring uniform" "ok   Δtl-bl $all_d, Δtr-br $all_d2"
    else
        note "ring uniform" "FAIL Δtl-bl $all_d, Δtr-br $all_d2"; fail=1
    fi
fi

if [ "$gaps" = "$want_gaps" ]; then
    note "gaps" "ok   $gaps"
else
    note "gaps" "FAIL $gaps (expected $want_gaps for $style)"; fail=1
fi

echo "monitor: $name"
echo "style:   $style ($state)"
echo "frame:   $full"
printf 'corners: tl %s  tr %s  bl %s  br %s\n' "$(fmt "$tl")" "$(fmt "$tr")" "$(fmt "$bl")" "$(fmt "$br")"
printf '%b' "$checks"

if [ "$fail" -ne 0 ]; then
    echo "result:  FAIL"
    exit 1
fi
echo "result:  PASS"
