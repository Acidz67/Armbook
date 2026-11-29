#!/usr/bin/env bash
# Install the Qualcomm firmware the Asus Zenbook A14 needs on Fedora.
#
# The firmware is not redistributable, so this script never ships it.
# It extracts it locally from the Windows driver packages you download
# from Asus, then installs it under /lib/firmware/updates.
#
# Fixes: battery info, audio DSP, compute DSP, GPU zap shader (if missing)
#        and the Wi-Fi board file (UX3407QA, ath11k).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

usage() {
  cat <<EOF
Usage: sudo $0 [options]

  --from DIR         Folder with the Asus driver downloads (.zip/.exe/.cab).
                     Default: ~/Downloads/zenbook-a14-drivers
  --wifi-windows-fw  Also replace the Wi-Fi firmware (amss.bin, m3.bin,
                     regdb.bin) with the copies from the Asus package.
                     Only needed if Wi-Fi still fails after the board file.
  --no-initramfs     Don't rebuild the initramfs.
  --skip-deps        Don't install 7zip/cabextract with dnf.
  --no-download      Don't download the Asus package automatically.
  --bsp-url URL      Download the Asus package from this URL instead of
                     looking it up (use if the automatic lookup fails).
  --dry-run          Show what would be installed, change nothing.
  -h, --help         Show this help.

By default the "Qualcomm Board Support Package" is downloaded from Asus
automatically (about 370 MB, cached in $CACHE_DIR).
Manual download page: $ASUS_SUPPORT_URL (OS: Windows 11).
EOF
}

user_home() {
  if [[ -n "${SUDO_USER:-}" ]]; then getent passwd "$SUDO_USER" | cut -d: -f6; else echo "$HOME"; fi
}

FROM="$(user_home)/Downloads/zenbook-a14-drivers"
CACHE_DIR="/var/cache/zenbook-a14-fedora"
WIFI_WIN_FW=0 INITRAMFS=1 DEPS=1 DRY=0 DOWNLOAD=1 BSP_URL=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) FROM="${2:?--from needs a folder}"; shift 2 ;;
    --wifi-windows-fw) WIFI_WIN_FW=1; shift ;;
    --no-initramfs) INITRAMFS=0; shift ;;
    --skip-deps) DEPS=0; shift ;;
    --no-download) DOWNLOAD=0; shift ;;
    --bsp-url) BSP_URL="${2:?--bsp-url needs a URL}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown option: $1" ;;
  esac
done

[[ $DRY -eq 1 ]] || need_root "$@"

model="$(dt_model || true)"
info "Detected model: ${model:-unknown}"
is_zenbook_a14 || warn "This doesn't look like a Zenbook A14. Continuing, but check the results."

if [[ $DEPS -eq 1 && $DRY -eq 0 ]]; then
  if ! command -v 7z >/dev/null || ! command -v cabextract >/dev/null; then
    info "Installing extraction tools"
    dnf install -y 7zip cabextract || dnf install -y p7zip p7zip-plugins cabextract
  fi
fi
command -v 7z >/dev/null || die "7z not found. Install it with: sudo dnf install 7zip"

# Known SHA-256 sums of Asus "Qualcomm Board Support Package" releases.
declare -A KNOWN_SHA=(
  [1.315.8800.0]=a4da90754407bd0348c507fc97989459c20c90be39023ca11068072306ad722d
  [1.313.8100.0]=66bf7e069ba620ff527f7c744e31b86c51b18896ea6a3e8408bda7ee3742e233
)

