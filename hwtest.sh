#!/usr/bin/env bash
# Check that the Zenbook A14 hardware is detected and working on Fedora.
# Run with sudo for the full picture (kernel log access).
#
#   sudo ./hwtest.sh              run all checks
#   sudo ./hwtest.sh --report     also save a report file to attach to issues
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

REPORT=""
case "${1:-}" in
  --report) REPORT="zenbook-a14-report-$(date +%Y%m%d-%H%M%S).txt" ;;
  -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
esac
if [[ -n $REPORT ]]; then
  exec > >(tee >(sed 's/\x1b\[[0-9;]*m//g' > "$REPORT")) 2>&1
fi

PASS=0 FAIL=0 WARN=0
pass() { printf '  %sPASS%s  %-14s %s\n' "$C_GRN" "$C_RST" "$1" "$2"; PASS=$((PASS+1)); }
fail() { printf '  %sFAIL%s  %-14s %s\n' "$C_RED" "$C_RST" "$1" "$2"; FAIL=$((FAIL+1)); }
wrn()  { printf '  %sWARN%s  %-14s %s\n' "$C_YLW" "$C_RST" "$1" "$2"; WARN=$((WARN+1)); }
hint() { printf '        %s%s%s\n' "$C_DIM" "$*" "$C_RST"; }

KLOG=""
if KLOG="$(dmesg 2>/dev/null)"; then :; else
  KLOG=""; echo "(Run with sudo to include kernel log checks.)"
fi
klog() { [[ -n $KLOG ]] && grep -iE "$1" <<<"$KLOG"; }

echo "Zenbook A14 hardware test  $(date '+%Y-%m-%d %H:%M')"
echo "Model:  $(dt_model || echo unknown)"
echo "Kernel: $(uname -r)"
[[ -r /etc/fedora-release ]] && echo "OS:     $(cat /etc/fedora-release)"
echo

