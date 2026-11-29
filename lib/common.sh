# shellcheck shell=bash
# shellcheck disable=SC2034
# Shared helpers for the Zenbook A14 Fedora scripts.

ZB_STATE_DIR="${ZB_STATE_DIR:-/var/lib/zenbook-a14-fedora}"
ZB_MANIFEST="$ZB_STATE_DIR/manifest"
FW_ROOT="${FW_ROOT:-/lib/firmware}"
FW_UPDATES="${FW_UPDATES:-$FW_ROOT/updates}"
DT_ROOT="${DT_ROOT:-/proc/device-tree}"
ASUS_SUPPORT_URL="https://www.asus.com/supportonly/ux3407qa/helpdesk_download/"

if [[ -t 1 ]]; then
  C_RED=$'\e[31m'; C_GRN=$'\e[32m'; C_YLW=$'\e[33m'; C_BLU=$'\e[34m'; C_DIM=$'\e[2m'; C_RST=$'\e[0m'
else
  C_RED=""; C_GRN=""; C_YLW=""; C_BLU=""; C_DIM=""; C_RST=""
fi

info() { printf '%s==>%s %s\n' "$C_BLU" "$C_RST" "$*"; }
ok()   { printf '%s ok%s  %s\n' "$C_GRN" "$C_RST" "$*"; }
warn() { printf '%swarn%s %s\n' "$C_YLW" "$C_RST" "$*" >&2; }
die()  { printf '%serror%s %s\n' "$C_RED" "$C_RST" "$*" >&2; exit 1; }

need_root() {
  [[ $EUID -eq 0 ]] || die "Run this with sudo: sudo $0 $*"
}

# Model string from the device tree, without the trailing NUL.
dt_model() {
  [[ -r "$DT_ROOT/model" ]] && tr -d '\0' < "$DT_ROOT/model"
}

is_zenbook_a14() {
  dt_model | grep -q "Zenbook A14"
}

# Print every firmware path the running device tree asks for, one per line.
# firmware-name properties hold one or more NUL-separated strings.
dt_firmware_names() {
  [[ -d "$DT_ROOT" ]] || return 0
  find "$DT_ROOT/" -name firmware-name -type f 2>/dev/null | while read -r f; do
    tr '\0' '\n' < "$f"
  done | sed '/^$/d' | sort -u
}

# True if the kernel can already find this firmware (plain or compressed).
fw_present() {
  local p="$1" base
  for base in "$FW_UPDATES" "$FW_ROOT"; do
    for ext in "" .xz .zst; do
      [[ -e "$base/$p$ext" ]] && return 0
    done
  done
  return 1
}

# Copy a file into the firmware tree and record it for uninstall.
install_fw() {
  local src="$1" rel="$2" dst
  dst="$FW_UPDATES/$rel"
  install -D -m 0644 "$src" "$dst"
  mkdir -p "$ZB_STATE_DIR"
  grep -qxF "$dst" "$ZB_MANIFEST" 2>/dev/null || echo "$dst" >> "$ZB_MANIFEST"
  ok "installed $rel"
}
