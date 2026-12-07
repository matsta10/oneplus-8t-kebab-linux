#!/bin/sh
# Fill an armbian/build checkout's userpatches/ for the kebab rootfs.
#   release/make-overlay.sh <armbian-build-dir> <modules-7.2.0-kebab-v8.tgz> [prebuilt-dir]
# prebuilt-dir may hold kebab-dash-rs, tqftpserv-sdx55 and mhi_efs_sync (aarch64).
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
A=$1 MODS=$2 PRE=${3:-}
U=$A/userpatches
mkdir -p "$U/overlay/kebab/firstboot/prebuilt" "$U/overlay/kebab/dash"
cp "$REPO/release/userpatches/customize-image.sh" "$U/"
cp "$MODS" "$U/overlay/"
cp -R "$REPO/firstboot/." "$U/overlay/kebab/firstboot/"
cp "$REPO/dash/kebab-dash-v2.sh" "$U/overlay/kebab/dash/"
cp "$REPO/update.sh" "$U/overlay/kebab/"
[ -n "$PRE" ] && cp "$PRE"/* "$U/overlay/kebab/firstboot/prebuilt/"
echo "userpatches ready in $U"
