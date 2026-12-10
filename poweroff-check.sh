#!/usr/bin/env bash
# Find out why "Shut down" restarts the laptop instead of powering it off.
#
#   sudo ./poweroff-check.sh              check the last shutdown and the power-off path
#   sudo ./poweroff-check.sh --report     also save a report file to attach to issues
#   sudo ./poweroff-check.sh --try-psci   boot with efi=noruntime so power-off uses PSCI
#   sudo ./poweroff-check.sh --undo       remove efi=noruntime again
#
# Run it right after the laptop came back up from a "shutdown" that restarted it.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

PARAM="efi=noruntime"

has_param() { grep -qw -- "$PARAM" /proc/cmdline; }

case "${1:-}" in
  --try-psci)
    need_root "$@"
    grubby --update-kernel=ALL --args="$PARAM" || die "grubby failed"
    ok "Added $PARAM to every boot entry."
    echo "   Reboot, then shut down and see whether it stays off."
    echo "   Undo with: sudo $0 --undo"
    exit 0 ;;
  --undo)
    need_root "$@"
    grubby --update-kernel=ALL --remove-args="$PARAM" || die "grubby failed"
    ok "Removed $PARAM from every boot entry. Reboot to apply."
    exit 0 ;;
  --report) REPORT="poweroff-report-$(date +%Y%m%d-%H%M%S).txt" ;;
  ""|--check) REPORT="" ;;
  -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
  *) die "Unknown option: $1 (see --help)" ;;
esac

[[ $EUID -eq 0 ]] || echo "(Run with sudo to read the previous boot's log and the kernel log.)"
if [[ -n $REPORT ]]; then
  exec > >(tee >(sed 's/\x1b\[[0-9;]*m//g' > "$REPORT")) 2>&1
fi

hdr()  { printf '\n%s%s%s\n' "$C_BLU" "$*" "$C_RST"; }
line() { printf '  %-18s %s\n' "$1" "$2"; }
note() { printf '  %s%s%s\n' "$C_YLW" "$*" "$C_RST"; }

echo "Zenbook A14 power-off check  $(date '+%Y-%m-%d %H:%M')"
line Model "$(dt_model || echo unknown)"
line Kernel "$(uname -r)"
line "Kernel cmdline" "$(sed 's/^BOOT_IMAGE=[^ ]* *//' /proc/cmdline)"
[[ -r /etc/fedora-release ]] && line OS "$(cat /etc/fedora-release)"
command -v systemctl >/dev/null && line systemd "$(systemctl --version | head -1)"

# --- How the previous boot ended -----------------------------------------------
hdr "How the previous boot ended"
verdict=unknown
if prev="$(journalctl -b -1 -q --no-pager -o short-monotonic 2>/dev/null)" && [[ -n $prev ]]; then
  tailp="$(tail -n 400 <<<"$prev")"
  if grep -qE 'Reached target .*(Power-Off|System Power Off)|systemd-poweroff' <<<"$tailp"; then
    verdict=poweroff
  elif grep -qE 'Reached target .*(System Reboot|Reboot)|systemd-reboot|kexec' <<<"$tailp"; then
    verdict=reboot
  elif grep -qE 'Reached target .*(Shutdown|Final Step)' <<<"$tailp"; then
    verdict=shutdown-unknown
  else
    verdict=abrupt
  fi
  case $verdict in
    poweroff) line Requested "power off (systemd reached the Power-Off target)"
              note "Linux asked for power off but the machine restarted. The firmware call that"
              note "powers the laptop off is the suspect: try  sudo $0 --try-psci" ;;
    reboot)   line Requested "REBOOT, not power off"
              note "Something asked for a restart. Check pending offline updates (below) and"
              note "what the desktop's Shut Down button does." ;;
    shutdown-unknown) line Requested "shutdown (target type not logged)" ;;
    abrupt)   line Requested "nothing: the log just stops"
              note "The previous boot ended without a clean shutdown: a crash, a hang reset by the"
              note "watchdog, or the power-off itself resetting the machine. See crash logs below." ;;
  esac
  echo "  Last lines of the previous boot:"
  tail -n 25 <<<"$prev" | sed 's/^/    /'
else
  line Requested "unknown (no log for the previous boot)"
  note "Make the journal persistent so the next try is recorded:"
  note "  sudo mkdir -p /var/log/journal && sudo systemctl restart systemd-journald"
fi

# --- Offline updates -------------------------------------------------------------
hdr "Pending offline updates"
if [[ -e /system-update || -L /system-update ]]; then
  line /system-update "present: the next shutdown or restart installs updates first"
  note "Updates installed at shutdown end with a restart unless the desktop asked to power off."
  note "Finish them once with:  sudo dnf offline reboot   (or let Discover finish), then try again."
