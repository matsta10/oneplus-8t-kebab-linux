#!/bin/sh
# Put the DSP and video firmware where the kebab-v8 DTB asks for it:
#   /lib/firmware/qcom/sm8250/OnePlus/kebab/{adsp,cdsp,slpi,venus,a650_zap}.mbn
#
# The blobs come from THIS phone: its own modem_<slot> partition (vfat, mounted
# read only) holds them as split .mdt/.bNN files, which squash.py joins into a
# single .mbn. Nothing is downloaded and no blob ships in this repo.
# a650_zap.mbn is not on the modem partition; Armbian's kebab BSP package
# installs it as qcom/sm8250/OnePlus/a650_zap.mbn and we link to that.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
DST=/lib/firmware/qcom/sm8250/OnePlus/kebab
SUF=$(qbootctl -x 2>/dev/null | tr -d ' \n'); SUF=${SUF:-_a}
MNT=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null; rmdir "$MNT"' EXIT

mkdir -p "$DST"
mount -o ro "/dev/disk/by-partlabel/modem$SUF" "$MNT"
for fw in adsp cdsp slpi venus; do
	if [ -f "$MNT/image/$fw.mdt" ]; then
		python3 "$HERE/bin/squash.py" "$MNT/image/$fw.mdt" "$DST/$fw.mbn"
	else
		echo "WARN: $fw.mdt not found on modem$SUF"
	fi
done
cp "$MNT"/image/*.jsn "$DST/" 2>/dev/null || true

if [ -f "$DST/../a650_zap.mbn" ]; then
	ln -sfn ../a650_zap.mbn "$DST/a650_zap.mbn"
else
	echo "WARN: no qcom/sm8250/OnePlus/a650_zap.mbn (Armbian BSP); the GPU will not start"
fi
ls -l "$DST"
