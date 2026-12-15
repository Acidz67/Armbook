#!/usr/bin/env bash
# Turn on audio over HDMI and USB-C DisplayPort on the Zenbook A14.
#
# The kernel's device tree for this laptop leaves the DisplayPort audio links
# out of the sound card, so HDMI has picture but no sound. The audio topology
# and UCM profile already support it. This script makes a copy of your
# kernel's device tree with the three links added and puts it in a separate
# boot menu entry, "... (HDMI audio)". Your normal entries are left alone.
#
#   sudo ./hdmi-audio.sh                 add the HDMI audio boot entry
#   sudo ./hdmi-audio.sh --make-default  same, and boot it by default
#   ./hdmi-audio.sh --check              only show what's wrong, change nothing
#   sudo ./hdmi-audio.sh --undo          remove everything this script added
#
# New kernels get their own HDMI audio entry automatically (kernel-install hook).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

TAG="armbook-hdmi"
DTB_DIR="/boot/armbook-dtb"
LIBDIR="/usr/local/lib/armbook-hdmi-audio"
HOOK="/etc/kernel/install.d/95-armbook-hdmi-audio.install"
CONF_DIR="/etc/armbook"
DEFAULT_FLAG="$CONF_DIR/hdmi-audio-default"
ENTRIES="/boot/loader/entries"

py() { python3 -I "$HERE/lib/dt_dp_audio.py" "$@"; }
usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; }

MODE=install KVER="$(uname -r)" MAKE_DEFAULT=0 FROM_HOOK=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) MODE=check ;;
    --make-default) MAKE_DEFAULT=1 ;;
    --undo) MODE=undo ;;
    --kernel) KVER="$2"; FROM_HOOK=1; shift ;;
    --remove-kernel) MODE=remove; KVER="$2"; FROM_HOOK=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown option: $1" ;;
  esac
  shift
done

secure_boot_on() {
  command -v mokutil >/dev/null && mokutil --sb-state 2>/dev/null | grep -qi 'enabled'
}

# Which of the Zenbook A14 device trees this laptop uses (same mapping as build-kernel.sh).
dtb_name() {
  local compat
  compat="$(tr '\0' '\n' < "$DT_ROOT/compatible" 2>/dev/null || true)"
  case "$compat" in
    *asus,zenbook-a14-ux3407qa-lcd*) echo x1p42100-asus-zenbook-a14-lcd.dtb ;;
    *asus,zenbook-a14-ux3407qa*)     echo x1p42100-asus-zenbook-a14.dtb ;;
    *asus,zenbook-a14-ux3407ra-lcd*) echo x1e80100-asus-zenbook-a14-lcd.dtb ;;
    *asus,zenbook-a14-ux3407ra*)     echo x1e80100-asus-zenbook-a14.dtb ;;
    *) return 1 ;;
  esac
}