# --- Firmware ----------------------------------------------------------------
echo "Firmware"
mapfile -t fw < <(dt_firmware_names)
miss=()
for f in "${fw[@]}"; do fw_present "$f" || miss+=("$f"); done
if [[ ${#fw[@]} -eq 0 ]]; then
  wrn firmware "device tree lists no firmware files"
elif [[ ${#miss[@]} -eq 0 ]]; then
  pass firmware "all ${#fw[@]} files the device tree asks for are installed"
else
  fail firmware "${#miss[@]} of ${#fw[@]} missing"
  for m in "${miss[@]}"; do hint "missing $m"; done
  hint "fix: sudo ./install-firmware.sh"
fi

shopt -s nullglob
rp_bad=0 rp_n=0
for rp in /sys/class/remoteproc/remoteproc*; do
  rp_n=$((rp_n+1))
  name="$(cat "$rp/name" 2>/dev/null)"; state="$(cat "$rp/state" 2>/dev/null)"
  fwn="$(cat "$rp/firmware" 2>/dev/null)"
  if [[ $state == running ]]; then
    pass dsp "${name} running (${fwn##*/})"
  else
    fail dsp "${name} is '${state}' (${fwn##*/})"; rp_bad=1
  fi
done
[[ $rp_n -gt 0 ]] || fail dsp "no remote processors found (ADSP/CDSP)"
[[ $rp_bad -eq 0 ]] || hint "the ADSP runs battery and audio; install firmware and reboot"
echo

# --- Battery -----------------------------------------------------------------
echo "Power"
BAT=""
for b in /sys/class/power_supply/*; do
  [[ "$(cat "$b/type" 2>/dev/null)" == Battery ]] && BAT="$b" && break
done
if [[ -z $BAT ]]; then
  fail battery "no battery device"
else
  cap="$(cat "$BAT/capacity" 2>/dev/null)"; st="$(cat "$BAT/status" 2>/dev/null)"
  if [[ -z $cap ]]; then
    en="$(cat "$BAT/energy_now" 2>/dev/null)"; ef="$(cat "$BAT/energy_full" 2>/dev/null)"
    [[ -n $en && -n $ef && $ef -gt 0 ]] && cap=$(( en * 100 / ef ))
  fi
  if [[ -n $cap ]]; then
    pass battery "${cap}% ${st:-} ($(basename "$BAT"))"
  else
    fail battery "$(basename "$BAT") exists but reports no charge level"
    hint "usually means the ADSP firmware isn't running"
  fi
fi
ac=""
for a in /sys/class/power_supply/*; do
  [[ "$(cat "$a/type" 2>/dev/null)" =~ ^(Mains|USB)$ ]] && [[ "$(cat "$a/online" 2>/dev/null)" == 1 ]] && ac=1
done
[[ -n $ac ]] && pass charger "connected" || wrn charger "not detected (fine if unplugged)"
echo

# --- Wireless ----------------------------------------------------------------
echo "Wireless"
wifi_if=""
for n in /sys/class/net/*; do
  drv="$(basename "$(readlink -f "$n/device/driver" 2>/dev/null)")"
  [[ $drv == ath11k_pci || $drv == ath12k_pci ]] && wifi_if="$(basename "$n")" && wifi_drv="$drv"
done
if [[ -n $wifi_if ]]; then
  pass wifi "$wifi_if up via ${wifi_drv}"
  if command -v nmcli >/dev/null; then
    cnt="$(nmcli -t -f SSID dev wifi list ifname "$wifi_if" 2>/dev/null | sed '/^$/d' | wc -l)"
    [[ $cnt -gt 0 ]] && pass wifi-scan "$cnt networks visible" || wrn wifi-scan "no networks found in scan"
  fi
else
  fail wifi "built-in Wi-Fi interface not found"
  if klog 'failed to fetch board data' >/dev/null; then
    hint "board file missing: $(klog 'failed to fetch board data' | head -1 | sed 's/.*for //; s/ from.*//')"
    hint "fix: sudo ./install-firmware.sh (needs the Asus WLAN package)"
  fi
fi
if rfkill list 2>/dev/null | grep -q 'Soft blocked: yes'; then wrn rfkill "a radio is soft-blocked (rfkill unblock all)"; fi

bt=(/sys/class/bluetooth/hci*)
if [[ ${#bt[@]} -gt 0 ]]; then
  pass bluetooth "$(basename "${bt[0]}") present"
else
  fail bluetooth "no Bluetooth controller"
fi
echo

# --- Audio -------------------------------------------------------------------
echo "Audio"
if [[ -r /proc/asound/cards ]] && grep -q '\[' /proc/asound/cards; then
  card="$(grep -m1 '\[' /proc/asound/cards | sed 's/.*\]: //')"
  pass sound-card "$card"
  pcm="$(grep -c 'playback' /proc/asound/pcm 2>/dev/null || true)"
  [[ ${pcm:-0} -gt 0 ]] && pass playback "$pcm playback device(s)" || fail playback "no playback devices"
  wp_out=""
  if command -v wpctl >/dev/null; then
    if [[ $EUID -eq 0 && -n ${SUDO_USER:-} ]]; then
      wp_out="$(sudo -u "$SUDO_USER" XDG_RUNTIME_DIR="/run/user/$(id -u "$SUDO_USER")" wpctl status 2>/dev/null)"
    elif [[ $EUID -ne 0 ]]; then
      wp_out="$(wpctl status 2>/dev/null)"
    fi
  fi
  if [[ -d $DT_ROOT/sound/displayport-2-dai-link ]]; then
    pass hdmi-audio "DisplayPort/HDMI audio links present"
  else
    wrn hdmi-audio "no HDMI/DisplayPort audio in this device tree"
    hint "run: sudo ./hdmi-audio.sh   (adds a boot entry with HDMI audio)"
  fi
  if [[ -n $wp_out ]]; then
    sinks="$(sed -n '/Sinks:/,/Sources:/p' <<<"$wp_out")"
    if grep -qi 'dummy' <<<"$sinks" || ! grep -q '[0-9]\.' <<<"$sinks"; then
      wrn pipewire "no real output in PipeWire (UCM profile or topology may be missing)"
    else
      pass pipewire "output available"
    fi
  fi
else
  fail sound-card "no sound card"
  klog 'tplg|topology' | tail -2 | while read -r l; do hint "$l"; done
  hint "needs ADSP firmware, audio topology (linux-firmware) and alsa-ucm-conf"
fi
echo

# --- Camera ------------------------------------------------------------------
echo "Camera"
cam_sensor=""
for d in /sys/bus/i2c/devices/*; do
  [[ "$(cat "$d/name" 2>/dev/null)" == ov02c10* ]] && cam_sensor=1
done
if [[ -n $cam_sensor ]] || klog 'ov02c10' >/dev/null; then
  pass sensor "OV02C10 detected"
else
  fail sensor "OV02C10 webcam sensor not detected"
  hint "camera support for the X1P (UX3407QA) is still in progress upstream"
fi
v4l=(/sys/class/video4linux/*/name)
if [[ ${#v4l[@]} -gt 0 ]] && grep -qsE 'camss|msm_vfe|msm_csid' "${v4l[@]}" || [[ -e /sys/module/qcom_camss ]]; then pass camss "Qualcomm camera subsystem present"; else wrn camss "camss not loaded"; fi
if command -v cam >/dev/null; then
  if cam -l 2>/dev/null | grep -q '^[0-9]'; then pass libcamera "$(cam -l 2>/dev/null | grep -m1 '^[0-9]')"; else fail libcamera "libcamera sees no camera"; fi
else
  wrn libcamera "not installed (sudo dnf install libcamera-tools)"
fi
echo

# --- Graphics & display ------------------------------------------------------
echo "Graphics"
if klog 'msm_dpu|msm-dpu|Loaded GMU firmware' >/dev/null || [[ -e /sys/module/msm ]]; then
  pass gpu-driver "msm driver loaded"
else
  fail gpu-driver "msm driver not loaded"
fi
klog 'zap.*(fail|error)|failed to load.*zap' >/dev/null && fail gpu-zap "GPU zap shader failed to load (no 3D acceleration)"
if command -v glxinfo >/dev/null; then
  gx_env=()
  if [[ -z ${DISPLAY:-} ]]; then
    xa="$(ls /run/user/$(id -u)/xauth_* 2>/dev/null | head -1)"
    gx_env=(DISPLAY=:0 ${xa:+XAUTHORITY=$xa})
  fi
  r="$(env "${gx_env[@]}" glxinfo -B 2>/dev/null | grep -m1 'OpenGL renderer' | sed 's/.*: //')"
  if [[ $r == *llvmpipe* || -z $r ]]; then wrn renderer "${r:-unknown} (software rendering)"; else pass renderer "$r"; fi
fi
bl=(/sys/class/backlight/*)
[[ ${#bl[@]} -gt 0 ]] && pass backlight "$(basename "${bl[0]}") (max $(cat "${bl[0]}/max_brightness"))" || fail backlight "no brightness control"
echo

# --- Input, storage, USB, sleep ---------------------------------------------
echo "Other"
grep -qi 'touchpad' /proc/bus/input/devices && pass touchpad "detected" || fail touchpad "not detected"
grep -qiE 'keyboard' /proc/bus/input/devices && pass keyboard "detected" || fail keyboard "not detected"
{ grep -qi 'lid' /proc/bus/input/devices || awk '/gpio-keys/,/^$/' /proc/bus/input/devices | grep -qE '^B: SW=[0-9a-f]*[13579bdf]$'; } && pass lid "lid switch detected" || wrn lid "lid switch not detected"
ls /sys/class/nvme/nvme* >/dev/null 2>&1 && pass nvme "$(cat /sys/class/nvme/nvme0/model 2>/dev/null | xargs)" || wrn nvme "no NVMe drive found"
nusb="$(ls -d /sys/bus/usb/devices/usb* 2>/dev/null | wc -l)"
[[ $nusb -gt 0 ]] && pass usb "$nusb USB bus(es)" || fail usb "no USB buses"
ms="$(cat /sys/power/mem_sleep 2>/dev/null)"
cur="$(grep -o '\[[a-z0-9]*\]' <<<"$ms" | tr -d '[]')"
if [[ $cur == s2idle ]]; then pass suspend "sleep mode is s2idle"
elif [[ $ms == *s2idle* ]]; then
  wrn suspend "sleep mode is ${cur:-unknown}, not s2idle"
  hint "s2idle is the mode supported on Snapdragon X. Switch to it with:"
  hint "sudo grubby --update-kernel=ALL --args=mem_sleep_default=s2idle"
else wrn suspend "s2idle not listed in /sys/power/mem_sleep"; fi
echo

# --- Kernel log --------------------------------------------------------------
if [[ -n $KLOG ]]; then
  echo "Firmware errors in the kernel log"
  errs="$(klog 'firmware.*(fail|error|-2)|direct firmware load .* failed|failed to (load|fetch).*(firmware|board)' | grep -v SELinux | tail -8)"
  if [[ -z $errs ]]; then pass klog "no firmware load errors"; else
    wrn klog "firmware errors found"; while read -r l; do hint "$l"; done <<<"$errs"
  fi
  echo
fi

printf 'Result: %s%d passed%s, %s%d failed%s, %s%d warnings%s\n' \
  "$C_GRN" "$PASS" "$C_RST" "$C_RED" "$FAIL" "$C_RST" "$C_YLW" "$WARN" "$C_RST"
[[ -n $REPORT ]] && echo "Report saved to $REPORT"
[[ $FAIL -eq 0 ]]
