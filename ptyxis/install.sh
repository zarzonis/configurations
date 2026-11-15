#!/usr/bin/env bash
# Install the Ptyxis palette, font and matching settings on this machine.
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

apply_settings() {
  need dconf
  dconf write /org/gnome/Ptyxis/font-name "'$FONT_NAME'"
  dconf write /org/gnome/Ptyxis/use-system-font false
  dconf write /org/gnome/Ptyxis/interface-style "'$INTERFACE_STYLE'"

  # Per-profile settings: the UUID differs on every machine, so read it.
  local uuid pr
  uuid="$(dconf read /org/gnome/Ptyxis/default-profile-uuid | tr -d "'")"
  if [[ -z "$uuid" ]]; then
    echo "no default Ptyxis profile yet -- launch Ptyxis once, then re-run" >&2
    exit 1
  fi
  pr="/org/gnome/Ptyxis/Profiles/$uuid/"
  dconf write "${pr}palette" "'$PALETTE_NAME'"
  dconf write "${pr}bold-is-bright" "$BOLD_IS_BRIGHT"
  dconf write "${pr}opacity" "$OPACITY"
  echo "configured profile $uuid"
}

[[ $SKIP_FONT -eq 1 ]] && echo "skipping font" || install_font
install_palette
apply_settings

echo
echo "Done. If an existing Ptyxis window still shows the old colors, quit Ptyxis"
echo "completely (it is single-instance) and reopen."
