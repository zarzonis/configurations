#!/usr/bin/env bash
# Install OpenRGB, the Day/Night profiles, app launcher and login autostart.
#
# Usage: ./openrgb/install.sh [--skip-app] [--skip-system]
#   --skip-app     keep the installed AppImage
#   --skip-system  skip the RAM/device access setup (the only part using sudo)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=settings.env
source "$HERE/settings.env"

SKIP_APP=0
SKIP_SYSTEM=0
for arg in "$@"; do
  case "$arg" in
    --skip-app)    SKIP_APP=1 ;;
    --skip-system) SKIP_SYSTEM=1 ;;
    -h|--help)     sed -n '2,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

APP="$HOME/AppImages/OpenRGB.AppImage"
CONFIG_DIR="$HOME/.config/OpenRGB"
ICON="$HOME/.local/share/icons/hicolor/128x128/apps/org.openrgb.OpenRGB.png"

need() { command -v "$1" >/dev/null || { echo "required command not found: $1" >&2; exit 1; }; }
need sha256sum

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

checksum_ok() { printf '%s  %s\n' "$OPENRGB_SHA256" "$1" | sha256sum -c --quiet - >/dev/null 2>&1; }

# Copy $1 to $2 (mode $3), keeping a differing existing file as $2.bak.
install_file() {
  mkdir -p "$(dirname "$2")"
  if [[ -e "$2" ]] && ! cmp -s "$1" "$2"; then
    cp -p --backup=numbered "$2" "$2.bak"
    echo "kept previous version -> $2.bak"
  fi
  install -m "$3" "$1" "$2"
  echo "installed $2"
}

install_app() {
  if [[ -f "$APP" ]] && checksum_ok "$APP"; then
    echo "OpenRGB already at $OPENRGB_TAG"
    return 0
  fi
  need curl
  echo "downloading $OPENRGB_APPIMAGE..."
  curl -fL --progress-bar -o "$WORK_DIR/app" \
    "https://codeberg.org/OpenRGB/OpenRGB/releases/download/$OPENRGB_TAG/$OPENRGB_APPIMAGE"
  checksum_ok "$WORK_DIR/app" || {
    echo "CHECKSUM MISMATCH -- refusing to install, got:" >&2
    sha256sum "$WORK_DIR/app" >&2
    exit 1
  }
  mkdir -p "$(dirname "$APP")"
  if [[ -e "$APP" ]]; then
    mv --backup=numbered "$APP" "$APP.bak"
    echo "kept previous version -> $APP.bak"
  fi
  install -m 755 "$WORK_DIR/app" "$APP"
  echo "installed $APP"
}

install_launchers() {
  if [[ ! -f "$ICON" ]]; then
    (cd "$WORK_DIR" && "$APP" --appimage-extract 'usr/share/icons/*' >/dev/null)
    install_file "$WORK_DIR/squashfs-root/usr/share/icons/hicolor/128x128/apps/org.openrgb.OpenRGB.png" "$ICON" 644
  fi
  local f
  for f in org.openrgb.OpenRGB openrgb-startup; do
    sed "s|@HOME@|$HOME|g" "$HERE/$f.desktop.in" > "$WORK_DIR/$f.desktop"
  done
  install_file "$HERE/openrgb-startup" "$HOME/.local/bin/openrgb-startup" 755
  install_file "$WORK_DIR/org.openrgb.OpenRGB.desktop" "$HOME/.local/share/applications/org.openrgb.OpenRGB.desktop" 644
  install_file "$WORK_DIR/openrgb-startup.desktop" "$HOME/.config/autostart/openrgb-startup.desktop" 644
}

