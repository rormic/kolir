"""Map the shell's Matugen palette onto Anki's design tokens.

Pure module: it imports nothing from Anki, so it can be exercised with plain
``python3`` (``python3 palette.py`` prints the current mapping).

Two consumers share the same role table:

* :func:`anki_tokens` feeds the ``aqt.colors`` dicts, which Anki renders into
  both its own Qt stylesheet and the ``QPalette`` of native dialogs.
* :func:`css_vars` feeds the ``:root`` block injected into every webview, and
  :func:`qss_tokens` feeds ``assets/skin.qss``.

The shell only keeps the *active* palette (Matugen rewrites ``colors.json`` on
every theme change), so both light and dark Anki keys receive the same values.
The add-on pins Anki's theme to ``~/.cache/current_theme`` for the same reason.
"""

from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass
from pathlib import Path


def _path(name: str, default: Path) -> Path:
    """Resolve a shell state file, honouring the development override.

    ``KOLIR_ANKI_COLORS`` / ``KOLIR_ANKI_THEME`` / ``KOLIR_ANKI_FONTS`` exist so
    a palette can be tried, or the skin tested, without touching the live
    shell state. Normal use leaves them unset.
    """
    value = os.environ.get(name, "").strip()
    return Path(value).expanduser() if value else default


COLORS_JSON = _path(
    "KOLIR_ANKI_COLORS", Path.home() / ".config" / "quickshell" / "colors.json"
)
THEME_STATE = _path("KOLIR_ANKI_THEME", Path.home() / ".cache" / "current_theme")
FONT_STATE = _path(
    "KOLIR_ANKI_FONTS", Path.home() / ".cache" / "quickshell" / "fonts.json"
)

# Neutral Material 3 fallback, matching the placeholder palette in
# config/quickshell/theme/Colors.qml so a machine without Matugen still gets a
# coherent (if static) look instead of Anki's blue.
FALLBACK_DARK = {
    "primary": "#86d6be",
    "on_primary": "#00382c",
    "primary_container": "#005141",
    "on_primary_container": "#a2f2d9",
    "secondary": "#a2cfc1",
    "on_secondary": "#0b3730",
    "secondary_container": "#274e46",
    "on_secondary_container": "#bdeade",
    "tertiary": "#a9cbe3",
    "on_tertiary": "#0f3446",
    "tertiary_container": "#2c4b5d",
    "on_tertiary_container": "#c5e7ff",
    "error": "#ffb4ab",
    "on_error": "#690005",
    "error_container": "#93000a",
    "on_error_container": "#ffdad6",
    "surface": "#101413",
    "on_surface": "#dee4e0",
    "surface_variant": "#3f4945",
    "on_surface_variant": "#bfc9c4",
    "outline": "#89938e",
    "outline_variant": "#3f4945",
    "surface_container_lowest": "#090f0d",
    "surface_container_low": "#171d1b",
    "surface_container": "#1b211f",
    "surface_container_high": "#252b29",
    "surface_container_highest": "#303634",
    "inverse_surface": "#dee4e0",
    "inverse_primary": "#2f6b59",
    "primary_fixed_dim": "#86d6be",
    "secondary_fixed_dim": "#a2cfc1",
    "tertiary_fixed_dim": "#a9cbe3",
}

FALLBACK_LIGHT = {
    "primary": "#2f6b59",
    "on_primary": "#ffffff",
    "primary_container": "#a2f2d9",
    "on_primary_container": "#00382c",
    "secondary": "#4a635c",
    "on_secondary": "#ffffff",
    "secondary_container": "#cde8df",
    "on_secondary_container": "#0b3730",
    "tertiary": "#43617a",
    "on_tertiary": "#ffffff",
    "tertiary_container": "#c5e7ff",
    "on_tertiary_container": "#0f3446",
    "error": "#ba1a1a",
    "on_error": "#ffffff",
    "error_container": "#ffdad6",
    "on_error_container": "#410002",
    "surface": "#f4fbf7",
    "on_surface": "#171d1b",
    "surface_variant": "#dbe5e0",
    "on_surface_variant": "#3f4945",
    "outline": "#6f7975",
    "outline_variant": "#bfc9c4",
    "surface_container_lowest": "#ffffff",
    "surface_container_low": "#eef5f1",
    "surface_container": "#e8efeb",
    "surface_container_high": "#e2e9e5",
    "surface_container_highest": "#dde4e0",
    "inverse_surface": "#2b3230",
    "inverse_primary": "#86d6be",
    "primary_fixed_dim": "#2f6b59",
    "secondary_fixed_dim": "#4a635c",
    "tertiary_fixed_dim": "#43617a",
}

