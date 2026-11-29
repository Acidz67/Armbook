#!/usr/bin/env bash
# One-command setup for the Asus Zenbook A14 on Fedora.
#
#   curl -fsSL https://raw.githubusercontent.com/Acidz67/Armbook/main/setup.sh | bash
#
# or, from a clone:   ./setup.sh
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Acidz67/Armbook.git}"
DEST="${DEST:-$HOME/zenbook-a14-fedora}"

# When piped from curl there is no repo next to us: clone it and re-run.
if [[ ! -f "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/common.sh" ]]; then
  command -v git >/dev/null || sudo dnf install -y git
  if [[ -d $DEST/.git ]]; then git -C "$DEST" pull -q; else git clone -q "$REPO_URL" "$DEST"; fi
  exec bash "$DEST/setup.sh" "$@"
fi

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

[[ -r /etc/fedora-release ]] || die "This is for Fedora."
[[ "$(uname -m)" == aarch64 ]] || die "This is for the Snapdragon (aarch64) Zenbook A14."
info "Model: $(dt_model || echo unknown)"
is_zenbook_a14 || warn "This doesn't look like a Zenbook A14."

info "Updating audio, camera and test packages"
sudo dnf install -y linux-firmware alsa-ucm-conf alsa-utils pipewire-utils \
  libcamera-tools pipewire-plugin-libcamera mesa-demos iw || \
  warn "Some packages failed to install; continuing."

info "Installing firmware"
rc=0
sudo "$HERE/install-firmware.sh" "$@" || rc=$?
if [[ $rc -eq 2 ]]; then
  echo
  echo "Download the Asus driver packages, then run ./setup.sh again."
  exit 2
fi
[[ $rc -eq 0 ]] || die "Firmware install failed (exit $rc)."

echo
ok "Setup finished. Reboot now, then run:  sudo $HERE/hwtest.sh"
