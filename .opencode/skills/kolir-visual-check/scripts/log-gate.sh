#!/bin/sh
# log-gate.sh — show only the shell-log lines the known-good baseline does not have.
#
# Quickshell's log is append-only across restarts, so the script slices it from the
# last "Launching config" line (the current session), strips ANSI colours, pointer
# addresses and random shell IDs, and compares against the baseline log.
#
# Usage:
#   log-gate.sh [--log PATH] [--baseline PATH] [--warn]
#
#   --log PATH       default ~/.cache/kolir/shell.log
#   --baseline PATH  default ~/.cache/kolir/qml-baseline.log
#                    pass /dev/null to treat every critical line as new
#   --warn           also print new WARN/ERROR lines (they never fail the gate)
#
# Exit: 0 no new critical line, 1 a new critical line, 2 a file is missing/unreadable.
#
# Critical patterns are the repo's regression criteria: a new ReferenceError,
# TypeError, "is not a type", missing module, binding loop, assign failure or
# undefined property means the change is broken even if the bar still draws.

set -u

cache=${XDG_CACHE_HOME:-$HOME/.cache}
log=$cache/kolir/shell.log
baseline=$cache/kolir/qml-baseline.log
show_warn=0

while [ $# -gt 0 ]; do
    case $1 in
        --log)      [ $# -ge 2 ] || { echo "log-gate.sh: --log needs a value" >&2; exit 2; }; log=$2; shift 2 ;;
        --baseline) [ $# -ge 2 ] || { echo "log-gate.sh: --baseline needs a value" >&2; exit 2; }; baseline=$2; shift 2 ;;
        --warn)     show_warn=1; shift ;;
        -h|--help)  sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "log-gate.sh: unknown argument: $1" >&2; exit 2 ;;
    esac
done

[ -r "$log" ] || { echo "log-gate.sh: cannot read $log" >&2; exit 2; }
[ "$baseline" = /dev/null ] || [ -r "$baseline" ] || {
    echo "log-gate.sh: cannot read baseline $baseline (pass --baseline /dev/null to skip it)" >&2
    exit 2
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/kolir-log-gate.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

# slice <file> — keep only the current session (from the last shell launch).
slice() {
    awk '/Launching config/ { buf = "" } { buf = buf $0 "\n" } END { printf "%s", buf }' "$1"
}

normalize() {
    sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g' \
        -e 's/0x[0-9a-fA-F]\{1,\}/0xPTR/g' \
        -e 's/"[0-9a-f]\{32\}"/"<shell>"/g' \
        -e 's#/by-id/[0-9a-zA-Z]\{1,\}/#/by-id/<id>/#g' \
        -e 's/[[:space:]]*$//'
}

crit='ReferenceError|TypeError|is not a type|is not installed|binding loop|Unable to assign|Cannot assign|Cannot read property|is not defined|is not a function|Cannot call method|module "[^"]*" is not'

slice "$log" > "$tmp/current.log"
if [ "$baseline" = /dev/null ]; then
    : > "$tmp/baseline.log"
else
    slice "$baseline" > "$tmp/baseline.log"
fi

{ normalize < "$tmp/current.log"  | grep -E "$crit" || true; } | sort -u > "$tmp/cur.crit"
{ normalize < "$tmp/baseline.log" | grep -E "$crit" || true; } | sort -u > "$tmp/base.crit"
comm -13 "$tmp/base.crit" "$tmp/cur.crit" > "$tmp/new.crit"

{ normalize < "$tmp/current.log"  | grep -E '(WARN|ERRO|ERROR)' || true; } | sort -u > "$tmp/cur.warn"
{ normalize < "$tmp/baseline.log" | grep -E '(WARN|ERRO|ERROR)' || true; } | sort -u > "$tmp/base.warn"
comm -13 "$tmp/base.warn" "$tmp/cur.warn" > "$tmp/new.warn"

new_crit=$(wc -l < "$tmp/new.crit" | tr -d ' ')
new_warn=$(wc -l < "$tmp/new.warn" | tr -d ' ')
cur_lines=$(wc -l < "$tmp/current.log" | tr -d ' ')
base_crit=$(wc -l < "$tmp/base.crit" | tr -d ' ')

echo "log:       $log ($cur_lines lines, current session)"
if [ "$baseline" = /dev/null ]; then
    echo "baseline:  none (every critical line counts as new)"
else
    echo "baseline:  $baseline ($base_crit critical lines)"
fi

if [ "$new_crit" -eq 0 ]; then
    echo "new critical: none"
else
    echo "new critical: $new_crit"
    sed 's/^/  /' "$tmp/new.crit"
fi

if [ "$new_warn" -eq 0 ]; then
    echo "new warnings: none"
elif [ "$show_warn" -eq 1 ]; then
    echo "new warnings: $new_warn"
    sed 's/^/  /' "$tmp/new.warn"
else
    echo "new warnings: $new_warn (rerun with --warn to print; icon/portal noise is usually harmless)"
fi

if [ "$new_crit" -ne 0 ]; then
    echo "result:    FAIL"
    exit 1
fi
echo "result:    PASS"
