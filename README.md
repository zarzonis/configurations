# Configurations

Personal machine configuration, kept in git so it can be reapplied on other machines.

## Contents

| Path | What |
| --- | --- |
| `ptyxis/` | Ptyxis terminal: Tokyo Night palette, font and profile settings |
| `openrgb/` | OpenRGB: Day/Night lighting profiles, chosen by time at login |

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

It installs the palette and font, creates a separate **Tokyo Night** profile
(palette, `bold-is-bright`, `opacity`) and makes it the default. Existing
profiles are left as they are; if Ptyxis has never been launched, a stock
`Default` profile is created too. Re-running updates the same profile, found by
its label (`PROFILE_NAME` in `settings.env`).

To go back, pick another profile as the default in Ptyxis under
Preferences > Profiles.

Ptyxis has no per-profile font or `interface-style`, so those two are app-wide.
The script changes them only if the wanted values are not already in effect
(the font may already come from the system monospace font).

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

Needs `curl`, `unzip`, `sha256sum`, `fc-cache`, `dconf` and `gsettings`; the script checks
for each and names the one that is missing.

## OpenRGB

Starts OpenRGB in the tray at login and applies a profile to all devices:

| Login time | Profile | Colour |
| --- | --- | --- |
| 07:00-17:59 | `Day` | white `#FFFFFF` |
| 18:00-06:59 | `Night` | amber `#EC9822` |

The profile is picked once, at login; it does not switch while the PC stays on.

Quit OpenRGB if it is running, then apply:

```sh
./openrgb/install.sh
```

It downloads the OpenRGB AppImage pinned in `settings.env` (checksum verified)
and installs the profiles, an app menu launcher and the autostart entry. Files
it replaces are kept next to the original as `*.bak`. `--skip-app` leaves the
AppImage alone. Needs `curl` and `sha256sum`.

It also sets up access to the RAM (see [Device access](#device-access)), asking
for `sudo` only if something is missing. **Reboot if it tells you to**;
`--skip-system` skips this part.

| File | Installed to |
| --- | --- |
| AppImage (downloaded) | `~/AppImages/OpenRGB.AppImage` |
| `profiles/*.json` | `~/.config/OpenRGB/profiles/` |
| `openrgb-startup` | `~/.local/bin/` |
| `org.openrgb.OpenRGB.desktop.in` | `~/.local/share/applications/` |
| `openrgb-startup.desktop.in` | `~/.config/autostart/` |

### Changing things

- **Hours:** edit `DAY_START` / `DAY_END` in `openrgb/openrgb-startup`, then
  re-run `install.sh`.
- **Colours:** save over `Day` or `Night` in OpenRGB, then copy the result back:
  `cp ~/.config/OpenRGB/profiles/{Day,Night}.json openrgb/profiles/`
- **Version:** follow the comment in `settings.env`.

### Different hardware

The profiles only match the devices they were saved on: four ENE DRAM sticks and
a Gigabyte X570 AORUS PRO. On another machine, set the colours in OpenRGB and
save them as `Day` and `Night`; the script and launchers work unchanged. Include
every device when saving: one missing from a profile keeps its previous colours.

### Device access

RGB RAM is controlled over SMBus (I2C), which OpenRGB cannot reach by default.
`install.sh` sets up whatever is missing:

| What | Why |
| --- | --- |
| `i2c-tools` package | I2C utilities, recommended by OpenRGB |
| `i2c-dev` + `i2c-piix4` (AMD) or `i2c-i801` (Intel) modules | Expose the SMBus as `/dev/i2c-*`; usually built in or loaded automatically |
| OpenRGB udev rules | Access without root |
| `acpi_enforce_resources=lax` kernel option (Gigabyte boards only) | The firmware reserves the SMBus address range, so the kernel blocks the driver |

The kernel option goes in `/etc/default/grub.d/openrgb.cfg`. It relaxes a kernel
safety check, so it is only added on Gigabyte boards; to undo it, delete that
file, run `sudo update-grub` and reboot.

If the RAM is still missing from OpenRGB:

```sh
grep -o acpi_enforce_resources=lax /proc/cmdline   # is the option active?
sudo i2cdetect -l                                  # expect "SMBus PIIX4 adapter" on AMD
journalctl -b -k | grep -iE 'piix4|OpRegion'       # conflicts and driver messages
```

On a non-Gigabyte board whose log shows an `OpRegion` conflict, add the option
by hand. Details: OpenRGB's
[SMBus access guide](https://codeberg.org/OpenRGB/OpenRGB/src/branch/master/Documentation/SMBusAccess.md).

### Notes

- **Leave OpenRGB's own "Start at Login" off.** With the 1.0rc2 AppImage it
  wrote an autostart entry pointing at the temporary `/tmp/.mount_*` path, which
  is gone after a reboot, and recreated it on each launch.
- Profiles are in the 1.x JSON format, which 1.0rc2 cannot read. Newer versions
  convert old `.orp` profiles on first start and rename them to `.orp.bak`.
