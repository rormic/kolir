#!/bin/sh
# Prints the CPU busy percentage (0-100) over a short sampling window.
#
# WallpaperRotationService runs this once when a wallpaper change is due: the
# rotation is postponed while the machine is busy (a game, a build, a render),
# so the desktop never repaints under load. The sample is deliberately short
# (0.5 s) and one-shot, so an idle session pays nothing.
#
# /proc/stat reports cumulative jiffies per CPU class. The first line ("cpu")
# aggregates every core; idle time is idle + iowait, everything else is busy.
# The guest/guest_nice fields are already included in user/nice, so only the
# first eight counters are summed.
#
# Exit status: 0 with the percentage on stdout, 1 when /proc/stat cannot be
# read or the counters did not advance.

SAMPLE_SECONDS=0.5

read_cpu_counters() {
	awk '/^cpu / {
		total = 0
		for (i = 2; i <= 9 && i <= NF; i++)
			total += $i
		printf "%s %s\n", total, $5 + $6
	}' /proc/stat
}

first=$(read_cpu_counters) || exit 1
[ -n "$first" ] || exit 1

sleep "$SAMPLE_SECONDS"

second=$(read_cpu_counters) || exit 1
[ -n "$second" ] || exit 1

# shellcheck disable=SC2086
set -- $first $second
total_delta=$(( $3 - $1 ))
idle_delta=$(( $4 - $2 ))
[ "$total_delta" -gt 0 ] || exit 1

busy=$(( (total_delta - idle_delta) * 100 / total_delta ))
[ "$busy" -lt 0 ] && busy=0
[ "$busy" -gt 100 ] && busy=100

printf '%d\n' "$busy"
