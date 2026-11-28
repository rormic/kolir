#!/usr/bin/env zsh
# Applies the next wallpaper from a shuffle bag, optionally restricted to
# dark or light wallpapers so the desktop follows the active theme.
#
# The schedule lives in Quickshell's WallpaperRotationService; this script only
# picks one file, applies it and regenerates the palette. The bag and the
# dark/light analysis cache are kept under ~/.cache/kolir, so a shell restart
# continues the same rotation instead of starting over.
#
# Usage:
#   rotate-wallpaper.sh [--theme dark|light] [--match-theme on|off]
#   rotate-wallpaper.sh --status [--theme …] [--match-theme on|off]
#   rotate-wallpaper.sh --reset
#
# --status prints one JSON object for the settings card and never changes the
# wallpaper. Exit status is 0 on success, 1 when the wallpaper could not be
# applied (or the library is empty) and 2 on bad arguments.
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
. "$SCRIPT_DIR/lib/root.sh" || exit 1
. "$SCRIPT_DIR/lib/monitors.sh"
. "$SCRIPT_DIR/lib/awww.sh"
. "$SCRIPT_DIR/lib/mpvpaper.sh"
. "$SCRIPT_DIR/lib/wallpaper.sh"
. "$SCRIPT_DIR/lib/wallpaper-library.sh"

ROOT=$(kolir_root "$SCRIPT_DIR") || {
    echo "rotate-wallpaper.sh: cannot find the kolir root (set KOLIR_ROOT)" >&2
    exit 1
}
HELPER=$ROOT/config/quickshell/scripts/wallpaper-rotation.py
if [ ! -r "$HELPER" ]; then
    echo "rotate-wallpaper.sh: missing helper '$HELPER'" >&2
    exit 1
fi

CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/kolir
ANALYSIS=$CACHE_DIR/wallpaper-analysis.json
BAG=$CACHE_DIR/wallpaper-rotation-state.json

THEME=""
MATCH_THEME=on
MODE=rotate

while [ $# -gt 0 ]; do
    case $1 in
        --theme)
            THEME=${2:-}
            shift 2
            ;;
        --match-theme)
            MATCH_THEME=${2:-on}
            shift 2
            ;;
        --status)
            MODE=status
            shift
            ;;
        --reset)
            MODE=reset
            shift
            ;;
        -h | --help)
            sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "rotate-wallpaper.sh: unknown argument '$1'" >&2
            exit 2
            ;;
    esac
done

case $THEME in
    "" | dark | light) ;;
    *)
        echo "rotate-wallpaper.sh: --theme must be dark or light" >&2
        exit 2
        ;;
esac
case $MATCH_THEME in
    on | off) ;;
    *)
        echo "rotate-wallpaper.sh: --match-theme must be on or off" >&2
        exit 2
        ;;
esac

if [ "$MODE" = "status" ]; then
    kolir_wallpaper_list_images |
        python3 "$HELPER" status \
            --cache "$ANALYSIS" \
            --bag "$BAG" \
            --theme "$THEME" \
            --match-theme "$MATCH_THEME" \
            --backend "$(kolir_wallpaper_backend)"
    exit $?
fi

if [ "$MODE" = "reset" ]; then
    python3 "$HELPER" reset --bag "$BAG"
    exit $?
fi

# Rotating a video restarts mpvpaper and drops a visible frame; the shell
# pauses the schedule instead of doing that, so this is only a safety net.
if [ "$(kolir_wallpaper_backend)" = "mpvpaper" ]; then
    echo "rotate-wallpaper.sh: video wallpapers are active; rotation is paused" >&2
    exit 1
fi

NEXT=$(kolir_wallpaper_list_images |
    python3 "$HELPER" choose \
        --cache "$ANALYSIS" \
        --bag "$BAG" \
        --theme "$THEME" \
        --match-theme "$MATCH_THEME") || exit $?

if [ -z "$NEXT" ]; then
    echo "rotate-wallpaper.sh: the helper did not choose a wallpaper" >&2
    exit 1
fi

if ! sh "$SCRIPT_DIR/set-wallpaper.sh" "$NEXT"; then
    echo "rotate-wallpaper.sh: could not apply '$NEXT'" >&2
    exit 1
fi

# The palette follows the wallpaper (the Appearance choice). A Matugen failure
# must not report the wallpaper change as failed, or the schedule would retry
# and skip another image.
if ! sh "$SCRIPT_DIR/generate-colors.sh"; then
    echo "rotate-wallpaper.sh: wallpaper applied, but the palette could not be regenerated" >&2
fi

printf '%s\n' "$NEXT"
