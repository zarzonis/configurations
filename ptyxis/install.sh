#!/usr/bin/env bash
# Install the Ptyxis palette and font, and add a default profile that uses them.
#
# Usage: ./ptyxis/install.sh [--force-font] [--skip-font]
#   --force-font  re-download and reinstall the font even if already present
#   --skip-font   only apply palette and settings
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=settings.env
source "$HERE/settings.env"

FORCE_FONT=0
SKIP_FONT=0
for arg in "$@"; do
  case "$arg" in
    --force-font) FORCE_FONT=1 ;;
    --skip-font)  SKIP_FONT=1 ;;
    -h|--help)    sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

need() { command -v "$1" >/dev/null || { echo "required command not found: $1" >&2; exit 1; }; }

# Is FONT_FAMILY known to fontconfig? Deliberately avoids `... | grep -q`:
# grep -q exits on first match, SIGPIPEs the producer, and `set -o pipefail`
# then reports the whole pipeline as failed.
font_installed() {
  local fams
  fams="$(fc-list : family 2>/dev/null | tr ',' '\n' | sed 's/^ *//; s/ *$//')"
  [[ $'\n'"$fams"$'\n' == *$'\n'"$FONT_FAMILY"$'\n'* ]]
}

WORK_DIR=""
# A RETURN trap does not run when a function calls `exit`, which leaked the
# ~54MB download dir on the checksum-failure path. EXIT covers both.
cleanup() {
  if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then rm -rf "$WORK_DIR"; fi
  return 0
}
trap cleanup EXIT

DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
FONT_DIR="$DATA_DIR/fonts"

install_font() {
  need curl; need unzip; need sha256sum; need fc-cache

  if [[ $FORCE_FONT -eq 0 ]] && font_installed; then
    echo "font already installed: $FONT_FAMILY (--force-font to reinstall)"
    return 0
  fi

  local url="https://github.com/ryanoasis/nerd-fonts/releases/download/$NERD_FONTS_VERSION/$FONT_ARCHIVE"
  WORK_DIR="$(mktemp -d)"   # removed by the EXIT trap, success or failure

  echo "downloading $FONT_ARCHIVE ($NERD_FONTS_VERSION)..."
  curl -fL --progress-bar "$url" -o "$WORK_DIR/$FONT_ARCHIVE"

  echo "verifying checksum..."
  if ! printf '%s  %s\n' "$FONT_ARCHIVE_SHA256" "$WORK_DIR/$FONT_ARCHIVE" | sha256sum -c --quiet - >/dev/null 2>&1; then
    echo "CHECKSUM MISMATCH -- refusing to install. Expected:" >&2
    echo "  $FONT_ARCHIVE_SHA256" >&2
    echo "  got $(sha256sum "$WORK_DIR/$FONT_ARCHIVE" | cut -d' ' -f1)" >&2
    echo "If the upstream release was re-cut, update FONT_ARCHIVE_SHA256 in settings.env." >&2
    exit 1
  fi

  mkdir -p "$FONT_DIR"
  # -j flattens, -o overwrites; only our family, not the Mono/Propo variants.
  unzip -joq "$WORK_DIR/$FONT_ARCHIVE" "$FONT_FILE_GLOB" -d "$FONT_DIR"
  local n
  n="$(find "$FONT_DIR" -maxdepth 1 -name "$FONT_FILE_GLOB" | wc -l)"
  [[ "$n" -gt 0 ]] || { echo "no font files extracted -- is FONT_FILE_GLOB correct?" >&2; exit 1; }
  echo "installed $n font files -> $FONT_DIR"

  fc-cache -f "$FONT_DIR" >/dev/null
  font_installed \
    || echo "warning: fontconfig still does not report '$FONT_FAMILY'" >&2
}

