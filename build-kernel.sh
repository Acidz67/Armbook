#!/usr/bin/env bash
# Build and install the Zenbook A14 camera kernel.
#
# Downloads the upstream kernel version the patches were made for
# (patches/kernel/BASE_VERSION), applies patches/kernel/*.patch, builds it with
# Fedora's config plus patches/kernel/config.fragment, and installs it next to
# your Fedora kernels with its own GRUB entry (BLS file with the right device tree).
#
#   sudo ./build-kernel.sh                 build + install, keep current default
#   sudo ./build-kernel.sh --make-default  build + install + boot it by default
#   sudo ./build-kernel.sh --no-install    build only
#   sudo ./build-kernel.sh --remove        remove the installed camera kernel
#
# The build runs as your normal user (not root) in ~/zenbook-kernel/.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"

PATCHES="$HERE/patches/kernel"
VER="$(tr -d ' \n' < "$PATCHES/BASE_VERSION")"
LOCALVER="-zenbookcam"
KVER="$VER$LOCALVER"
MAKE_DEFAULT=0 INSTALL=1 REMOVE=0 ASSUME_YES=0

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --make-default) MAKE_DEFAULT=1 ;;
    --no-install) INSTALL=0 ;;
    --remove) REMOVE=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown option: $1" ;;
  esac
  shift
done

need_root "$@"
[[ "$(uname -m)" == aarch64 ]] || die "Run this on the laptop itself (aarch64)."
BUILD_USER="${SUDO_USER:-}"
[[ -n $BUILD_USER && $BUILD_USER != root ]] || die "Run it with sudo from your normal user account, not as root."
USER_HOME="$(getent passwd "$BUILD_USER" | cut -d: -f6)"
WORK="${WORK:-$USER_HOME/zenbook-kernel}"
SRC="$WORK/linux-$VER"
MACHINE_ID="$(cat /etc/machine-id)"
BLS_FILE="/boot/loader/entries/${MACHINE_ID}-${KVER}.conf"
as_user() { sudo -u "$BUILD_USER" -H "$@"; }

# ---------------------------------------------------------------- remove
if [[ $REMOVE -eq 1 ]]; then
  [[ "$(uname -r)" != "$KVER" ]] || die "You are running $KVER. Boot a Fedora kernel first."
  for p in "$BLS_FILE" "/boot/vmlinuz-$KVER" "/boot/initramfs-$KVER.img" "/boot/System.map-$KVER" \
           "/boot/config-$KVER" "/boot/dtb-$KVER" "/lib/modules/$KVER"; do
    [[ -e $p ]] && { rm -rf -- "$p"; ok "removed $p"; }
  done
  grubby --set-default "$(ls -1t /boot/vmlinuz-*.fc* | head -1)" >/dev/null 2>&1 || true
  ok "Camera kernel removed. Default boot: $(grubby --default-kernel 2>/dev/null)"
  exit 0
fi

# ---------------------------------------------------------------- checks
if command -v mokutil >/dev/null && mokutil --sb-state 2>/dev/null | grep -q enabled; then
  warn "Secure Boot is enabled. This self-built kernel is unsigned and won't boot"
  warn "unless you sign it or turn Secure Boot off. Your Fedora kernels are unaffected."
fi
avail_kb=$(df --output=avail -k "$WORK" 2>/dev/null | tail -1 || df --output=avail -k "$USER_HOME" | tail -1)
(( avail_kb > 25*1024*1024 )) || warn "Less than 25 GB free for the build in $WORK."

# Pick the Fedora config to start from: running Fedora kernel, else the newest one.
BASE_CONFIG="/boot/config-$(uname -r)"
[[ $(uname -r) == *.fc* && -r $BASE_CONFIG ]] || BASE_CONFIG="$(ls -1 /boot/config-*.fc*.aarch64 2>/dev/null | sort -V | tail -1)"
[[ -r $BASE_CONFIG ]] || die "No Fedora kernel config found in /boot."