_HEX_RE = re.compile(r"^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$")
_RGB_RE = re.compile(r"^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)")


@dataclass(frozen=True)
class Palette:
    """The active palette plus where it came from."""

    roles: dict[str, str]
    dark: bool
    source: str

    def role(self, name: str, fallback: str = "#000000") -> str:
        value = self.roles.get(name)
        return value if isinstance(value, str) else fallback


def _rgb(color: str) -> tuple[int, int, int]:
    """Parse ``#rgb``/``#rrggbb``/``rgb(...)`` into 0-255 components."""
    color = color.strip()
    match = _HEX_RE.match(color)
    if match:
        digits = match.group(1)
        if len(digits) == 3:
            digits = "".join(ch * 2 for ch in digits)
        return tuple(int(digits[i : i + 2], 16) for i in (0, 2, 4))  # type: ignore[return-value]
    match = _RGB_RE.match(color)
    if match:
        return tuple(min(255, int(match.group(i))) for i in (1, 2, 3))  # type: ignore[return-value]
    return (0, 0, 0)


def rgba(color: str, alpha: float) -> str:
    """Return ``color`` as an ``rgba()`` string with the given alpha."""
    red, green, blue = _rgb(color)
    return f"rgba({red}, {green}, {blue}, {alpha:g})"


def read_theme() -> str:
    """Return ``"light"`` or ``"dark"`` from the shell's resolved theme."""
    try:
        value = THEME_STATE.read_text(encoding="utf-8").strip().lower()
    except OSError:
        return "dark"
    return "light" if value == "light" else "dark"