# RGB RAM is controlled over SMBus (I2C), which OpenRGB can only reach with the
# pieces below. Each step is skipped, without sudo, when already in place.
REBOOT=0
setup_system() {
  # 1. i2c-tools
  if ! command -v i2cdetect >/dev/null && [[ ! -x /usr/sbin/i2cdetect ]]; then
    if command -v apt-get >/dev/null; then
      echo "installing i2c-tools..."
      sudo apt-get install -y i2c-tools
    else
      echo "install the i2c-tools package with your package manager" >&2
    fi
  fi

  # 2. Kernel modules: /dev/i2c-* nodes plus the chipset's SMBus driver.
  # Ubuntu normally loads these by itself.
  local modules=(i2c-dev) m missing=()
  case "$(grep -m1 '^vendor_id' /proc/cpuinfo)" in
    *AuthenticAMD*) modules+=(i2c-piix4) ;;
    *GenuineIntel*) modules+=(i2c-i801) ;;
  esac
  for m in "${modules[@]}"; do
    # Built-in modules (i2c-dev on Ubuntu) do not show up in /sys/module.
    [[ -d "/sys/module/${m//-/_}" ]] ||
      grep -qs "/$m\.ko" "/lib/modules/$(uname -r)/modules.builtin" ||
      missing+=("$m")
  done
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "loading kernel modules: ${missing[*]}"
    printf '%s\n' "${modules[@]}" | sudo tee /etc/modules-load.d/openrgb-i2c.conf >/dev/null
    for m in "${missing[@]}"; do
      sudo modprobe "$m" || echo "warning: could not load $m" >&2
    done
  fi

  # 3. udev rules, so OpenRGB works without root.
  if ! compgen -G '/usr/lib/udev/rules.d/*openrgb*.rules' >/dev/null &&
     ! compgen -G '/etc/udev/rules.d/*openrgb*.rules' >/dev/null; then
    echo "installing udev rules..."
    "$APP" --print-udev-rules > "$WORK_DIR/60-openrgb.rules"
    grep -q 'KERNEL=="i2c-' "$WORK_DIR/60-openrgb.rules" \
      || { echo "OpenRGB did not produce usable udev rules" >&2; exit 1; }
    sudo install -m 644 "$WORK_DIR/60-openrgb.rules" /etc/udev/rules.d/60-openrgb.rules
    sudo udevadm control --reload
    sudo udevadm trigger
  fi

  # 4. Gigabyte firmware claims the SMBus I/O range over ACPI, so the kernel
  # refuses the SMBus driver unless told to be lax. Other boards rarely need it.
  local opt="acpi_enforce_resources=lax"
  if grep -qi gigabyte /sys/class/dmi/id/board_vendor 2>/dev/null &&
     ! grep -qw "$opt" /proc/cmdline; then
    if grep -rqsE "^[^#]*$opt" /etc/default/grub /etc/default/grub.d; then
      echo "$opt is configured but not active yet"
      REBOOT=1
    elif command -v update-grub >/dev/null; then
      echo "adding kernel option $opt..."
      sudo mkdir -p /etc/default/grub.d
      # shellcheck disable=SC2016  # expanded by grub-mkconfig, not here
      printf 'GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT %s"\n' "$opt" |
        sudo tee /etc/default/grub.d/openrgb.cfg >/dev/null
      sudo update-grub
      REBOOT=1
    else
      echo "add '$opt' to your kernel command line and reboot" >&2
    fi
  fi
  echo "device access checked"
}

if pgrep -x OpenRGB >/dev/null || pgrep -x AppRun.wrapped >/dev/null; then
  echo "OpenRGB is running -- quit it first (it can overwrite its settings on exit)" >&2
  exit 1
fi

if [[ $SKIP_APP -eq 0 ]]; then install_app; fi
[[ -x "$APP" ]] || { echo "missing $APP -- run without --skip-app" >&2; exit 1; }
for p in Day Night; do
  install_file "$HERE/profiles/$p.json" "$CONFIG_DIR/profiles/$p.json" 644
done
install_launchers

if [[ $SKIP_SYSTEM -eq 0 ]]; then setup_system; fi

echo
echo "Done. Apply now with ~/.local/bin/openrgb-startup, or log out and in."
if [[ $REBOOT -eq 1 ]]; then
  echo "REBOOT first: OpenRGB cannot see the RAM until the new kernel option is active."
fi
