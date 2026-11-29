"""kolir skin for Anki.

The shell (kolir) owns one Matugen palette; this add-on is a pure consumer of
it, exactly like ``config/quickshell/theme/Colors.qml``. It reads

* ``~/.config/quickshell/colors.json`` for the Material 3 roles,
* ``~/.cache/current_theme`` for the resolved light/dark mode,
* ``~/.cache/quickshell/fonts.json`` for the families chosen in
  Settings → Fonts,

and paints Anki with them: the Qt chrome through ``aqt.colors`` + an appended
stylesheet, and every webview through a ``:root`` override plus
``assets/skin.css``.

Nothing here writes to the shell. A wallpaper change, a theme flip or a new
interface font reaches Anki through the watcher below, without a restart.

The add-on is installed by ``kolir setup --anki`` as a symlink into
``~/.local/share/Anki2/addons21/kolir_skin``.
"""

from __future__ import annotations

import json
import re
import sys
import traceback
from pathlib import Path

from aqt import gui_hooks, mw
from aqt.qt import QAction, QTimer

from . import palette

ADDON_DIR = Path(__file__).resolve().parent
CONFIG_PATH = ADDON_DIR / "config.json"
ASSETS_DIR = ADDON_DIR / "assets"
STYLE_ID = "kolir-skin"

DEFAULT_FONT = "Google Sans"
DEFAULT_MONO_FONT = "Google Sans Code NF"

CONFIG_DEFAULTS = {
    "enabled": True,
    "forceTheme": True,
    "liveReload": True,
    "font": "",
    "monoFont": "",
}

# Built once at import and refreshed by _refresh(); the hooks read them.
_css_block = ""
_qss_block = ""
_unknown_tokens: set[str] = set()
_last_signature: tuple[float, ...] | None = None
_watcher: QTimer | None = None
_busy = False


# ── configuration ────────────────────────────────────────────────────────────


def load_config() -> dict:
    """Read the add-on config, falling back to the defaults on any problem.

    Anki merges ``config.json`` (the tracked defaults) with the user's own
    keys from ``meta.json``, so the Config button edits the user's copy and
    never the repository. The direct file read keeps the module usable outside
    Anki.
    """
    config = dict(CONFIG_DEFAULTS)
    data = None
    manager = getattr(mw, "addonManager", None)
    if manager is not None:
        try:
            data = manager.getConfig(__name__)
        except Exception:
            data = None
    if data is None:
        try:
            data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            data = None
    if isinstance(data, dict):
        for key, default in CONFIG_DEFAULTS.items():
            if key in data and isinstance(data[key], type(default)):
                config[key] = data[key]
    return config


def _read_asset(name: str) -> str:
    try:
        return (ASSETS_DIR / name).read_text(encoding="utf-8")
    except OSError:
        traceback.print_exc()
        return ""


def _substitute(template: str, tokens: dict[str, str]) -> str:
    """Replace every ``%token%`` with its value.

    Unknown names are reported once and blanked instead of raising, so a typo
    in the stylesheet cannot take Anki's UI down with it.
    """

    def replace(match: re.Match[str]) -> str:
        name = match.group(1)
        if name in tokens:
            return tokens[name]
        _unknown_tokens.add(name)
        return ""

    return re.sub(r"%([A-Za-z][A-Za-z0-9]*)%", replace, template)


# ── build ────────────────────────────────────────────────────────────────────


def _wrap_web_css(css: str) -> str:
    return f'<style id="{STYLE_ID}">{css}</style>'


def _refresh(config: dict) -> dict[str, str] | None:
    """Render both stylesheets and return Anki's colour tokens.

    Reading the palette and the assets needs nothing from Anki, so this runs
    at import time as well: the very first page Anki builds then already
    carries the skin instead of flashing the stock palette first. ``None``
    means the assets could not be read, and the caller leaves Anki alone.
    """
    global _css_block, _qss_block

    try:
        current = palette.load()
        shell_ui, shell_mono = palette.read_fonts()
        ui_font = config["font"] or shell_ui or DEFAULT_FONT
        mono_font = config["monoFont"] or shell_mono or DEFAULT_MONO_FONT
        web_css = palette.css_text(current, ui_font, mono_font) + _read_asset(
            "skin.css"
        )
        qss = _substitute(
            _read_asset("skin.qss"), palette.qss_tokens(current, ui_font, mono_font)
        )
        tokens = palette.anki_tokens(current)
    except Exception:
        traceback.print_exc()
        return None

    _css_block = web_css
    _qss_block = qss
    if _unknown_tokens:
        print(
            f"[{STYLE_ID}] unknown stylesheet tokens: {sorted(_unknown_tokens)}",
            file=sys.stderr,
        )
        _unknown_tokens.clear()
    return tokens


# ── Anki colour tables ───────────────────────────────────────────────────────


def _apply_colors(tokens: dict[str, str]) -> None:
    """Point Anki's own colour tables at the kolir palette.

    ``ThemeManager`` renders both its Qt stylesheet and the ``QPalette`` of
    native dialogs from these dicts, so patching them here is what makes
    Anki's own widgets and every webview's ``--canvas``/``--fg`` follow the
    shell. The shell keeps a single palette, so both keys get the same value
    and the pinned theme below decides which one is read.
    """
    from _aqt import colors as anki_colors

    for name, value in tokens.items():
        entry = getattr(anki_colors, name, None)
        if isinstance(entry, dict):
            entry["light"] = value
            entry["dark"] = value


