#!/bin/sh
# Put the GPU and DSP firmware where the kebab-v8 DTB asks for it:
#   /lib/firmware/qcom/sm8250/OnePlus/kebab/{a650_zap,adsp,cdsp,slpi}.mbn
# (venus.mbn is already there: Armbian's BSP package installs it.)
#
# The blobs come from THIS phone: its own modem_<slot> partition (vfat, mounted
# read only) holds them as split .mdt/.bNN files, which squash.py joins into a
# single .mbn. Nothing is downloaded and no blob ships in this repo.
# a650_zap.mbn is not on the modem partition; Armbian's kebab BSP package
# installs it as qcom/sm8250/OnePlus/a650_zap.mbn and we link to that.
# Armbian's adsp/cdsp copies in OnePlus/ are left alone: the v8 DTB looks in
# OnePlus/kebab/, and Armbian ships no slpi.mbn at all.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
DST=/lib/firmware/qcom/sm8250/OnePlus/kebab
SUF=$(qbootctl -x 2>/dev/null | tr -d ' \n'); SUF=${SUF:-_a}
MNT=$(mktemp -d)
trap 'umount "$MNT" 2>/dev/null; rmdir "$MNT"' EXIT

mkdir -p "$DST"
# GPU first: needs no tools, only the file Armbian ships.
if [ -f "$DST/../a650_zap.mbn" ]; then
	ln -sfn ../a650_zap.mbn "$DST/a650_zap.mbn"
else
	echo "WARN: no qcom/sm8250/OnePlus/a650_zap.mbn (Armbian BSP); the GPU will not start"
fi
command -v python3 >/dev/null || { echo "WARN: python3 missing, DSP firmware skipped"; exit 0; }
# Everything below is optional (audio/sensor DSPs): warn, never fail.
mount -o ro "/dev/disk/by-partlabel/modem$SUF" "$MNT" ||
	{ echo "WARN: cannot mount modem$SUF read only; DSP firmware skipped"; exit 0; }
for fw in adsp cdsp slpi; do
	if [ -f "$MNT/image/$fw.mdt" ]; then
		python3 "$HERE/bin/squash.py" "$MNT/image/$fw.mdt" "$DST/$fw.mbn.tmp" &&
			mv "$DST/$fw.mbn.tmp" "$DST/$fw.mbn" ||
			{ rm -f "$DST/$fw.mbn.tmp"; echo "WARN: could not rebuild $fw.mbn"; }
	else
		echo "WARN: $fw.mdt not found on modem$SUF"
	fi
done
cp "$MNT"/image/*.jsn "$DST/" 2>/dev/null || true

ls -l "$DST"
