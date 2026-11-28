#!/usr/bin/env python3
"""Shuffle-bag wallpaper picker and dark/light classifier for kolir.

The Hyprland scripts own the wallpaper library listing and the actual apply
step; this helper only decides *which* file comes next. It reads one path per
line on stdin, so the extension sets stay in lib/wallpaper-library.sh.

Commands
--------
choose   Print the next path and advance the bag.
status   Print cache-only JSON for the settings card (never runs ffmpeg).
reset    Empty the shuffle bag.

Theme filter
------------
With --match-theme on, the bag is restricted to the requested theme. Dark and
light wallpapers form separate pools, so time spent in the dark theme never
"uses up" light wallpapers (the bag is filtered against the current pool and
rebuilt only when it runs out).

Classification
--------------
Each image is decoded to a 16x16 RGB sample with ffmpeg and reduced to the
median of its gamma-encoded Rec.601 luma. The median (not the mean) keeps a
mostly black wallpaper with one bright spot on the dark side. Results are
cached by path + mtime, so a library is classified once. Without ffmpeg the
helper reports theme_available=false and every command falls back to all
wallpapers instead of failing.

Output is one path (choose) or one compact JSON object (status); failures exit
1 with a human message on stderr.
"""

import argparse
import json
import os
import random
import shutil
import statistics
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

SAMPLE = 16
DARK_THRESHOLD = 0.5
CLASSIFY_TIMEOUT = 20
MAX_CLASSIFIERS = 4
BAG_VERSION = 1
CACHE_VERSION = 1

FFMPEG = shutil.which("ffmpeg")


def read_json(path, default):
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else default
    except (OSError, ValueError):
        return default


def write_json(path, data):
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=".wallpaper.", dir=directory)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(data, handle, separators=(",", ":"))
            handle.write("\n")
        os.replace(temporary, path)
    except Exception:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise


def read_paths():
    paths = []
    seen = set()
    for line in sys.stdin.read().splitlines():
        path = line.rstrip("\r")
        if path == "" or path in seen:
            continue
        seen.add(path)
        paths.append(path)
    return paths


def mtime_ns(path):
    try:
        return os.stat(path).st_mtime_ns
    except OSError:
        return None


