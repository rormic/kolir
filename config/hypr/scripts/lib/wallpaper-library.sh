#!/bin/sh
# Wallpaper library listing shared by random-wallpaper.sh and
# rotate-wallpaper.sh. Keeping the extension sets in one place means the
# Random bind, the automatic rotation and the picker's engine chips can never
# disagree about what counts as a wallpaper.
#
# The library defaults to ~/Pictures/wallpaper (the same folder kolir setup
# creates and the picker starts in). KOLIR_WALLPAPER_DIR overrides it, which is
# what the tests use to point the scripts at a throwaway folder.
#
# Sourced by zsh callers, so keep it POSIX.

# Prints the library directory (always one line).
kolir_wallpaper_library_dir() {
	printf '%s\n' "${KOLIR_WALLPAPER_DIR:-$HOME/Pictures/wallpaper}"
}

# Prints every still image in the library, one absolute path per line.
# A missing directory prints nothing instead of failing: an empty library is a
# normal first-run state.
kolir_wallpaper_list_images() {
	dir=$(kolir_wallpaper_library_dir)
	[ -d "$dir" ] || return 0
	find "$dir" -type f \
		\( -name '*.jpg' -o -name '*.jpeg' -o -name '*.png' -o -name '*.gif' \) \
		2>/dev/null
}

# Prints every video the mpvpaper backend can play, one path per line.
kolir_wallpaper_list_videos() {
	dir=$(kolir_wallpaper_library_dir)
	[ -d "$dir" ] || return 0
	find "$dir" -type f \
		\( -name '*.mp4' -o -name '*.webm' -o -name '*.mkv' -o -name '*.mov' \
		-o -name '*.m4v' -o -name '*.avi' \) 2>/dev/null
}
