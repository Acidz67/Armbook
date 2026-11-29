#!/usr/bin/env bash
# Zenbook A14 (UX3407QA) cameras + Windows-Hello-style face login on Fedora.
#
#   sudo ./install-camera.sh            interactive menu
#   sudo ./install-camera.sh --all      every step (asks before each)
#   sudo ./install-camera.sh kernel     build + install the camera kernel (then reboot)
#   sudo ./install-camera.sh howdy      build + install Howdy for the IR camera
#   sudo ./install-camera.sh face       register your face (sudo howdy add)
#   sudo ./install-camera.sh pam        use face login for sudo + the KDE lock screen
#   sudo ./install-camera.sh tuning     install the RGB camera libcamera tuning file
#   sudo ./install-camera.sh status     show what is installed and working
#   sudo ./install-camera.sh uninstall  remove face login, Howdy and the camera kernel
#
# The kernel step must be done (and booted) before the Howdy steps.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"
CAM="$HERE/camera"
KVER="$(tr -d ' \n' < "$HERE/patches/kernel/BASE_VERSION")-zenbookcam"
HOWDY_CONF=/etc/howdy/config.ini
PAM_FILES=(/etc/pam.d/sudo /etc/pam.d/kde)
UDEV_RULE=/etc/udev/rules.d/70-howdy-ir.rules

need_root "$@"
TARGET_USER="${SUDO_USER:-}"
[[ -n $TARGET_USER && $TARGET_USER != root ]] || die "Run with sudo from your normal account (the face is registered for that user)."
USER_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
BUILD="$USER_HOME/zenbook-kernel/howdy-build"
as_user() { sudo -u "$TARGET_USER" -H "$@"; }

ask() { # ask "question" default(y|n)
  local q=$1 d=${2:-y} a
  if [[ $d == y ]]; then read -rp "$q [Y/n] " a; [[ -z $a || $a == [yY]* ]]
  else read -rp "$q [y/N] " a; [[ $a == [yY]* ]]; fi
}

on_camera_kernel() { [[ $(uname -r) == *zenbookcam* ]]; }
ir_sensor_present() { grep -qs '^hm1092' /sys/class/video4linux/v4l-subdev*/name; }
rgb_sensor_present() { grep -qs '^ov02c10' /sys/class/video4linux/v4l-subdev*/name; }

# ------------------------------------------------------------------ steps
step_kernel() {
  info "Step 1: camera kernel ($KVER)"
  is_zenbook_a14 || die "This doesn't look like a Zenbook A14."
  tr '\0' '\n' < /proc/device-tree/compatible | grep -q '^asus,zenbook-a14-ux3407qa' \
    || warn "The camera patches are for the UX3407QA (Snapdragon X / X1P42100). Other models won't get cameras."
  local mk=()
  ask "Make the camera kernel the default boot entry?" y && mk=(--make-default)
  "$HERE/build-kernel.sh" --yes "${mk[@]}"
  ok "Reboot now, then run:  sudo $0 howdy"
}