download_bsp() {
  local model url sha="" ver="" line file
  model="$(dt_model | grep -oE 'UX3407[A-Z]+' || echo UX3407QA)"
  if [[ -n $BSP_URL ]]; then
    url="$BSP_URL"
  else
    info "Looking up the latest Qualcomm Board Support Package for $model"
    line="$(python3 -I "$HERE/lib/asus_fetch.py" "$model")" || return 1
    IFS=$'\t' read -r url sha ver <<<"$line"
    info "Found version ${ver:-unknown}"
    [[ -z $sha && -n $ver ]] && sha="${KNOWN_SHA[${ver#V}]:-}"
  fi
  [[ $url == https://* ]] || { warn "not an https URL: $url"; return 1; }
  [[ $EUID -ne 0 ]] && CACHE_DIR="$HOME/.cache/zenbook-a14-fedora"
  mkdir -p "$CACHE_DIR"
  file="$CACHE_DIR/$(basename "${url%%\?*}")"
  if [[ -s $file ]]; then
    info "Using cached $(basename "$file")"
  else
    info "Downloading $(basename "$file") (about 370 MB)"
    curl -fL --retry 3 --progress-bar -o "$file.part" "$url" || { rm -f "$file.part"; return 1; }
    mv "$file.part" "$file"
  fi
  if [[ -n $sha ]]; then
    if [[ "$(sha256sum "$file" | cut -d' ' -f1)" != "${sha,,}" ]]; then
      rm -f "$file"; die "Checksum mismatch for the downloaded package. Deleted it; please run again."
    fi
    ok "checksum verified"
  else
    warn "no published checksum for this version; skipping verification"
  fi
  packages+=("$file")
}

shopt -s nullglob nocaseglob
packages=("$FROM"/*.zip "$FROM"/*.exe "$FROM"/*.cab "$FROM"/*.msi "$FROM"/*.7z)
shopt -u nocaseglob
if [[ ${#packages[@]} -eq 0 && ( $DOWNLOAD -eq 1 || -n $BSP_URL ) ]]; then
  download_bsp || warn "Automatic download failed."
fi
if [[ ${#packages[@]} -eq 0 ]]; then
  cat >&2 <<EOF

Couldn't get the Asus driver package automatically.

1. Open $ASUS_SUPPORT_URL
2. Choose OS "Windows 11" and download "Qualcomm Board Support Package"
   (it contains every driver needed).
3. Put it in $FROM (or pass --from FOLDER) and run this again.
   Or copy the download link and run: sudo $0 --bsp-url 'LINK'
EOF
  exit 2
fi

WORK="$(mktemp -d -t zenbook-fw.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

info "Extracting ${#packages[@]} package(s) into $WORK"
for p in "${packages[@]}"; do
  d="$WORK/$(basename "$p").d"
  mkdir -p "$d"
  7z x -y -bso0 -bsp0 -o"$d" "$p" >/dev/null 2>&1 || warn "could not unpack $(basename "$p")"
done
# Driver packages often nest archives (zip -> exe -> cab). Unpack a few levels.
for _ in 1 2 3; do
  mapfile -t nested < <(find "$WORK" -type f \( -iname '*.zip' -o -iname '*.cab' -o -iname '*.exe' -o -iname '*.msi' -o -iname '*.7z' \) ! -path '*.d/*.d/*.d/*.d/*')
  new=0
  for n in "${nested[@]}"; do
    [[ -e "$n.d" ]] && continue
    mkdir -p "$n.d"
    if 7z x -y -bso0 -bsp0 -o"$n.d" "$n" >/dev/null 2>&1; then new=1; else rmdir "$n.d" 2>/dev/null || true; touch "$n.d"; fi
  done
  [[ $new -eq 1 ]] || break
done

# Find one file by name (case-insensitive). Warns if copies differ.
find_one() {
  local name="$1" matches
  mapfile -t matches < <(find "$WORK" -type f -iname "$name" | sort)
  [[ ${#matches[@]} -gt 0 ]] || return 1
  if [[ ${#matches[@]} -gt 1 ]]; then
    local uniq
    uniq="$(sha256sum "${matches[@]}" | awk '{print $1}' | sort -u | wc -l)"
    [[ $uniq -gt 1 ]] && warn "$name: $uniq different versions found, using ${matches[0]#"$WORK"/}"
  fi
  printf '%s\n' "${matches[0]}"
}

installed=() missing=()

do_install() {
  local src="$1" rel="$2"
  if [[ $DRY -eq 1 ]]; then
    echo "  would install $rel  (from ${src#"$WORK"/})"
  else
    install_fw "$src" "$rel"
  fi
  installed+=("$rel")
}

info "Firmware requested by the device tree"
mapfile -t wanted < <(dt_firmware_names)
[[ ${#wanted[@]} -gt 0 ]] || warn "No firmware-name entries in $DT_ROOT. Is the right device tree loaded?"
for rel in "${wanted[@]}"; do
  if fw_present "$rel"; then
    printf '  %shave%s %s\n' "$C_DIM" "$C_RST" "$rel"
    continue
  fi
  if src="$(find_one "$(basename "$rel")")"; then
    do_install "$src" "$rel"
  else
    missing+=("$rel")
  fi
done

# Wi-Fi (UX3407QA uses ath11k / WCN6855 hw2.1). The stock board-2.bin has no
# entry for this laptop, so ath11k falls back to board.bin. Give it one.
if [[ -d /sys/module/ath11k_pci ]] || dt_model | grep -q UX3407QA; then
  info "Wi-Fi board file (ath11k WCN6855)"
  WIFI_DIR="ath11k/WCN6855/hw2.1"
  if bd="$(find_one 'bdwlan_wcn685x*UX3407Q*.elf')"; then
    do_install "$bd" "$WIFI_DIR/board.bin"
    if [[ $WIFI_WIN_FW -eq 1 ]]; then
      # All three must come from the same driver version, so it's all or nothing.
      bdir="$(dirname "$bd")"
      if [[ -f $bdir/wlanfw20.mbn && -f $bdir/m3.bin && -f $bdir/regdb.bin ]]; then
        do_install "$bdir/wlanfw20.mbn" "$WIFI_DIR/amss.bin"
        do_install "$bdir/m3.bin" "$WIFI_DIR/m3.bin"
        do_install "$bdir/regdb.bin" "$WIFI_DIR/regdb.bin"
      else
        warn "wlanfw20.mbn, m3.bin and regdb.bin not all found next to the board file; keeping Fedora's Wi-Fi firmware"
      fi
    fi
  else
    missing+=("$WIFI_DIR/board.bin (bdwlan_wcn685x_*_UX3407Q.elf from the Asus WLAN package)")
  fi
fi

if [[ $DRY -eq 1 ]]; then
  info "Dry run finished. Nothing was changed."
else
  command -v restorecon >/dev/null && restorecon -R "$FW_UPDATES" || true
  if [[ $INITRAMFS -eq 1 && ${#installed[@]} -gt 0 ]]; then
    # The DSPs can start before the root filesystem is mounted, so their
    # firmware has to be inside the initramfs too.
    info "Adding firmware to the initramfs"
    {
      echo "# Written by zenbook-a14-fedora. Remove with uninstall.sh."
      printf 'install_items+=" %s "\n' "$(grep "^$FW_UPDATES/" "$ZB_MANIFEST" | tr '\n' ' ')"
    } > /etc/dracut.conf.d/90-zenbook-a14.conf
    grep -qxF /etc/dracut.conf.d/90-zenbook-a14.conf "$ZB_MANIFEST" || echo /etc/dracut.conf.d/90-zenbook-a14.conf >> "$ZB_MANIFEST"
    dracut -f --regenerate-all
  fi
fi

echo
verb=installed; [[ $DRY -eq 1 ]] && verb="to install"
info "Summary: ${#installed[@]} file(s) $verb, ${#missing[@]} still missing"
for m in "${missing[@]}"; do warn "missing: $m"; done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "Download the matching Asus package (see docs/FIRMWARE.md) and run this again."
fi
[[ $DRY -eq 1 || ${#installed[@]} -eq 0 ]] || echo "Reboot, then run ./hwtest.sh to check everything."
