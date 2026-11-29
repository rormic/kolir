# kolir skin

Anki follows the kolir shell: the Material 3 palette Matugen extracted from
the current wallpaper, the interface font chosen in Settings → Fonts, the
shell's rounded shapes and its flat controls.

## Settings

**enabled** — turn the skin off without uninstalling it. Anki reloads on the
next start.

**forceTheme** — keep Anki's light/dark mode equal to the shell's resolved
theme (`~/.cache/current_theme`), so the single Matugen palette always
matches. Turn this off to pick Anki's theme yourself in Preferences; the
palette stays whatever the shell generated, so light Anki over a dark palette
is only sensible together with `enabled: false`.

**liveReload** — watch `colors.json`, `current_theme` and `fonts.json` and
repaint Anki about two seconds after the shell changes them (a new wallpaper,
a theme flip, a different interface font). No restart, and a review in
progress is not interrupted.

**font** / **monoFont** — override the families. Empty means "use what the
shell uses", falling back to `Google Sans` and `Google Sans Code NF`.

## Not configurable, on purpose

* Card content. The note type owns `.card`: its background, font and colours
  stay exactly as its author wrote them, so a shared deck looks the same here
  as anywhere else. The skin styles the chrome around the card — the deck
  list, the toolbars, the answer bar, the editors.
* Window translucency and blur. They are unreliable on Wayland with Qt
  WebEngine, and kolir's own surfaces are opaque for the same reason.
* Native file dialogs, which belong to the platform.

## Notes

The skin is a pure consumer of the shell's palette — it never writes to
`~/.config/quickshell` or `~/.cache`. Edit colours through
Settings → Appearance in kolir, not here.