info "Camera kernel $KVER"
echo "   source     : linux-$VER from kernel.org + $(ls "$PATCHES"/*.patch | wc -l) patches"
echo "   config     : $BASE_CONFIG + patches/kernel/config.fragment"
echo "   build dir  : $SRC (as $BUILD_USER)"
echo "   install    : $([[ $INSTALL -eq 1 ]] && echo yes || echo no)    make default: $([[ $MAKE_DEFAULT -eq 1 ]] && echo yes || echo no)"
echo "   This takes about 1-2 hours on the laptop."
if [[ $ASSUME_YES -eq 0 ]]; then
  read -rp "Continue? [Y/n] " a; [[ -z $a || $a == [yY]* ]] || exit 0
fi

info "Installing build tools"
dnf install -y gcc make flex bison bc openssl openssl-devel elfutils-libelf-devel \
  dwarves perl python3 zstd xz curl dracut grubby rsync >/dev/null

# ---------------------------------------------------------------- source
as_user mkdir -p "$WORK"
TARBALL="$WORK/linux-$VER.tar.xz"
MAJOR="${VER%%.*}"
if [[ ! -f $TARBALL ]]; then
  info "Downloading linux-$VER.tar.xz"
  as_user curl -fL --progress-bar -o "$TARBALL.part" "https://cdn.kernel.org/pub/linux/kernel/v$MAJOR.x/linux-$VER.tar.xz"
  as_user mv "$TARBALL.part" "$TARBALL"
fi
info "Checking the download"
want="$(curl -fsSL "https://cdn.kernel.org/pub/linux/kernel/v$MAJOR.x/sha256sums.asc" | awk -v f="linux-$VER.tar.xz" '$2==f{print $1}')"
have="$(sha256sum "$TARBALL" | cut -d' ' -f1)"
[[ -n $want && $want == "$have" ]] || { rm -f "$TARBALL"; die "Checksum mismatch for linux-$VER.tar.xz (deleted, run again)."; }
ok "sha256 ok"

if [[ -d $SRC ]]; then
  info "Removing old source tree $SRC"
  rm -rf "$SRC"
fi
info "Unpacking"
as_user tar -C "$WORK" -xf "$TARBALL"

