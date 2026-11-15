# Configurations

Personal machine configuration, kept in git so it can be reapplied on other machines.

## Contents

| Path | What |
| --- | --- |
| `ptyxis/` | Ptyxis terminal: Tokyo Night palette, font and profile settings |

## Ptyxis

Ptyxis is the default terminal from Ubuntu 26.04 onward, replacing gnome-terminal.
This is the official Tokyo Night palette (the one previously used as a custom
gnome-terminal profile), not the Gogh variant bundled with Ptyxis — the bundled
one collapses the bright colors onto the normal ones and uses a lighter
foreground.

Apply on a new machine:

```sh
./ptyxis/install.sh
```

It installs the palette and sets the font, `interface-style`, `bold-is-bright`
and `opacity`, resolving the profile UUID locally (it differs per machine).
Launch Ptyxis at least once first so a default profile exists.

### Palette format notes

Two non-obvious requirements, both of which cause a *silent* fallback to the
stock `Ubuntu` palette — the only clue is a warning in `journalctl --user`:

1. **A `[Light]` section is mandatory**, even for a dark-only theme. Without it
   Ptyxis logs `is missing Light section` and discards the file. Here `[Light]`
   duplicates `[Dark]`, so the theme stays correct regardless of
   `interface-style`; replace it with real light values to follow the system
   light/dark setting.
2. **Install atomically.** Ptyxis parses the file on every change event in the
   palettes directory, so an in-place `cat >` write is read mid-truncation and
   rejected as `is missing Palette section`. `install.sh` writes to a temp file
   and `mv`s it into place.

The palette is matched by **filename stem**, which must equal the setting value
in `dconf` (`Tokyo Night Custom`). The `Name=` key is kept identical to avoid
ambiguity.

### Not covered by the palette format

- **Selection highlight** (`#7AA2F7` in the old gnome-terminal profile) has no
  equivalent key. Ptyxis palettes accept only `Background`, `Foreground`,
  `Cursor`, `Color0`–`Color15`, plus titlebar/accent keys (`Primary`,
  `TitlebarBackground`, `TitlebarForeground`, `UseSystemAccent`). Selection
  follows the GTK accent color.

### Verifying

Run in a Ptyxis tab (needs a real tty — not through a tool-run shell):

```sh
printf '\033]4;2;?\033\\'   # query color 2; expect rgb:9e9e/cece/6a6a
```

### Font

The TTFs are **not** vendored here -- the three Caskaydia families total 85MB of
binaries, awkward to carry in a config repo. `install.sh` downloads them from a
pinned nerd-fonts release instead:

- Version, archive name and SHA-256 live in `settings.env`.
- The checksum is **verified before install**; a mismatch aborts without
  touching `~/.local/share/fonts`.
- Only `CaskaydiaMonoNerdFont-*.ttf` is extracted (12 files, 29MB). The archive
  also contains the Nerd Font Mono and Propo variants, which nothing here uses.
- An existing install is detected via fontconfig and skipped; `--force-font`
  re-downloads anyway, `--skip-font` applies only palette and settings.

To bump the font version, change `NERD_FONTS_VERSION` and take the new checksum
from that release's `SHA-256.txt`.

Needs `curl`, `unzip`, `sha256sum`, `fc-cache` and `dconf`; the script checks
for each and names the one that is missing.