install_palette() {
  local dest="$DATA_DIR/org.gnome.Ptyxis/palettes"
  local src="$HERE/palettes/$PALETTE_NAME.palette"
  [[ -f "$src" ]] || { echo "missing palette: $src" >&2; exit 1; }
  mkdir -p "$dest"

  # Install atomically. Ptyxis watches this directory and parses on every change
  # event; a non-atomic write (e.g. `cat >`) is read mid-truncation and rejected
  # with `is missing Palette section`, after which the profile silently falls
  # back to the stock Ubuntu palette.
  local tmp
  tmp="$(mktemp "$dest/.install.XXXXXX")"
  cp "$src" "$tmp"
  chmod 644 "$tmp"
  mv -f "$tmp" "$dest/$PALETTE_NAME.palette"
  echo "installed palette -> $dest/$PALETTE_NAME.palette"
}

PTYXIS=/org/gnome/Ptyxis

new_uuid() { tr -d '-' < /proc/sys/kernel/random/uuid; }

# Profile UUIDs known to Ptyxis, one per line.
profile_uuids() { dconf read "$PTYXIS/profile-uuids" | { grep -o "'[^']*'" || true; } | tr -d "'"; }

add_profile() {  # uuid label
  local list
  list="$( { profile_uuids; echo "$1"; } | sed "s/.*/'&'/" | paste -sd, -)"
  dconf write "$PTYXIS/Profiles/$1/label" "'$2'"
  dconf write "$PTYXIS/profile-uuids" "[$list]"
}

# Font and light/dark style exist only app-wide, so they affect every profile.
# Write them only when they are not already in effect.
apply_app_settings() {
  local font style
  if [[ "$(gsettings get org.gnome.Ptyxis use-system-font)" == true ]]; then
    font="$(gsettings get org.gnome.desktop.interface monospace-font-name)"
  else
    font="$(gsettings get org.gnome.Ptyxis font-name)"
  fi
  if [[ "$font" != "'$FONT_NAME'" ]]; then
    dconf write "$PTYXIS/font-name" "'$FONT_NAME'"
    dconf write "$PTYXIS/use-system-font" false
    echo "set font for all profiles: $FONT_NAME (was $font)"
  fi
  style="$(gsettings get org.gnome.Ptyxis interface-style)"
  if [[ "$style" != "'$INTERFACE_STYLE'" ]]; then
    dconf write "$PTYXIS/interface-style" "'$INTERFACE_STYLE'"
    echo "set style for all profiles: $INTERFACE_STYLE (was $style)"
  fi
}

# Put the settings in a profile of our own and make it the default. Existing
# profiles are never modified. Re-running reuses the profile with our label.
apply_profile() {
  local uuid="" u pr

  # Ptyxis creates its stock profile only when the list is empty. If it has
  # never run, add one so there is still an untouched profile to go back to.
  if [[ -z "$(profile_uuids)" ]]; then
    add_profile "$(new_uuid)" "Default"
    echo "created stock profile 'Default'"
  fi

  for u in $(profile_uuids); do
    if [[ "$(dconf read "$PTYXIS/Profiles/$u/label")" == "'$PROFILE_NAME'" ]]; then
      uuid="$u"
      break
    fi
  done
  if [[ -z "$uuid" ]]; then
    uuid="$(new_uuid)"
    add_profile "$uuid" "$PROFILE_NAME"
    echo "created profile '$PROFILE_NAME'"
  fi

  pr="$PTYXIS/Profiles/$uuid/"
  dconf write "${pr}palette" "'$PALETTE_NAME'"
  dconf write "${pr}bold-is-bright" "$BOLD_IS_BRIGHT"
  dconf write "${pr}opacity" "$OPACITY"
  dconf write "${pr}preserve-directory" "'$PRESERVE_DIRECTORY'"
  dconf write "$PTYXIS/default-profile-uuid" "'$uuid'"
  echo "default profile is now '$PROFILE_NAME' ($uuid)"
}

need dconf; need gsettings
[[ $SKIP_FONT -eq 1 ]] && echo "skipping font" || install_font
install_palette
apply_app_settings
apply_profile

echo
echo "Done. If an existing Ptyxis window still shows the old colors, quit Ptyxis"
echo "completely (it is single-instance) and reopen."
