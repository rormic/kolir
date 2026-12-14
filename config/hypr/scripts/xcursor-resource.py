#!/usr/bin/env python3
"""Publish Xcursor.theme / Xcursor.size in Xwayland's RESOURCE_MANAGER.

Qt 6's xcb-cursor backend reads the cursor theme from the X resource
Xcursor.theme, not from XCURSOR_THEME or gsettings. Without the resource it
falls back to the `default` cursor theme (often Adwaita via
~/.local/share/icons/default), so an XWayland Qt app such as Audacity can show
Adwaita pointers on buttons while the compositor draws the configured theme.

The other RESOURCE_MANAGER entries are preserved and only the two Xcursor keys
are replaced. A missing DISPLAY or libX11 is a silent no-op so the helper is
safe in a TTY or a session where XWayland has not started yet.
"""

from __future__ import annotations

import ctypes
import ctypes.util
import os
import sys

XCURSOR_KEYS = ("Xcursor.theme", "Xcursor.size")


def update_resource_manager(theme: str, size: int | None) -> None:
    display_name = os.environ.get("DISPLAY")
    if not theme or not display_name:
        return
    library = ctypes.util.find_library("X11")
    if not library:
        return

    x11 = ctypes.CDLL(library)
    x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x11.XOpenDisplay.restype = ctypes.c_void_p
    x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
    x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
    x11.XDefaultRootWindow.restype = ctypes.c_ulong
    x11.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    x11.XInternAtom.restype = ctypes.c_ulong
    x11.XGetWindowProperty.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.c_ulong,
        ctypes.c_long,
        ctypes.c_long,
        ctypes.c_int,
        ctypes.c_ulong,
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_void_p),
    ]
    x11.XGetWindowProperty.restype = ctypes.c_int
    x11.XChangeProperty.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.c_ulong,
        ctypes.c_ulong,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_void_p,
        ctypes.c_int,
    ]
    x11.XChangeProperty.restype = ctypes.c_int
    x11.XFree.argtypes = [ctypes.c_void_p]
    x11.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]

    display = x11.XOpenDisplay(None)
    if not display:
        return
    try:
        root = x11.XDefaultRootWindow(display)
        manager = x11.XInternAtom(display, b"RESOURCE_MANAGER", 0)
        string = x11.XInternAtom(display, b"STRING", 0)

        actual_type = ctypes.c_ulong()
        actual_format = ctypes.c_int()
        nitems = ctypes.c_ulong()
        bytes_after = ctypes.c_ulong()
        prop = ctypes.c_void_p()
        data = b""
        status = x11.XGetWindowProperty(
            display,
            root,
            manager,
            0,
            1 << 20,
            0,
            string,
            ctypes.byref(actual_type),
            ctypes.byref(actual_format),
            ctypes.byref(nitems),
            ctypes.byref(bytes_after),
            ctypes.byref(prop),
        )
        if status == 0 and prop.value:
            try:
                if actual_format.value == 8 and nitems.value:
                    data = ctypes.string_at(prop.value, nitems.value)
            finally:
                x11.XFree(prop)

        kept = []
        for line in data.decode("utf-8", "replace").splitlines():
            key = line.split(":", 1)[0].strip() if ":" in line else ""
            if key not in XCURSOR_KEYS:
                kept.append(line)
        kept.append(f"Xcursor.theme: {theme}")
        if size:
            kept.append(f"Xcursor.size: {size}")

        payload = ("\n".join(kept) + "\n").encode("utf-8")
        buffer = ctypes.create_string_buffer(payload)
        x11.XChangeProperty(
            display, root, manager, string, 8, 0, buffer, len(payload)
        )
        x11.XSync(display, 0)
    finally:
        x11.XCloseDisplay(display)


def main(argv: list[str]) -> int:
    if len(argv) < 2 or not argv[1].strip():
        print("usage: xcursor-resource.py <theme> [size]", file=sys.stderr)
        return 2
    theme = argv[1].strip()
    size: int | None = None
    if len(argv) > 2:
        try:
            parsed = int(argv[2].strip())
        except ValueError:
            parsed = 0
        if parsed > 0:
            size = parsed
    update_resource_manager(theme, size)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