info "Applying patches"
for p in "$PATCHES"/*.patch; do
  as_user git -C "$SRC" apply --whitespace=nowarn "$p" 2>/dev/null \
    || as_user bash -c "cd '$SRC' && patch -p1 -s --forward < '$p'" \
    || die "$(basename "$p") doesn't apply"
done
ok "$(ls "$PATCHES"/*.patch | wc -l) patches applied"

# ---------------------------------------------------------------- config + build
info "Configuring"
as_user cp "$BASE_CONFIG" "$SRC/.config"
as_user bash -c "cd '$SRC' && ./scripts/kconfig/merge_config.sh -m -O . .config '$PATCHES/config.fragment' >/dev/null"
as_user bash -c "cd '$SRC' && ./scripts/config --set-str LOCALVERSION '$LOCALVER' --disable LOCALVERSION_AUTO \
  --set-str SYSTEM_TRUSTED_KEYS '' --set-str SYSTEM_REVOCATION_KEYS '' --disable MODULE_SIG_FORCE"
as_user make -C "$SRC" -s olddefconfig
got="$(as_user make -C "$SRC" -s kernelrelease)"
[[ $got == "$KVER" ]] || die "Unexpected kernel release '$got'"
for opt in VIDEO_QCOM_CAMSS PHY_QCOM_MIPI_CSI2 VIDEO_OV02C10 VIDEO_HM1092 LEDS_QCOM_FLASH; do
  grep -q "^CONFIG_$opt=[ym]" "$SRC/.config" || die "CONFIG_$opt did not end up enabled"
done

info "Building $KVER with $(nproc) cores"
# -D__u128: some host tools trip over __u128 with GCC 16 headers
as_user make -C "$SRC" -j"$(nproc)" HOSTCFLAGS=-D__u128=__uint128_t Image modules dtbs
ok "Build finished"
[[ $INSTALL -eq 1 ]] || { ok "Built in $SRC (not installed)"; exit 0; }

# ---------------------------------------------------------------- install
COMPAT="$(tr '\0' '\n' < /proc/device-tree/compatible 2>/dev/null || true)"
case "$COMPAT" in
  *asus,zenbook-a14-ux3407qa-lcd*) DTB=x1p42100-asus-zenbook-a14-lcd.dtb ;;
  *asus,zenbook-a14-ux3407qa*)     DTB=x1p42100-asus-zenbook-a14.dtb ;;
  *asus,zenbook-a14-ux3407ra-lcd*) DTB=x1e80100-asus-zenbook-a14-lcd.dtb ;;
  *asus,zenbook-a14-ux3407ra*)     DTB=x1e80100-asus-zenbook-a14.dtb ;;
  *) die "Can't tell which Zenbook A14 this is from /proc/device-tree/compatible" ;;
esac
[[ -f $SRC/arch/arm64/boot/dts/qcom/$DTB ]] || die "missing $DTB in the build"

info "Installing modules"
STAGE="$WORK/modules-staging"
as_user rm -rf "$STAGE"
as_user make -C "$SRC" -s INSTALL_MOD_PATH="$STAGE" INSTALL_MOD_STRIP=1 DEPMOD=/bin/true modules_install
rm -rf "/lib/modules/$KVER"
cp -a "$STAGE/lib/modules/$KVER" "/lib/modules/$KVER"
rm -f "/lib/modules/$KVER/build" "/lib/modules/$KVER/source"
ln -s "$SRC" "/lib/modules/$KVER/build"
chown -R root:root "/lib/modules/$KVER"
depmod -a "$KVER"
as_user rm -rf "$STAGE"

info "Installing kernel, device trees and initramfs"
install -m 0755 "$SRC/arch/arm64/boot/Image" "/boot/vmlinuz-$KVER"
install -m 0644 "$SRC/System.map" "/boot/System.map-$KVER"
install -m 0644 "$SRC/.config" "/boot/config-$KVER"
rm -rf "/boot/dtb-$KVER"
install -d -m 0755 "/boot/dtb-$KVER/qcom"
install -m 0644 "$SRC"/arch/arm64/boot/dts/qcom/*-asus-zenbook-a14*.dtb "/boot/dtb-$KVER/qcom/"
dracut --force --kver "$KVER" "/boot/initramfs-$KVER.img"

info "Adding the boot menu entry"
OPTIONS="$(grubby --info="$(grubby --default-kernel)" 2>/dev/null | sed -n 's/^args="\(.*\)"$/\1/p')"
[[ -n $OPTIONS ]] || OPTIONS="$(sed -e 's/^BOOT_IMAGE=[^ ]* *//' /proc/cmdline)"
install -d -m 0700 /boot/loader/entries
cat > "$BLS_FILE" <<EOF
title Fedora Linux ($KVER) Zenbook A14 camera
version $KVER
linux /vmlinuz-$KVER
initrd /initramfs-$KVER.img
devicetree /dtb-$KVER/qcom/$DTB
options $OPTIONS
grub_users \$grub_users
grub_arg --unrestricted
grub_class fedora
EOF
chmod 0644 "$BLS_FILE"
command -v restorecon >/dev/null && restorecon -R "$BLS_FILE" "/boot/vmlinuz-$KVER" \
  "/boot/initramfs-$KVER.img" "/boot/dtb-$KVER" "/lib/modules/$KVER" >/dev/null || true

if [[ $MAKE_DEFAULT -eq 1 ]]; then
  grubby --set-default "/boot/vmlinuz-$KVER" >/dev/null
  ok "Installed $KVER and made it the default. Reboot to use it."
else
  ok "Installed $KVER. Your default is still $(basename "$(grubby --default-kernel)")."
  echo "   Boot it once with:  sudo grub2-reboot '${MACHINE_ID}-${KVER}' && sudo reboot"
  echo "   Make it default:    sudo grubby --set-default /boot/vmlinuz-$KVER"
fi
echo "   If it doesn't boot, pick a Fedora kernel in the boot menu, then: sudo $0 --remove"
