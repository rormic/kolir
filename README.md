<div align="center">

# kolir

**A Material 3 desktop for Arch Linux.**
Hyprland configured in Lua, a hand-built Quickshell shell, and a palette that follows your wallpaper.

<img src="assets/preview.webp" alt="kolir desktop: bar, screen frame and launcher" width="100%">

</div>

kolir is a complete Wayland session, not just a set of dotfiles: the bar, launcher, notifications, settings, sheets, file picker and capture tools are one Quickshell codebase with a single visual language. Matugen turns the current wallpaper into a neutral Material 3 palette and repaints Hyprland, Foot, GTK, the shell, Obsidian and Anki with it.

Install from the AUR (`kolir-git`) or from a checkout; both run `kolir setup` once to create the per-user glue, and the CLI never installs packages or writes outside your home directory.

## What's inside

- **Bar** — a 30 px full-screen surface that also hosts the settings popout, so every panel shares one opaque, frame-fused surface.
- **Launcher** — scored app search, math, clipboard history, `.` quick notes to Obsidian, and layout-independent typing (`вуфвдщсл` finds *Deadlock* on a Ukrainian layout).
- **Sheets** — notifications, sound with an app mixer, night light, battery, calendar, tray menu and power, each revealed as an M3 container transform.
- **Calendar** — local events plus an optional Google account (read + add, OAuth handled by a bundled helper).
- **Wallpaper** — images with awww, video with mpvpaper, one grid picker, Random, and timed rotation that can match the light/dark theme.
- **Appearance** — ten Matugen schemes, contrast, Auto by sunrise/sunset, cursor pairing and a live palette crossfade.
- **Capture** — `SUPER+X` freezes the screen and lets you drag a region with a pixel loupe; `SUPER+SHIFT+V` opens the capture history; recordings and screenshots land in one grid.
- **File picker** — the same grid doubles as the `xdg-desktop-portal` FileChooser, so GTK, Qt and Firefox use it everywhere.
- **Devices** — NetworkManager VPN plus Tailscale, Bluetooth with exact headset battery, hybrid brightness, battery charge bloom, keep-awake.
- **Frame** — a decorative screen frame in `ring` or `corners`, with Hyprland's outer gaps kept in sync.

<div align="center">
<img src="assets/preview-appearance.webp" alt="Appearance page: scheme swatches, contrast, theme mode, screen frame and wallpaper rotation" width="100%">
<sub>Appearance — scheme swatches, contrast, Auto light/dark, screen frame and wallpaper rotation.</sub>
</div>

## Install

```sh
# AUR package (pulls the desktop stack as dependencies)
yay -S kolir-git        # or any other AUR helper
kolir setup --dry-run   # show every change first
kolir setup             # symlinks, stubs, portal glue, user units
kolir doctor            # required tools, links, generated files

# or from a checkout
git clone https://github.com/ZaViBiS/kolir.git
cd kolir
./bin/kolir setup --dry-run
./bin/kolir setup
./bin/kolir doctor
```

Both modes write the same per-user glue. The package installs `/usr/bin/kolir` and a read-only configuration tree under `/usr/share/kolir`; a checkout runs the CLI from `tools/kolir.py` through `./bin/kolir`. Settings are not tied to either one, so a checkout can be replaced by the package (and back) without losing `~/.config`.

Then log in to Hyprland (or `hyprctl reload` in a running session) and start the shell with `kolir reload` (`./bin/kolir reload` from a checkout). Pick a wallpaper with `SUPER+CTRL+T` so Matugen has something to sample.

`setup` always asks before changing anything, backs up every file it replaces to `<path>.bak.YYYYmmdd-HHMMSS`, and is safe to re-run — a configured machine reports "no changes".

## Commands

```sh
kolir setup [options]              # create or refresh the per-user glue
kolir doctor                       # check commands, links, generated files, Hyprland
kolir reload [--colors]            # reload Hyprland and restart Quickshell
kolir shell                        # run qs -p <root>/config/quickshell
kolir ipc <target> <method> [...]  # talk to the running shell
kolir wallpaper status|set|random|backend
kolir version
kolir uninstall-user [--dry-run]   # remove only glue that points into <root>
```

<details>
<summary><b>Setup options</b></summary>