# The BLS entry GRUB uses for kernel $1 (not one of ours).
source_entry() {
  local f
  for f in "$ENTRIES"/*.conf; do
    [[ -e $f && $f != *-"$TAG".conf ]] || continue
    awk -v k="vmlinuz-$1" '$1=="linux" { n=split($2,p,"/"); if (p[n]==k) found=1 } END { exit !found }' "$f" && {
      echo "$f"; return 0; }
  done
  return 1
}

live_has_links() { [[ -d $DT_ROOT/sound/displayport-2-dai-link ]]; }

# ---------------------------------------------------------------- check
do_check() {
  info "HDMI audio check  (kernel $(uname -r))"
  if live_has_links; then
    ok "the running device tree has the DisplayPort/HDMI audio links"
    [[ "$(tr '\0' '\n' < "$DT_ROOT/compatible" | head -1)" == armbook,dp-audio ]] && \
      ok "booted from the HDMI audio entry"
  else
    warn "the running device tree has NO DisplayPort/HDMI audio links (this is why HDMI is silent)"
  fi
  if [[ -r /proc/asound/cards ]] && grep -q '\[' /proc/asound/cards; then
    ok "sound card: $(grep -m1 '\[' /proc/asound/cards | sed 's/.*\]: //')"
  else
    warn "no sound card at all: fix the speakers first (sudo ./hwtest.sh)"
  fi
  if command -v amixer >/dev/null; then
    local jacks
    jacks="$(amixer -c 0 controls 2>/dev/null | grep -o "DP[0-9] Jack" | sort -u | tr '\n' ' ')"
    if [[ -n $jacks ]]; then
      ok "DisplayPort jacks: $jacks"
      local s
      s="$(amixer -c 0 cget iface=CARD,name='DP2 Jack' 2>/dev/null | sed -n 's/.*: values=//p')"
      [[ -n $s ]] && echo "     HDMI port (DP2) plugged in: $s"
    elif live_has_links; then
      warn "no DP jack controls although the links exist: check 'sudo dmesg | grep -i -E \"q6apm|dp|snd\"'"
    fi
  fi
  if secure_boot_on; then
    warn "Secure Boot is on. GRUB won't load a custom device tree with Secure Boot on,"
    warn "so the HDMI audio entry needs Secure Boot turned off in the firmware setup."
  else
    ok "Secure Boot is off"
  fi
  local e
  e="$(ls "$ENTRIES"/*-"$TAG".conf 2>/dev/null | wc -l)"
  [[ $e -gt 0 ]] && ok "$e HDMI audio boot entr$([[ $e -eq 1 ]] && echo y || echo ies) installed"
  return 0
}

# ---------------------------------------------------------------- undo
do_undo() {
  need_root
  rm -f "$ENTRIES"/*-"$TAG".conf
  rm -rf "$DTB_DIR" "$LIBDIR"
  rm -f "$HOOK" "$DEFAULT_FLAG"
  rmdir "$CONF_DIR" 2>/dev/null || true
  # If the saved default was one of ours, go back to the newest normal kernel.
  if grub2-editenv list 2>/dev/null | grep -q "saved_entry=.*-$TAG$"; then
    grubby --set-default "$(ls -1t /boot/vmlinuz-* | grep -v rescue | head -1)" >/dev/null 2>&1 || true
  fi
  ok "Removed the HDMI audio boot entries. Default boot: $(grubby --default-kernel 2>/dev/null || echo unknown)"
}

do_remove_kernel() {
  rm -f "$ENTRIES"/*-"$KVER"-"$TAG".conf
  rm -rf "${DTB_DIR:?}/$KVER"
}

# ---------------------------------------------------------------- install
do_install() {
  need_root
  command -v python3 >/dev/null || die "python3 is needed (sudo dnf install python3)"
  local dtb src="" entry new id prefix linux_path title
  dtb="$(dtb_name)" || die "Can't tell which Zenbook A14 this is from $DT_ROOT/compatible"

  for f in "/boot/dtb-$KVER/qcom/$dtb" "/lib/modules/$KVER/dtb/qcom/$dtb" "/usr/lib/modules/$KVER/dtb/qcom/$dtb"; do
    [[ -r $f ]] && { src="$f"; break; }
  done
  local from_live=()
  if [[ -z $src ]]; then
    [[ $KVER == "$(uname -r)" && -r /sys/firmware/fdt ]] || die "No device tree found for kernel $KVER"
    src=/sys/firmware/fdt from_live=(--from-live)
    warn "no $dtb shipped with $KVER; using the device tree it booted with"
  fi

  if py check "$src"; then
    ok "kernel $KVER's own device tree already has HDMI audio; no extra entry needed"
    do_remove_kernel
    return 0
  fi

  entry="$(source_entry "$KVER")" || die "No boot entry for kernel $KVER in $ENTRIES"
  linux_path="$(awk '$1=="linux"{print $2; exit}' "$entry")"
  prefix="${linux_path%/*}"            # "" when /boot is its own partition, "/boot" otherwise
  title="$(sed -n 's/^title[[:space:]]\{1,\}//p' "$entry" | head -1)"

  install -d -m 0755 "$DTB_DIR/$KVER"
  py patch "$src" "$DTB_DIR/$KVER/$dtb.tmp" "${from_live[@]}" >/dev/null
  mv -f "$DTB_DIR/$KVER/$dtb.tmp" "$DTB_DIR/$KVER/$dtb"
  chmod 0644 "$DTB_DIR/$KVER/$dtb"

  new="${entry%.conf}-$TAG.conf"
  id="$(basename "$new" .conf)"
  {
    echo "title ${title:-Fedora Linux ($KVER)} (HDMI audio)"
    grep -v -E '^(title|devicetree)[[:space:]]' "$entry"
    echo "devicetree $prefix/armbook-dtb/$KVER/$dtb"
  } > "$new.tmp"
  mv -f "$new.tmp" "$new"
  chmod 0644 "$new"
  command -v restorecon >/dev/null && restorecon -R "$new" "$DTB_DIR" >/dev/null 2>&1 || true
  ok "boot entry: ${title:-$KVER} (HDMI audio)"

  if [[ $MAKE_DEFAULT -eq 1 ]]; then
    install -d -m 0755 "$CONF_DIR"; touch "$DEFAULT_FLAG"
  fi
  if [[ -e $DEFAULT_FLAG ]]; then
    grub2-editenv - set "saved_entry=$id"
    ok "made it the default boot entry"
  elif [[ $FROM_HOOK -eq 0 ]]; then
    # Boot it once on the next restart only. If anything goes wrong, the
    # restart after that is back on your normal entry.
    grub2-reboot "$id"
    ok "the next restart (only that one) uses it"
  fi
}

install_hook() {
  install -d -m 0755 "$LIBDIR/lib"
  install -m 0755 "$HERE/hdmi-audio.sh" "$LIBDIR/hdmi-audio.sh"
  install -m 0644 "$HERE/lib/common.sh" "$HERE/lib/dt_dp_audio.py" "$LIBDIR/lib/"
  install -d -m 0755 "$(dirname "$HOOK")"
  cat > "$HOOK" <<EOF
#!/bin/sh
# Added by hdmi-audio.sh (Zenbook A14 on Fedora): keeps an "(HDMI audio)" boot
# entry for every installed kernel. Remove with: sudo $LIBDIR/hdmi-audio.sh --undo
case "\$1" in
  add)    $LIBDIR/hdmi-audio.sh --kernel "\$2" || echo "hdmi-audio: skipped \$2" >&2 ;;
  remove) $LIBDIR/hdmi-audio.sh --remove-kernel "\$2" || true ;;
esac
exit 0
EOF
  chmod 0755 "$HOOK"
}

case "$MODE" in
  check) do_check ;;
  undo) do_undo ;;
  remove) need_root; do_remove_kernel ;;
  install)
    if [[ $FROM_HOOK -eq 0 ]]; then
      is_zenbook_a14 || warn "This doesn't look like a Zenbook A14."
      if secure_boot_on; then
        warn "Secure Boot is on. GRUB refuses custom device trees with Secure Boot on, so the"
        warn "new entry won't have HDMI audio until you turn Secure Boot off in the firmware setup"
        warn "(press F2 at power-on, Security tab). Your normal entries keep working either way."
      fi
    fi
    do_install
    if [[ $FROM_HOOK -eq 0 ]]; then
      install_hook
      ok "future kernels get an HDMI audio entry automatically"
      echo
      if [[ $MAKE_DEFAULT -eq 1 ]]; then
        echo "Reboot. Then pick the HDMI output in Settings > Sound."
      else
        echo "Reboot. The next boot (only that one) uses the HDMI audio entry; after that"
        echo "you're back on your normal entry. Pick the HDMI output in Settings > Sound."
        echo "If it works, keep it:"
        echo "  sudo $HERE/hdmi-audio.sh --make-default"
      fi
      echo "Check after the reboot with:  $HERE/hdmi-audio.sh --check"
    fi
    ;;
esac