def _apply_props() -> None:
    """Round Anki's own geometry tokens to match the shell's shapes."""
    from _aqt import props

    shapes = {
        "BORDER_RADIUS": "12px",
        "BORDER_RADIUS_MEDIUM": "16px",
        "BORDER_RADIUS_LARGE": "999px",
        "TRANSITION": "160",
        "TRANSITION_MEDIUM": "220",
        "TRANSITION_SLOW": "320",
        "BLUR": "0px",
    }
    for name, value in shapes.items():
        entry = getattr(props, name, None)
        if isinstance(entry, dict):
            entry["light"] = value
            entry["dark"] = value


def _sync_theme(dark: bool, force: bool) -> None:
    """Pin Anki's theme and widget style to the shell's resolved mode."""
    from aqt.theme import Theme, WidgetStyle

    try:
        desired = Theme.DARK if dark else Theme.LIGHT
        if force and mw.pm.theme() != desired:
            mw.pm.set_theme(desired)
        if mw.pm.get_widget_style() != WidgetStyle.ANKI:
            # This already calls apply_style(); the nudge below still runs.
            mw.pm.set_widget_style(WidgetStyle.ANKI)
    except Exception:
        # No profile loaded yet (first-run picker): the next reload catches up.
        traceback.print_exc()


def _force_apply_style() -> None:
    """Rebuild Anki's stylesheet, even when nothing appears to have changed.

    ``ThemeManager.apply_style()`` returns early unless the theme or the widget
    style moved, and at startup it already ran before this add-on was imported.
    Flipping the cached mode guarantees the full path (palette + stylesheet +
    the ``theme_did_change`` hook) runs; ``apply_style()`` then recomputes and
    stores the correct value again.
    """
    from aqt.theme import theme_manager

    try:
        desired = theme_manager._determine_night_mode()
        if theme_manager.night_mode == desired:
            theme_manager.night_mode = not desired
        theme_manager.apply_style()
    except Exception:
        traceback.print_exc()


# ── live webviews ────────────────────────────────────────────────────────────


def _push_web_css(css: str) -> None:
    """Replace the injected style element in every live webview.

    Updating the element instead of reloading the page keeps a review in
    progress untouched: no card is re-rendered, no timer restarts.
    """
    from aqt.webview import AnkiWebView

    payload = json.dumps(css)
    script = (
        "(() => {"
        f"let el = document.getElementById({json.dumps(STYLE_ID)});"
        "if (!el) {"
        "  el = document.createElement('style');"
        f"  el.id = {json.dumps(STYLE_ID)};"
        "  document.head.appendChild(el);"
        "}"
        f"el.textContent = {payload};"
        "})()"
    )
    for view in mw.findChildren(AnkiWebView):
        try:
            view.eval(script)
        except Exception:
            # A webview can be torn down between findChildren() and eval().
            continue


def _on_webview_will_set_content(web_content, _context) -> None:
    """Inject the palette and skin.css into every page Anki builds."""
    if not _css_block:
        return
    web_content.head += _wrap_web_css(_css_block)


# ── stylesheet hook ──────────────────────────────────────────────────────────


def _on_style_did_init(style: str) -> str:
    if not _qss_block:
        return style
    return f"{style}\n/* {STYLE_ID} */\n{_qss_block}\n"


# ── lifecycle ────────────────────────────────────────────────────────────────


def reload_skin() -> None:
    """Rebuild everything from disk and repaint Anki in place."""
    global _busy

    if _busy:
        return
    _busy = True
    try:
        config = load_config()
        if not config["enabled"]:
            return
        tokens = _refresh(config)
        if tokens is None:
            return

        _apply_colors(tokens)
        _apply_props()
        _sync_theme(palette.read_theme() == "dark", config["forceTheme"])
        _force_apply_style()
        _push_web_css(_css_block)
    finally:
        _busy = False


def _on_tick() -> None:
    global _last_signature

    if _busy:
        return
    config = load_config()
    if not config["enabled"] or not config["liveReload"]:
        return
    signature = palette.signature()
    if signature == _last_signature:
        return
    _last_signature = signature
    try:
        reload_skin()
    except Exception:
        traceback.print_exc()


def _start_watcher(config: dict) -> None:
    global _watcher, _last_signature

    if not config["liveReload"] or _watcher is not None:
        return
    _last_signature = palette.signature()
    _watcher = QTimer(mw)
    _watcher.setInterval(2000)
    _watcher.timeout.connect(_on_tick)
    _watcher.start()


def _on_main_window_did_init() -> None:
    config = load_config()
    if not config["enabled"]:
        return
    reload_skin()
    _start_watcher(config)

    manager = getattr(mw, "addonManager", None)
    if manager is not None:
        manager.setConfigUpdatedAction(__name__, lambda _conf: reload_skin())

    action = QAction("Reload kolir skin", mw)
    action.triggered.connect(lambda: reload_skin())
    mw.form.menuTools.addAction(action)


# ── entry point ──────────────────────────────────────────────────────────────

_config = load_config()

if _config["enabled"]:
    # Anki applied its own style before add-ons were imported, so the colour
    # tables are patched now and the full reapply waits for the main window
    # (which is also when a profile, and therefore a theme preference, exists).
    # The stylesheet strings themselves need nothing from Anki, so they are
    # built now and the first deck browser already carries the skin.
    tokens = _refresh(_config)
    if tokens is not None:
        _apply_colors(tokens)
        _apply_props()

    gui_hooks.style_did_init.append(_on_style_did_init)
    gui_hooks.webview_will_set_content.append(_on_webview_will_set_content)
    gui_hooks.main_window_did_init.append(_on_main_window_did_init)
