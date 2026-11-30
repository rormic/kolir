#!/usr/bin/env python3
"""pointer-watch.py — stream the compositor's cursor position.

Prints one `x,y` line whenever the pointer moves, so the screenshot loupe can
follow it while slurp owns the pointer. Hyprland has no cursor event, and every
`hyprctl cursorpos` call is a new process (~6 ms), which is both too slow and
too expensive to run at pointer rate; this helper talks to the same command
socket directly and only prints on movement, so a still pointer costs nothing.

The process is meant to live as long as one screenshot overlay: it exits when
the shell that spawned it disappears, when Hyprland stops answering, or after a
hard runtime cap, so a killed shell cannot leave a sampler polling forever.

Usage: pointer-watch.py [samples-per-second]
"""

import os
import socket
import sys
import time

DEFAULT_RATE = 120
SOCKET_TIMEOUT = 0.2
# Backstop, seconds: an overlay lives for seconds, not minutes.
MAX_RUNTIME = 120.0
# Consecutive socket failures before giving up (compositor restart, no socket).
MAX_FAILURES = 40


def socket_path() -> str:
    signature = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    runtime = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
    return os.path.join(runtime, "hypr", signature, ".socket.sock")


def read_position(path: str) -> tuple[int, int]:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(SOCKET_TIMEOUT)
        sock.connect(path)
        sock.sendall(b"cursorpos")
        payload = sock.recv(64)
    text = payload.decode("utf-8", "replace").strip()
    left, right = text.split(",")
    return int(left), int(right)


def main(argv: list[str]) -> int:
    if not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return 0

    rate = DEFAULT_RATE
    if len(argv) > 1:
        try:
            rate = max(1, min(1000, int(argv[1])))
        except ValueError:
            rate = DEFAULT_RATE
    interval = 1.0 / rate

    path = socket_path()
    started = time.monotonic()
    parent = os.getppid()
    previous = None
    failures = 0

    while True:
        # Quickshell does not reap its children: a shell that died without
        # stopping us would otherwise leave this loop polling at full rate. A
        # reparent (init or a subreaper) shows up as a different parent pid.
        if os.getppid() != parent:
            return 0
        if time.monotonic() - started > MAX_RUNTIME:
            return 0

        try:
            position = read_position(path)
        except Exception:
            failures += 1
            if failures >= MAX_FAILURES:
                return 0
            time.sleep(0.05)
            continue

        failures = 0
        if position != previous:
            previous = position
            sys.stdout.write("%d,%d\n" % position)
            sys.stdout.flush()

        time.sleep(interval)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