def sample_luma(path):
    if FFMPEG is None:
        return None
    try:
        result = subprocess.run(
            [
                FFMPEG, "-nostdin", "-v", "error", "-i", path,
                "-vf", f"scale={SAMPLE}:{SAMPLE}:flags=area",
                "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=CLASSIFY_TIMEOUT,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None

    data = result.stdout
    if result.returncode != 0 or len(data) < SAMPLE * SAMPLE * 3:
        return None

    luma = []
    for index in range(0, SAMPLE * SAMPLE * 3, 3):
        luma.append(
            (0.299 * data[index] + 0.587 * data[index + 1]
             + 0.114 * data[index + 2]) / 255.0
        )
    return statistics.median(luma)


def load_analysis(cache_path):
    cache = read_json(cache_path, {})
    images = cache.get("images")
    return images if isinstance(images, dict) else {}


def cached_entry(images, path, mtime):
    entry = images.get(path)
    if not isinstance(entry, dict):
        return None
    if entry.get("mtime") != mtime or not isinstance(entry.get("dark"), bool):
        return None
    return entry


def classify(paths, cache_path):
    """Return {path: {mtime, luma, dark}} for every readable image."""
    images = load_analysis(cache_path)
    result = {}
    missing = []

    for path in paths:
        mtime = mtime_ns(path)
        if mtime is None:
            continue
        entry = cached_entry(images, path, mtime)
        if entry is not None:
            result[path] = entry
        else:
            missing.append((path, mtime))

    if missing and FFMPEG is not None:
        workers = max(1, min(MAX_CLASSIFIERS, os.cpu_count() or 2))
        with ThreadPoolExecutor(max_workers=workers) as pool:
            luma_values = list(pool.map(sample_luma, [path for path, _ in missing]))
        for (path, mtime), luma in zip(missing, luma_values):
            if luma is None:
                continue
            result[path] = {
                "mtime": mtime,
                "luma": round(luma, 4),
                "dark": luma < DARK_THRESHOLD,
            }

    if FFMPEG is not None:
        previous = load_analysis(cache_path)
        if missing or set(previous) != set(result):
            write_json(
                cache_path,
                {"version": CACHE_VERSION, "images": result},
            )
    return result


def count_known(paths, images):
    dark = 0
    light = 0
    pending = 0
    for path in paths:
        mtime = mtime_ns(path)
        entry = cached_entry(images, path, mtime) if mtime is not None else None
        if entry is None:
            pending += 1
        elif entry["dark"]:
            dark += 1
        else:
            light += 1
    return dark, light, pending


def wanted_theme(args):
    if args.match_theme == "on" and args.theme in ("dark", "light"):
        return args.theme
    return ""


def pool_for(paths, analysis, theme):
    """Theme-filtered pool, or every path when the filter cannot apply."""
    if theme == "" or FFMPEG is None:
        return paths
    matching = [
        path for path in paths
        if analysis.get(path, {}).get("dark") == (theme == "dark")
    ]
    return matching if matching else paths


def command_status(args):
    paths = read_paths()
    images = load_analysis(args.cache)
    dark, light, pending = count_known(paths, images)
    theme = wanted_theme(args)
    pool = len(pool_for(paths, images, theme))

    state = read_json(args.bag, {})
    bag = state.get("bag")
    bag = [path for path in bag if isinstance(path, str)] if isinstance(bag, list) else []

    print(json.dumps({
        "backend": args.backend,
        "images": len(paths),
        "dark": dark,
        "light": light,
        "pending": pending,
        "pool": pool,
        "bag": len(bag),
        "theme": theme,
        "matchTheme": args.match_theme == "on",
        "themeAvailable": FFMPEG is not None,
        "last": state.get("last") if isinstance(state.get("last"), str) else "",
    }, separators=(",", ":")))
    return 0


def command_reset(args):
    write_json(args.bag, {"version": BAG_VERSION, "bag": [], "last": ""})
    return 0


def command_choose(args):
    paths = read_paths()
    if not paths:
        print("wallpaper rotation: the wallpaper library has no images", file=sys.stderr)
        return 1

    analysis = classify(paths, args.cache)
    theme = wanted_theme(args)
    pool = pool_for(paths, analysis, theme)
    pool_set = set(pool)

    state = read_json(args.bag, {})
    bag = state.get("bag")
    bag = [path for path in bag if isinstance(path, str)] if isinstance(bag, list) else []
    last = state.get("last") if isinstance(state.get("last"), str) else ""

    candidates = [path for path in bag if path in pool_set]
    if not candidates:
        candidates = list(pool)
        random.shuffle(candidates)
        # A fresh bag must not reopen with the wallpaper that is already on
        # screen; swapping the first two is enough and keeps the rest random.
        if len(candidates) > 1 and candidates[0] == last:
            candidates[0], candidates[1] = candidates[1], candidates[0]

    chosen = candidates[0]
    write_json(args.bag, {
        "version": BAG_VERSION,
        "bag": candidates[1:],
        "last": chosen,
    })
    print(chosen)
    return 0


def add_pick_arguments(parser):
    parser.add_argument("--cache", required=True, help="classification cache JSON")
    parser.add_argument("--bag", required=True, help="shuffle bag state JSON")
    parser.add_argument("--theme", default="", help="dark or light")
    parser.add_argument("--match-theme", choices=("on", "off"), default="on")


def build_parser():
    parser = argparse.ArgumentParser(description="kolir wallpaper rotation picker")
    subparsers = parser.add_subparsers(dest="command", required=True)

    choose = subparsers.add_parser("choose")
    add_pick_arguments(choose)
    choose.set_defaults(func=command_choose)

    status = subparsers.add_parser("status")
    add_pick_arguments(status)
    status.add_argument("--backend", default="awww")
    status.set_defaults(func=command_status)

    reset = subparsers.add_parser("reset")
    reset.add_argument("--bag", required=True)
    reset.set_defaults(func=command_reset)

    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    try:
        return args.func(args)
    except OSError as error:
        print(f"wallpaper rotation: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