else
  line /system-update "none"
fi
command -v dnf >/dev/null && dnf offline status 2>/dev/null | sed 's/^/  /' | head -5
act=/var/lib/PackageKit/offline-update-action
[[ -r $act ]] && line "After updating" "$(cat "$act")"
if [[ $EUID -eq 0 ]]; then
  ran="$(journalctl -q --no-pager -o short -u packagekit-offline-update.service -u dnf5-offline-transaction.service --since -14d 2>/dev/null | grep -iE 'start|finish|reboot|power' | tail -6)"
  if [[ -n $ran ]]; then
    note "Updates were installed during a shutdown recently. That boot shows a blue/dark"
    note "'Installing updates' screen and then RESTARTS. This is normal Fedora behaviour,"
    note "not a power fault. Shutting down again afterwards powers off."
    sed 's/^/    /' <<<"$ran"
  else
    line "Recent runs" "no offline update installs in the last 14 days"
  fi
fi

# --- Power-off path ----------------------------------------------------------------
hdr "Power-off path"
if [[ -d /sys/firmware/efi ]]; then
  if has_param; then
    line "EFI runtime" "off ($PARAM is set): power off goes straight to PSCI"
  elif [[ $EUID -eq 0 ]] && dmesg 2>/dev/null | grep -qiE 'efi.*runtime.*(disabled|not supported|unavailable)'; then
    line "EFI runtime" "disabled by the kernel: power off uses PSCI"
  else
    line "EFI runtime" "on: power off goes through the UEFI ResetSystem call"
  fi
else
  line "EFI runtime" "no EFI: power off uses PSCI"
fi
if [[ $EUID -eq 0 ]]; then
  psci="$(dmesg 2>/dev/null | grep -iE 'psci:' | head -3)"
  [[ -n $psci ]] && while read -r l; do line PSCI "${l#*] }"; done <<<"$psci"
  rb="$(dmesg 2>/dev/null | grep -iE 'reboot:|restart handler|power.?off|qcom.?pon' | grep -viE 'command line|usb|ucsi' | tail -5)"
  [[ -n $rb ]] && { echo "  Kernel log mentions:"; sed 's/^/    /' <<<"$rb"; }
fi
for f in /sys/kernel/reboot/mode /sys/kernel/reboot/type; do
  [[ -r $f ]] && line "$(basename "$f")" "$(cat "$f")"
done

# --- Crash logs -------------------------------------------------------------------
hdr "Crash logs (pstore)"
pst="$(ls /sys/fs/pstore/ 2>/dev/null; ls /var/lib/systemd/pstore/ 2>/dev/null)"
if [[ -n $pst ]]; then
  note "Saved crash records found. A crash during shutdown restarts the laptop:"
  sed 's/^/    /' <<<"$pst" | head -10
else
  line pstore "nothing saved"
fi

# --- Things that turn the laptop back on ---------------------------------------
hdr "Things that can turn it back on"
for p in /sys/class/power_supply/*; do
  [[ -r $p/online && $(cat "$p/type" 2>/dev/null) != Battery ]] || continue
  line "$(basename "$p")" "$([[ $(cat "$p/online") == 1 ]] && echo 'charger connected' || echo 'no charger')"
done
for r in /sys/class/rtc/rtc*; do
  [[ -r $r/wakealarm ]] || continue
  wa="$(cat "$r/wakealarm" 2>/dev/null)"
  line "$(basename "$r") alarm" "${wa:+set for $(date -d "@$wa" 2>/dev/null)}${wa:-not set}"
done
note "Test once on battery with nothing plugged in. If it then stays off, the charger or"
note "a USB-C device is what turns it back on, not Linux."

# --- Summary --------------------------------------------------------------------
hdr "What to try next"
case $verdict in
  poweroff|abrupt)
    if has_param; then
      echo "  $PARAM is already set and it still restarts. Attach this report to an issue."
    else
      echo "  1. sudo $0 --try-psci, reboot, then shut down."
      echo "  2. If it stays off, keep it. If not, run sudo $0 --undo and attach this report."
    fi ;;
  reboot)
    echo "  Use 'sudo systemctl poweroff' from a terminal. If that stays off, the desktop or an"
    echo "  update is asking for a restart, not the hardware." ;;
  *)
    echo "  Shut down with 'sudo systemctl poweroff', let it restart, then run this again." ;;
esac
[[ -n $REPORT ]] && echo && echo "Report saved to $REPORT"
exit 0
