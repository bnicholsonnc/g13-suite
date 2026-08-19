#!/usr/bin/env bash
# Install g13-suite for the current user on Bazzite / Fedora Atomic.
#
#   dist/install.sh --user   copy binaries + unit + desktop + icon into ~/.local
#   dist/install.sh --udev   install udev rules (needs sudo)
#   dist/install.sh          both
#
# The daemon runs as a user systemd service; the only root access is the one-time
# udev rule install.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DEVBOX="${G13_DEVBOX:-g13-dev}"
BINDIR="$HOME/.local/bin"
UDIR="$HOME/.config/systemd/user"
APPDIR="$HOME/.local/share/applications"
ICONDIR="$HOME/.local/share/icons/hicolor/512x512/apps"
CFG="$HOME/.config/g13d/config.toml"

# Where the distrobox build put its artifacts (honours ~/.cargo/config.toml).
target_dir() {
    distrobox enter "$DEVBOX" -- bash -lc 'cargo metadata --no-deps --format-version 1 2>/dev/null' \
        | grep -oP '"target_directory":"\K[^"]*'
}

install_user() {
    local td
    td="$(target_dir)"
    install -Dm755 "$td/release/g13d"          "$BINDIR/g13d"
    install -Dm755 "$td/release/g13-config-ui" "$BINDIR/g13-config-ui"
    install -Dm755 "$td/release/g13-gui"       "$BINDIR/g13-gui"
    install -Dm755 "$HERE/g13-config"          "$BINDIR/g13-config"
    install -Dm644 "$HERE/g13d.service"        "$UDIR/g13d.service"
    install -Dm644 "$HERE/g13-gui.desktop"     "$APPDIR/g13-gui.desktop"
    install -Dm644 "$HERE/g13-icon.png"        "$ICONDIR/g13-icon.png"
    if [ ! -f "$CFG" ]; then
        install -Dm644 "$HERE/config.toml" "$CFG"
    fi
    systemctl --user daemon-reload
}

install_udev() {
    sudo install -Dm644 "$HERE/99-g13.rules"      /etc/udev/rules.d/99-g13.rules
    sudo install -Dm644 "$HERE/99-g13-leds.rules" /etc/udev/rules.d/99-g13-leds.rules
    sudo install -Dm644 "$HERE/99-g13-usb.rules"  /etc/udev/rules.d/99-g13-usb.rules
    sudo udevadm control --reload-rules
    sudo udevadm trigger
}

case "${1:-}" in
    --user) install_user ;;
    --udev) install_udev ;;
    *)      install_user; install_udev ;;
esac
echo "g13-suite installed."