| Option | Effect |
| --- | --- |
| `--dry-run` | Print every change without writing anything |
| `--force` | Recreate managed symlinks/files even when they look correct |
| `--yes` | Skip the confirmation and the interactive Obsidian question |
| `--zsh` | Link `~/.zshrc` and the `dice` Oh My Zsh theme (off by default) |
| `--anki` | Link the kolir skin add-on into Anki's `addons21` folder (off by default) |
| `--obsidian PATH` | Enable Obsidian theming for a vault or an explicit `.css` file |
| `--obsidian-output FILE` | Enable Obsidian theming writing to `FILE` |
| `--no-obsidian` | Leave Obsidian theming untouched |
| `--auto-reload` | Install and enable the `kolir-reload` systemd user units |
| `--no-systemd` | Write the units but skip `systemctl` actions |
| `--optional` | Install the missing optional packages without asking |
| `--no-optional` | Do not offer to install the optional packages |

It creates the Hyprland, Matugen, MPV and Foot glue, `~/Pictures/wallpaper`, the user-level XDG Desktop Portal FileChooser backend, and enables `hypridle.service` and `hyprsunset.service`. `~/.config/hypr/user.lua`, `matugen/config.toml`, real template directories, `gtk.css`, generated colors and `~/.zshrc` are never overwritten.

</details>

<details>
<summary><b>Requirements</b></summary>

- Arch Linux with a Wayland session (Hyprland), Python 3.11+ and `zsh`. The AUR package pulls the required tools as dependencies; the list below matters for a checkout or a manual setup.
- Desktop stack: Hyprland, Quickshell, Matugen, awww, Foot, Hyprlock, Hypridle, Hyprsunset, brightnessctl, ddcutil, wl-clipboard, grim, slurp, libnotify, and `wf-recorder` or `wl-screenrec`.
- Optional: `ffmpeg`, `mpvpaper` (AUR, video wallpapers), `cliphist`, `libcanberra`/`pw-play`/`paplay`, NetworkManager, BlueZ, `upower`, `python-dbus` + `python-gobject`, `hyprpicker`, `zenity`, `nautilus`, `playerctl`, the `mocu-xcursor` theme, KDE Connect.
- Fonts and icons: `ttf-google-sans` (AUR), `ttf-material-symbols-variable`, `ttf-googlesanscode-nerd` or `ttf-google-sans-code-nf` (AUR), `papirus-icon-theme`. Google Sans Flex has no package; install it by hand or pick another family in Settings → Fonts.

`kolir doctor` reports missing required tools as errors and optional ones as warnings. `setup` offers to install the optional packages (`--optional` does it unattended); required packages are never installed for you.

</details>

<details>
<summary><b>Obsidian and Anki</b></summary>

Obsidian has no default vault and is opt-in:

```sh
kolir setup --obsidian ~/Documents/MyVault
```

This appends a `[templates.obsidian]` block that writes `<vault>/.obsidian/snippets/matugen.css`. Enable it once in **Settings → Appearance → CSS snippets**; `kolir doctor` warns while the snippet is missing or disabled.

`kolir setup --anki` links a skin add-on into Anki's user add-on folder. It only reads the shell state (`colors.json`, `current_theme`, the chosen fonts) and repaints the deck list, reviewer, menus, dialogs and browser within a couple of seconds of a change. Card CSS is left alone, so downloaded decks keep their own look.

</details>

<details>
<summary><b>Update and uninstall</b></summary>

```sh
# AUR package
pacman -Syu
kolir reload

# checkout
cd /path/to/kolir
git pull
kolir reload
```

Re-run `kolir setup` only after a root move or to pick up new per-user glue. With `setup --auto-reload`, a user path unit watches `.version` (and the current git ref in a checkout) and reloads for you.

```sh
kolir uninstall-user --dry-run
kolir uninstall-user
```

Only symlinks, loaders and units that still point into the current root are removed. `user.lua`, the Matugen config and templates, generated colors, GTK stubs, `~/.zshrc` and `.bak.*` backups stay. Removing the package (`pacman -R kolir-git`) never touches that glue; run `kolir uninstall-user` before or after it.

</details>

## Documentation

- [AGENTS.md](AGENTS.md) — the full architecture, data flow, conventions and verification guide.
- [THIRD-PARTY.md](THIRD-PARTY.md) — every program and snippet kolir builds on, with its license.

## Credits and license

The shell, the scripts and the configuration were written for kolir; other Wayland and Quickshell setups were studied as architectural references. The desktop itself is a set of separate programs with their own licenses and maintainers — they are not bundled here.

kolir is Copyright (C) 2025–2026 rormic and is licensed under the **GNU General Public License, version 3 only** (`GPL-3.0-only`). See [LICENSE](LICENSE) for the full text.

`zshrc` is derived from the Oh My Zsh template (MIT), `config/hypr/hyprland.lua` from the Hyprland example config (BSD-3-Clause), and `config/matugen/templates/obsidian.css` is a verbatim copy of the Matugen themes template (MIT). Their notices are reproduced in [THIRD-PARTY.md](THIRD-PARTY.md).
