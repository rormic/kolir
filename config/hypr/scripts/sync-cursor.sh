#!/bin/sh
# Keep the XWayland/Xcursor theme in sync with the session cursor.
#
# Hyprland runs this on start (and apply-cursor.sh does the same whenever the
# cursor pairing changes) so Qt 6 apps on XWayland, whose xcb-cursor backend
# reads the X resource Xcursor.theme instead of XCURSOR_THEME, never fall back
# to the default Adwaita pointers on buttons.
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SCRIPT_DIR/lib/theme.sh"

theme=""
if kolir_cursor_follows_theme; then
	theme_file=$(kolir_theme_state_file)
	mode=""
	if [ -r "$theme_file" ]; then
		mode=$(tr -d '[:space:]' <"$theme_file" 2>/dev/null)
	fi
	case $mode in
		light | dark)
			theme=$(kolir_cursor_theme "$mode")
			if [ -n "$theme" ]; then
				kolir_apply_cursor_theme "$mode" true
				exit 0
			fi
			;;
	esac
fi
theme=$(kolir_cursor_base_theme)
[ -n "$theme" ] || exit 0

kolir_sync_xcursor_resource "$theme" "$(kolir_cursor_size)"