def read_fonts() -> tuple[str, str]:
    """The families chosen in Settings → Fonts, as ``(interface, terminal)``.

    An empty family means the shell has not touched that slot, so the caller
    falls back to kolir's built-in faces. The file belongs to the shell
    (``FontService``); this module only reads it.
    """
    try:
        data = json.loads(FONT_STATE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return ("", "")
    if not isinstance(data, dict):
        return ("", "")
    ui = data.get("ui")
    terminal = data.get("terminal")
    return (
        ui if isinstance(ui, str) else "",
        terminal if isinstance(terminal, str) else "",
    )


def signature() -> tuple[float, float, float]:
    """Cheap change detector for the live-reload watcher."""
    def stamp(path: Path) -> float:
        try:
            return path.stat().st_mtime
        except OSError:
            return 0.0

    return (stamp(COLORS_JSON), stamp(THEME_STATE), stamp(FONT_STATE))


def load() -> Palette:
    """Read the palette, falling back to the neutral defaults."""
    dark = read_theme() == "dark"
    roles: dict[str, str] | None = None
    try:
        data = json.loads(COLORS_JSON.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        data = None
    if isinstance(data, dict) and isinstance(data.get("surface"), str):
        roles = {key: value for key, value in data.items() if isinstance(value, str)}

    if roles is None:
        return Palette(FALLBACK_DARK if dark else FALLBACK_LIGHT, dark, "fallback")
    return Palette(roles, dark, "matugen")


def anki_tokens(palette: Palette) -> dict[str, str]:
    """The ``aqt.colors`` table, keyed by Anki's own token names."""
    r = palette.role
    on_surface = r("on_surface", "#ffffff" if palette.dark else "#000000")
    outline_variant = r("outline_variant", "#444444")
    primary = r("primary")
    low = r("surface_container_low")
    high = r("surface_container_high")

    return {
        "FG": on_surface,
        "FG_SUBTLE": r("on_surface_variant", on_surface),
        "FG_DISABLED": rgba(on_surface, 0.38),
        "FG_FAINT": r("outline", outline_variant),
        "FG_LINK": primary,
        "CANVAS": low,
        "CANVAS_ELEVATED": high,
        "CANVAS_INSET": r("surface_container_lowest", low),
        "CANVAS_OVERLAY": high,
        "CANVAS_CODE": r("surface_container_lowest", low),
        "CANVAS_GLASS": rgba(r("surface_container", low), 0.8),
        "BORDER": outline_variant,
        "BORDER_SUBTLE": rgba(outline_variant, 0.6),
        "BORDER_STRONG": r("outline", outline_variant),
        "BORDER_FOCUS": primary,
        "BUTTON_BG": high,
        "BUTTON_GRADIENT_START": high,
        "BUTTON_GRADIENT_END": high,
        "BUTTON_HOVER_BORDER": outline_variant,
        "BUTTON_DISABLED": rgba(on_surface, 0.08),
        "BUTTON_PRIMARY_BG": primary,
        "BUTTON_PRIMARY_GRADIENT_START": primary,
        "BUTTON_PRIMARY_GRADIENT_END": primary,
        "BUTTON_PRIMARY_DISABLED": rgba(on_surface, 0.12),
        "SCROLLBAR_BG": r("surface_container_highest", high),
        "SCROLLBAR_BG_HOVER": outline_variant,
        "SCROLLBAR_BG_ACTIVE": r("outline", outline_variant),
        "SHADOW": "transparent",
        "SHADOW_INSET": rgba(outline_variant, 0.5),
        "SHADOW_SUBTLE": "transparent",
        "SHADOW_FOCUS": rgba(primary, 0.35),
        "ACCENT_CARD": r("secondary", primary),
        "ACCENT_NOTE": r("tertiary", primary),
        "ACCENT_DANGER": r("error", "#ff0000"),
        "FLAG_1": r("error", "#ff0000"),
        "FLAG_2": r("tertiary", primary),
        "FLAG_3": r("secondary", primary),
        "FLAG_4": primary,
        "FLAG_5": r("tertiary_fixed_dim", r("tertiary", primary)),
        "FLAG_6": r("secondary_fixed_dim", r("secondary", primary)),
        "FLAG_7": r("primary_fixed_dim", primary),
        "STATE_NEW": primary,
        "STATE_LEARN": r("tertiary", primary),
        "STATE_REVIEW": r("secondary", primary),
        "STATE_BURIED": r("outline", outline_variant),
        "STATE_SUSPENDED": outline_variant,
        "STATE_MARKED": r("tertiary", primary),
        "HIGHLIGHT_BG": rgba(primary, 0.22),
        "HIGHLIGHT_FG": on_surface,
        "SELECTED_BG": rgba(primary, 0.16),
        "SELECTED_FG": on_surface,
    }


def qss_tokens(
    palette: Palette, ui_font: str = "", mono_font: str = ""
) -> dict[str, str]:
    """Lower-case tokens substituted into ``assets/skin.qss``."""
    r = palette.role
    on_surface = r("on_surface", "#ffffff" if palette.dark else "#000000")
    high = r("surface_container_high")
    return {
        "canvas": r("surface_container_low"),
        "canvasElevated": high,
        "canvasInset": r("surface_container_lowest"),
        "canvasOverlay": high,
        "canvasCode": r("surface_container_lowest"),
        "fg": on_surface,
        "fgSubtle": r("on_surface_variant", on_surface),
        "fgDisabled": rgba(on_surface, 0.38),
        "fgLink": r("primary"),
        "border": r("outline_variant"),
        "borderSubtle": rgba(r("outline_variant"), 0.6),
        "borderStrong": r("outline", r("outline_variant")),
        "primary": r("primary"),
        "onPrimary": r("on_primary", "#ffffff"),
        "primaryContainer": r("primary_container", r("primary")),
        "onPrimaryContainer": r("on_primary_container", on_surface),
        "secondaryContainer": r("secondary_container", high),
        "tertiary": r("tertiary", r("primary")),
        "error": r("error", "#ff0000"),
        "buttonBg": high,
        "buttonHover": rgba(on_surface, 0.08),
        "buttonPressed": rgba(on_surface, 0.14),
        "buttonDisabled": rgba(on_surface, 0.06),
        "stateHover": rgba(on_surface, 0.08),
        "stateHoverSoft": rgba(on_surface, 0.05),
        "statePress": rgba(on_surface, 0.14),
        "selectedBg": rgba(r("primary"), 0.18),
        "scrollbar": rgba(r("outline", r("outline_variant")), 0.7),
        "scrollbarHover": r("outline", r("outline_variant")),
        "uiFont": ui_font or "Google Sans",
        "monoFont": mono_font or "Google Sans Code NF",
    }


def css_vars(
    palette: Palette, ui_font: str = "", mono_font: str = ""
) -> dict[str, str]:
    """``:root`` custom properties injected into every webview."""
    r = palette.role
    on_surface = r("on_surface", "#ffffff" if palette.dark else "#000000")
    tokens = {
        "--canvas": r("surface_container_low"),
        "--canvas-elevated": r("surface_container_high"),
        "--canvas-inset": r("surface_container_lowest"),
        "--canvas-overlay": r("surface_container_high"),
        "--canvas-code": r("surface_container_lowest"),
        "--canvas-glass": rgba(r("surface_container"), 0.8),
        "--fg": on_surface,
        "--fg-subtle": r("on_surface_variant", on_surface),
        "--fg-disabled": rgba(on_surface, 0.38),
        "--fg-faint": r("outline", r("outline_variant")),
        "--fg-link": r("primary"),
        "--border": r("outline_variant"),
        "--border-subtle": rgba(r("outline_variant"), 0.6),
        "--border-strong": r("outline", r("outline_variant")),
        "--border-focus": r("primary"),
        "--button-bg": r("surface_container_high"),
        "--button-gradient-start": r("surface_container_high"),
        "--button-gradient-end": r("surface_container_high"),
        "--button-hover-border": r("outline_variant"),
        "--button-disabled": rgba(on_surface, 0.08),
        "--button-primary-bg": r("primary"),
        "--button-primary-gradient-start": r("primary"),
        "--button-primary-gradient-end": r("primary"),
        "--button-primary-disabled": rgba(on_surface, 0.12),
        "--scrollbar-bg": r("surface_container_highest"),
        "--scrollbar-bg-hover": r("outline_variant"),
        "--scrollbar-bg-active": r("outline", r("outline_variant")),
        "--shadow": "transparent",
        "--shadow-inset": rgba(r("outline_variant"), 0.5),
        "--shadow-subtle": "transparent",
        "--shadow-focus": rgba(r("primary"), 0.35),
        "--accent-card": r("secondary", r("primary")),
        "--accent-note": r("tertiary", r("primary")),
        "--accent-danger": r("error", "#ff0000"),
        "--flag-1": r("error", "#ff0000"),
        "--flag-2": r("tertiary", r("primary")),
        "--flag-3": r("secondary", r("primary")),
        "--flag-4": r("primary"),
        "--flag-5": r("tertiary_fixed_dim", r("tertiary")),
        "--flag-6": r("secondary_fixed_dim", r("secondary")),
        "--flag-7": r("primary_fixed_dim", r("primary")),
        "--state-new": r("primary"),
        "--state-learn": r("tertiary", r("primary")),
        "--state-review": r("secondary", r("primary")),
        "--state-buried": r("outline", r("outline_variant")),
        "--state-suspended": r("outline_variant"),
        "--state-marked": r("tertiary", r("primary")),
        "--highlight-bg": rgba(r("primary"), 0.22),
        "--highlight-fg": on_surface,
        "--selected-bg": rgba(r("primary"), 0.16),
        "--selected-fg": on_surface,
        "--focus-color": r("primary"),
        # Extra kolir roles used by assets/skin.css.
        "--kolir-primary": r("primary"),
        "--kolir-on-primary": r("on_primary", "#ffffff"),
        "--kolir-primary-container": r("primary_container", r("primary")),
        "--kolir-on-primary-container": r("on_primary_container", on_surface),
        "--kolir-secondary": r("secondary", r("primary")),
        "--kolir-secondary-container": r("secondary_container", r("surface_container_high")),
        "--kolir-tertiary": r("tertiary", r("primary")),
        "--kolir-error": r("error", "#ff0000"),
        "--kolir-surface": r("surface"),
        "--kolir-surface-container": r("surface_container"),
        "--kolir-surface-container-low": r("surface_container_low"),
        "--kolir-surface-container-high": r("surface_container_high"),
        "--kolir-surface-container-highest": r("surface_container_highest"),
        "--kolir-surface-container-lowest": r("surface_container_lowest"),
        "--kolir-on-surface": on_surface,
        "--kolir-on-surface-variant": r("on_surface_variant", on_surface),
        "--kolir-outline": r("outline", r("outline_variant")),
        "--kolir-outline-variant": r("outline_variant"),
        "--kolir-hover": rgba(on_surface, 0.08),
        "--kolir-press": rgba(on_surface, 0.14),
        "--kolir-font": ui_font or "Google Sans",
        "--kolir-mono-font": mono_font or "Google Sans Code NF",
    }
    return tokens


def css_text(palette: Palette, ui_font: str = "", mono_font: str = "") -> str:
    """The ``:root`` block injected into the webviews.

    The selector is deliberately ``:root:root``: Anki's ``webview.css`` ships
    every token twice, as ``:root`` and as ``:root.night-mode``, and the night
    variant outranks a plain ``:root`` in the cascade regardless of order. The
    doubled pseudo-class matches the same element with the same specificity,
    so this block — appended after every bundled stylesheet — actually wins.
    """
    tokens = css_vars(palette, ui_font, mono_font)
    lines = [f"{name}: {value};" for name, value in tokens.items()]
    return ":root:root { " + " ".join(lines) + " }"


if __name__ == "__main__":
    current = load()
    print(f"source={current.source} theme={'dark' if current.dark else 'light'}")
    for name, value in anki_tokens(current).items():
        print(f"  {name:<28} {value}")
