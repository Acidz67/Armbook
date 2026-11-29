#!/usr/bin/env bash
# Remove everything install-firmware.sh added, then rebuild the initramfs.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$HERE/lib/common.sh"
need_root "$@"

[[ -f $ZB_MANIFEST ]] || die "Nothing to remove (no $ZB_MANIFEST)."
while read -r f; do
  [[ -n $f ]] || continue
  rm -f -- "$f" && ok "removed $f"
done < "$ZB_MANIFEST"
rm -f "$ZB_MANIFEST"
info "Rebuilding the initramfs"
dracut -f --regenerate-all
ok "Done. Reboot to go back to the stock setup."
