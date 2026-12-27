#!/bin/sh
# search-files.sh — recursive name search for the generic file picker.
#
# Usage: search-files.sh <directory> <query> [show-hidden]
#
# Prints the same tab-separated records as list-files.sh, in the order they are
# found so the picker can show partial results while the worker is still
# running:
#   dir<TAB><path><TAB><mtime><TAB><size>
#   file<TAB><path><TAB><mtime><TAB><size>
#
# Every entry below <directory> whose name contains <query> matches, ignoring
# case; the query is matched literally (`*`, `?` and `[` are not globs here).
# `show-hidden` is `1` (the default, kept for older callers) or `0`; with `0`
# dot entries are pruned and never descended into, so a search cannot leak files
# out of ~/.config while the picker's "Show hidden files" checkbox is off.
# Symlinks to directories are reported as dir records but never descended into,
# so a link cycle cannot hang the worker.
#
# At most 400 records are printed. When the tree holds more matches a final
# `limit<TAB>400` record tells the picker the list was truncated.
#
# The picker stops the worker as soon as the query or folder changes. Like
# list-files.sh, this wrapper first kills a worker left behind by a previous
# shell (same starting folder, any query) so two searches cannot compete.

set -eu

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    echo "usage: $0 <directory> <query> [show-hidden]" >&2
    exit 2
fi

src=$1
query=$2
show_hidden=${3:-1}

case $show_hidden in
0 | 1) ;;
*)
    echo "search-files.sh: show-hidden must be 0 or 1: $show_hidden" >&2
    exit 2
    ;;
esac

if [ ! -d "$src" ]; then
    echo "search-files.sh: not a directory: $src" >&2
    exit 1
fi

if [ -z "$query" ]; then
    exit 0
fi

limit=400

# Один `pgrep -f` замінює повний обхід /proc (по форку `tr` на кожен процес у
# системі). Шаблон звужує пошук до воркерів цього скрипта, а кожен знайдений pid
# усе одно звіряється з /proc/<pid>/cmdline, перш ніж його зупинити.
pids=$(pgrep -f -- '^(.*/)?sh .*search-files\.sh( |$)' 2>/dev/null) || pids=""
for pid in $pids; do
    [ "$pid" = "$$" ] && continue
    args=$(tr '\0' '\n' 2>/dev/null < "/proc/$pid/cmdline") || continue
    set -f
    old_ifs=$IFS
    IFS='
'
    set -- $args
    IFS=$old_ifs
    set +f
    [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || continue
    [ "${1##*/}" = "sh" ] || continue
    [ "${2##*/}" = "search-files.sh" ] || continue
    [ "$3" = "$src" ] || continue
    kill "$pid" 2>/dev/null || true
done

# Escape the glob characters so the typed text is matched literally by -iname.
pattern=$(printf '%s' "$query" | sed 's/[][*?\\]/\\&/g')
tab=$(printf '\t')

if [ "$show_hidden" = "1" ]; then
    find "$src" -mindepth 1 \( -type d -o -type f -o -type l \) \
        -iname "*$pattern*" -printf '%p\t%T@\t%s\n' 2>/dev/null
else
    # Prune dot entries first so a hidden directory is never descended into.
    find "$src" -mindepth 1 -name '.*' -prune -o \
        \( -type d -o -type f -o -type l \) -iname "*$pattern*" \
        -printf '%p\t%T@\t%s\n' 2>/dev/null
fi \
    | {
        count=0
        while IFS="$tab" read -r path mtime size; do
            [ -n "$path" ] || continue
            count=$((count + 1))
            if [ "$count" -gt "$limit" ]; then
                printf 'limit\t%s\n' "$limit"
                break
            fi
            if [ -d "$path" ]; then
                printf 'dir\t%s\t%s\t%s\n' "$path" "$mtime" "$size"
            else
                printf 'file\t%s\t%s\t%s\n' "$path" "$mtime" "$size"
            fi
        done
    }
