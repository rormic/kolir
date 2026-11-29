# Anki

`kolir_skin/` is an Anki add-on that paints Anki with the shell's own palette,
font and shapes. It is installed as a symlink, so editing the files here and
pressing `Tools → Reload kolir skin` (or restarting Anki) is the whole dev
loop.

```
config/anki/kolir_skin/
  manifest.json     # Anki add-on manifest (package, min_point_version)
  __init__.py       # hooks, theme pinning, live watcher, Tools menu
  config.json       # tracked defaults for the Config dialog
  config.md         # Config dialog help text
  palette.py        # colors.json + current_theme + fonts.json → Anki tokens
  assets/skin.css   # geometry and states for every webview
  assets/skin.qss   # Qt chrome: menus, dialogs, browser, editors
```

## How it works

The shell owns one palette: `generate-colors.sh` runs Matugen on the current
wallpaper and writes `~/.config/quickshell/colors.json`; the resolved
light/dark mode lives in `~/.cache/current_theme`; the interface and terminal
families live in `~/.cache/quickshell/fonts.json`. The add-on only reads
those three files, exactly like `config/quickshell/theme/Colors.qml` does, so
there is no second Matugen template and no extra state to keep in sync.

Three layers do the painting:

| Layer | Mechanism | Covers |
|---|---|---|
| Anki's own colour tables | `aqt.colors` / `aqt.props` dicts patched at import | Anki's built-in stylesheet and the `QPalette` of native dialogs, so unstyled widgets already match |
| Qt chrome | `gui_hooks.style_did_init` appends `assets/skin.qss` | menus, dialogs, buttons, inputs, trees, tabs, scrollbars, editor |
| Webviews | `gui_hooks.webview_will_set_content` appends a `:root` override + `assets/skin.css` to `web_content.head` | deck list, overview, top/bottom toolbars, reviewer, browser |

Anki applies its style once during `setupUI()`, before add-ons are imported,
so the add-on forces one full `ThemeManager.apply_style()` after the main
window exists. The theme itself is pinned with `mw.pm.set_theme()` — the shell
keeps a single palette, so Anki's mode has to follow it instead of drifting.

Live updates do not reload pages: the injected `<style id="kolir-skin">` is
rewritten in every open webview through `eval()`, so a wallpaper change during
a review only repaints.

## Deliberate limits

* **Note-type CSS wins.** `.card` backgrounds, fonts and colours belong to the
  deck author. The skin styles the chrome around the card.
* **No translucency.** Window blur is unreliable on Wayland with Qt WebEngine,
  and kolir's surfaces are opaque for the same reason.
* **No DOM changes.** Every selector targets Anki's semantic classes
  (`.deck`, `#qa`, `.hitem`, `button[data-ease]`), so an Anki update can make
  the skin plainer but never hide a control.

## Installing

```sh
kolir setup --anki          # symlink into ~/.local/share/Anki2/addons21/
kolir setup --anki --dry-run
```

`kolir uninstall-user` removes the symlink only while it still points into the
repository. Remove a leftover third-party skin (for example Onigiri) first:
two skins patching the same tables fight, and Anki keeps whichever add-on
loads last.

## Developing

Use a throwaway Anki base so experiments never touch the real collection:

```sh
ANKI_BASE=/tmp/opencode/anki-base anki
```

The add-on lives in `~/.local/share/Anki2/addons21/` of that base — symlink it
there as well:

```sh
ln -s "$PWD/config/anki/kolir_skin" \
      /tmp/opencode/anki-base/addons21/kolir_skin
```

`palette.py` imports nothing from Anki, so the mapping can be checked without
launching it:

```sh
python3 config/anki/kolir_skin/palette.py        # prints the token table
```

`sh tools/check.sh` compiles `palette.py` and `__init__.py` with the rest of
the repository.

After editing `assets/skin.css` or `assets/skin.qss`, `Tools → Reload kolir
skin` applies the change in place. Python edits need an Anki restart.

## Verifying

```sh
# the mapping itself
python3 config/anki/kolir_skin/palette.py | head -20

# Anki must be running, with the add-on loaded
qs ipc call appearance status          # the palette the shell generated
cat ~/.config/quickshell/colors.json   # primary/surface must appear in Anki

# the add-on must not write anything
ls -l ~/.config/quickshell/colors.json  # mtime unchanged by Anki
```

Check by eye, in both a light and a dark wallpaper:

1. The deck list rows are cards with rounded ends; the current deck carries a
   primary edge; the due counts are pills; hovering a row tints it.
2. The reviewer's answer bar has a primary `Show answer` pill, tonal ease
   buttons and flat `Edit`/`More` buttons.
3. Menus, the Browser table, the Add Card dialog and Preferences use the
   kolir surfaces and rounded controls; no Anki blue remains.
4. A note type with its own `.card` background still looks like its author
   intended.
5. Change the wallpaper in kolir: Anki repaints within ~2 s without a restart
   and without losing the current card.

If the skin does not appear at all, open `Tools → Add-ons`, select
**kolir skin** and check for a load error — the traceback is printed to
stdout, so start Anki from a terminal to see it.
