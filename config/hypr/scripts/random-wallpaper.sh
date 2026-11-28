#!/usr/bin/env zsh
# Picks a random wallpaper for the active backend (images for awww, videos for
# mpvpaper) and applies it. A backend with no matching files falls back to an
# image so the bind never does nothing.
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib/monitors.sh"
. "$SCRIPT_DIR/lib/awww.sh"
. "$SCRIPT_DIR/lib/mpvpaper.sh"
. "$SCRIPT_DIR/lib/wallpaper.sh"
. "$SCRIPT_DIR/lib/wallpaper-library.sh"

WALLPAPER_DIR=$(kolir_wallpaper_library_dir)

if [ "$(kolir_wallpaper_backend)" = "mpvpaper" ]; then
    bg=$(kolir_wallpaper_list_videos | shuf -n 1)
    if [ -z "$bg" ]; then
        echo "random-wallpaper.sh: the video backend is active but '$WALLPAPER_DIR' has no videos; falling back to an image" >&2
        bg=$(kolir_wallpaper_list_images | shuf -n 1)
    fi
else
    bg=$(kolir_wallpaper_list_images | shuf -n 1)
fi

if [ -z "$bg" ]; then
    echo "random-wallpaper.sh: no wallpapers in '$WALLPAPER_DIR'" >&2
    exit 1
fi

sh "$SCRIPT_DIR/set-wallpaper.sh" "$bg" || exit 1
sh "$SCRIPT_DIR/generate-colors.sh"