fetch_sources() {
  as_user mkdir -p "$BUILD/src"
  while read -r f sum url; do
    [[ -z $f || $f == \#* ]] && continue
    if [[ ! -f $BUILD/src/$f ]] || ! echo "$sum  $BUILD/src/$f" | sha256sum -c --quiet - 2>/dev/null; then
      info "Downloading $f"
      as_user curl -fsSL -o "$BUILD/src/$f" "$url"
    fi
    echo "$sum  $BUILD/src/$f" | sha256sum -c --quiet - || die "checksum mismatch: $f"
  done < "$CAM/howdy/sources.txt"
  ok "sources verified"
}

build_rpms() {
  local T="$BUILD/rpmbuild" D
  D=(--define "_topdir $T")
  as_user mkdir -p "$T"/{SOURCES,SPECS,BUILD,RPMS,SRPMS}
  as_user cp "$BUILD"/src/dlib-*.tar.gz "$T/SOURCES/"
  if ! ls "$T"/RPMS/*/python3-dlib-*.rpm >/dev/null 2>&1; then
    info "Building dlib (15-30 minutes)"
    as_user rpmbuild "${D[@]}" -bb "$CAM/howdy/python-dlib.spec" > "$BUILD/dlib-build.log" 2>&1 \
      || die "dlib build failed, see $BUILD/dlib-build.log"
  fi
  info "Building python-keyboard and python-pyv4l2"
  for s in "$BUILD"/src/python-keyboard-*.src.rpm "$BUILD"/src/python-pyv4l2-*.src.rpm; do
    as_user rpmbuild "${D[@]}" --rebuild "$s" > "$BUILD/$(basename "$s").log" 2>&1 \
      || die "build failed, see $BUILD/$(basename "$s").log"
  done
  info "Building Howdy with the CAMSS IR camera reader"
  as_user rpm "${D[@]}" -i "$BUILD"/src/howdy-*.src.rpm
  as_user cp "$CAM/howdy/0001-camss-ir-recorder.patch" "$T/SOURCES/zenbook-camss-ir-recorder.patch"
  local S="$T/SPECS/howdy.spec"
  if ! grep -q zenbook-camss-ir-recorder "$S"; then
    as_user sed -i \
      -e 's|^Patch0:\(.*\)$|Patch0:\1\nPatch100:       zenbook-camss-ir-recorder.patch|' \
      -e 's|^Release:\(\s*\)\([0-9]*\)%{?dist}|Release:\1\2.zenbook%{?dist}|' \
      -e 's|^Requires:       python3dist(pyv4l2)|&\nRequires:       v4l-utils|' "$S"
  fi
  as_user rpmbuild "${D[@]}" -bb "$S" > "$BUILD/howdy-build.log" 2>&1 \
    || die "Howdy build failed, see $BUILD/howdy-build.log"
}

set_howdy_key() { # section key value
  python3 -I - "$HOWDY_CONF" "$1" "$2" "$3" <<'PY'
import re, sys
path, sec, key, val = sys.argv[1:]
lines = open(path).read().split('\n'); cur = None
for i, l in enumerate(lines):
    m = re.match(r'^\[(.+)\]\s*$', l)
    if m: cur = m.group(1); continue
    if cur == sec and re.match(r'^\s*%s\s*=' % re.escape(key), l):
        lines[i] = '%s = %s' % (key, val); break
else:
    idx = next(i for i, l in enumerate(lines) if l.strip() == '[%s]' % sec)
    lines.insert(idx + 1, '%s = %s' % (key, val))
open(path, 'w').write('\n'.join(lines))
PY
}

step_howdy() {
  info "Step 2: Howdy face recognition for the IR camera"
  on_camera_kernel || die "Boot the camera kernel first (sudo $0 kernel, then reboot)."
  ir_sensor_present || die "The IR camera (hm1092) wasn't detected. Check: journalctl -k -b | grep -i hm1092"
  info "Installing build and runtime packages"
  dnf install -y gcc-c++ cmake python3-devel python3-numpy python3-opencv python3-setuptools \
    python3-pip python3-wheel python3-Cython meson ninja-build pam-devel inih-devel libevdev-devel \
    libv4l-devel rpm-build openblas-devel bzip2 v4l-utils curl >/dev/null
  fetch_sources
  build_rpms
  local R="$BUILD/rpmbuild/RPMS"
  info "Installing Howdy"
  dnf install -y "$R"/aarch64/python3-dlib-*.rpm "$R"/noarch/python3-keyboard-*.rpm \
    "$R"/aarch64/python3-pyv4l2-[0-9]*.rpm "$R"/aarch64/howdy-[0-9]*.aarch64.rpm "$R"/noarch/howdy-data-*.rpm
  install -m 0644 "$CAM/howdy/70-howdy-ir.rules" "$UDEV_RULE"
  udevadm control --reload
  udevadm trigger --subsystem-match=video4linux --action=change
  udevadm settle
  [[ -e /dev/howdy-ir ]] || warn "/dev/howdy-ir didn't appear"
  [[ -f $HOWDY_CONF.orig ]] || cp -a "$HOWDY_CONF" "$HOWDY_CONF.orig"
  set_howdy_key video device_path /dev/howdy-ir
  set_howdy_key video recording_plugin camss_ir
  set_howdy_key video frame_width 648
  set_howdy_key video frame_height 368
  set_howdy_key video dark_threshold 95
  set_howdy_key video timeout 6
  set_howdy_key video camss_exposure 719
  set_howdy_key video camss_gain 0
  set_howdy_key video camss_media /dev/media0
  set_howdy_key video camss_sensor hm1092
  set_howdy_key video camss_csiphy msm_csiphy0
  set_howdy_key video camss_csid msm_csid3
  set_howdy_key video camss_rdi msm_vfe1_rdi0
  ok "Howdy installed and pointed at the IR camera"
}

step_face() {
  info "Step 3: register your face for '$TARGET_USER'"
  command -v howdy >/dev/null || die "Install Howdy first (sudo $0 howdy)."
  echo "   Sit as you normally do and look at the screen. Registering 3 times"
  echo "   (e.g. normal light, dim light, with/without glasses) works best."
  local n=0
  while :; do
    howdy -U "$TARGET_USER" -y add || warn "No face found that time - look at the screen and try again."
    n=$((n + 1))
    ask "Add another face model? ($n so far)" "$([[ $n -lt 3 ]] && echo y || echo n)" || break
  done
  info "Checking recognition (look at the screen)"
  if as_user python3 /usr/lib/python3*/site-packages/howdy/compare.py "$TARGET_USER" >/dev/null 2>&1; then
    ok "Recognised you"
  else
    warn "Not recognised this time. Try again with: python3 $CAM/howdy/howdy-debug.py $TARGET_USER"
  fi
}

step_pam() {
  info "Step 4: face login for sudo and the KDE lock screen"
  command -v howdy >/dev/null || die "Install Howdy first."
  [[ -n $(ls /etc/howdy/models/ 2>/dev/null) ]] || die "Register your face first (sudo $0 face)."
  echo "   Adds 'auth sufficient pam_howdy.so' at the top of: ${PAM_FILES[*]}"
  echo "   A face match logs you in; otherwise you get the normal password prompt."
  echo "   The login screen (SDDM) is left alone so your KDE Wallet still unlocks at login."
  ask "Apply?" y || return 0
  for f in "${PAM_FILES[@]}"; do
    [[ -f $f ]] || { warn "$f missing, skipped"; continue; }
    [[ -f $f.pre-howdy ]] || cp -a "$f" "$f.pre-howdy"
    grep -q pam_howdy.so "$f" || sed -i '0,/^auth/s//auth        sufficient    pam_howdy.so\n&/' "$f"
    ok "$f"
  done
  echo "   Test: open a NEW terminal and run  sudo -k; sudo true  while looking at the screen."
  echo "   Lock screen: Meta+L, look at the screen, press Enter with an empty password box."
}

step_tuning() {
  info "RGB camera libcamera tuning (black level + colour matrix)"
  install -D -m 0644 "$CAM/libcamera/ov02c10.yaml" /usr/share/libcamera/ipa/simple/ov02c10.yaml
  ok "Installed. Restart camera apps (or: systemctl --user restart wireplumber pipewire)."
}

step_status() {
  info "Status"
  echo "   running kernel : $(uname -r) $(on_camera_kernel && echo '(camera kernel)' || echo '(not the camera kernel)')"
  echo "   default kernel : $(grubby --default-kernel 2>/dev/null)"
  echo "   RGB camera     : $(rgb_sensor_present && echo detected || echo 'not detected')"
  echo "   IR camera      : $(ir_sensor_present && echo detected || echo 'not detected')"
  echo "   howdy          : $(rpm -q howdy 2>/dev/null || echo 'not installed')"
  echo "   face models    : $(ls /etc/howdy/models/ 2>/dev/null | tr '\n' ' ')"
  for f in "${PAM_FILES[@]}"; do
    echo "   $f : $(grep -q pam_howdy.so "$f" 2>/dev/null && echo 'face login on' || echo 'password only')"
  done
}

step_uninstall() {
  info "Uninstall"
  for f in "${PAM_FILES[@]}"; do
    if [[ -f $f.pre-howdy ]]; then cp -a "$f.pre-howdy" "$f" && rm -f "$f.pre-howdy" && ok "restored $f"
    elif grep -q pam_howdy.so "$f" 2>/dev/null; then sed -i '/pam_howdy.so/d' "$f" && ok "cleaned $f"; fi
  done
  if rpm -q howdy >/dev/null 2>&1 && ask "Remove Howdy, dlib and your face models?" y; then
    dnf remove -y howdy howdy-data howdy-gtk python3-dlib python3-pyv4l2 python3-keyboard 2>/dev/null || true
    rm -rf /etc/howdy "$UDEV_RULE"
  fi
  [[ -f /usr/share/libcamera/ipa/simple/ov02c10.yaml ]] && ask "Remove the libcamera tuning file?" n \
    && rm -f /usr/share/libcamera/ipa/simple/ov02c10.yaml
  if [[ -e /boot/vmlinuz-$KVER ]] && ask "Remove the camera kernel $KVER?" n; then
    "$HERE/build-kernel.sh" --remove
  fi
  ok "Done"
}

menu() {
  step_status
  echo
  echo "  1) Build + install the camera kernel (then reboot)"
  echo "  2) Build + install Howdy for the IR camera"
  echo "  3) Register your face"
  echo "  4) Use face login for sudo + lock screen"
  echo "  5) Install the RGB camera tuning file"
  echo "  6) Uninstall"
  echo "  q) Quit"
  read -rp "Choose: " c
  case "$c" in
    1) step_kernel ;; 2) step_howdy ;; 3) step_face ;; 4) step_pam ;;
    5) step_tuning ;; 6) step_uninstall ;; *) exit 0 ;;
  esac
}

case "${1:-menu}" in
  menu) menu ;;
  --all|all)
    if ! on_camera_kernel; then
      step_kernel; exit 0
    fi
    ask "Build and install Howdy?" y && step_howdy
    ask "Register your face now?" y && step_face
    ask "Use face login for sudo and the lock screen?" y && step_pam
    ask "Install the RGB camera tuning file?" y && step_tuning
    step_status ;;
  kernel) step_kernel ;;
  howdy) step_howdy ;;
  face) step_face ;;
  pam) step_pam ;;
  tuning) step_tuning ;;
  status) step_status ;;
  uninstall) step_uninstall ;;
  -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) die "unknown command: $1 (try --help)" ;;
esac
