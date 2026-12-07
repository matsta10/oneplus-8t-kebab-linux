#!/bin/sh
# Build the kebab boot image (Android boot header v2) from a kernel build.
#
#   [NOMODEM=1] kernel/build-bootimg.sh <Image.gz> <sm8250-oneplus-kebab.dtb> <minisw.cpio.gz> [out.img]
#
# The DTB gets two root properties and an "overlay sink" so the phone's stock
# dtbo (OnePlus overlays, applied by ABL) lands in a disabled subtree instead of
# failing or corrupting the mainline tree. Recipe from the OnePlus 8 Pro port
# (inumineq/omamobile-instantnoodlep, derekross/omamobile#808).
#
# Needs: dtc, fdtput, fdtget (device-tree-compiler), mkbootimg (Debian package
# "mkbootimg", or set MKBOOTIMG to the path of an executable mkbootimg.py).
set -eu
KIMG=$1 BASE_DTB=$2 RAMDISK=$3 OUT=${4:-kebab-boot.img}
HERE=$(cd "$(dirname "$0")" && pwd)
LABELS=$HERE/sink-labels.txt
SINK=/oplus-sink
MKBOOTIMG=${MKBOOTIMG:-mkbootimg}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
DTB=$T/kebab.dtb

ksz=$(wc -c < "$KIMG")
[ "$ksz" -lt $((48 * 1024 * 1024)) ] || { echo "kernel is $ksz bytes, over 48 MB" >&2; exit 1; }

cp "$BASE_DTB" "$DTB"
if fdtget -l "$DTB" / | grep -qx -e __symbols__ -e "${SINK#/}"; then
	echo "input DTB already has __symbols__ or $SINK" >&2; exit 1
fi
# Values from the stock 19805 (kebab) base DTB; ABL matches the dtbo entry on them.
fdtput -t x "$DTB" / oplus,dtsi_no 4d5d
fdtput -t x "$DTB" / oplus,pcb_range 0 38
fdtput -c "$DTB" "$SINK" /__symbols__
fdtput -t s "$DTB" "$SINK" status disabled
ph=$(dtc -q -I dtb -O dts "$DTB" | sed -n 's/.*phandle = <\(0x[0-9a-f]*\)>.*/\1/p' | sort -u |
	while read -r x; do printf '%d\n' "$x"; done | sort -n | tail -1)
while read -r l; do
	ph=$((ph + 1))
	fdtput -c "$DTB" "$SINK/$l"
	fdtput -t s "$DTB" "$SINK/$l" status disabled
	fdtput -t u "$DTB" "$SINK/$l" phandle "$ph"
	fdtput -t s "$DTB" /__symbols__ "$l" "$SINK/$l"
done < "$LABELS"

# NOMODEM=1: same image with the SDX55's PCIe controller and PHY disabled, for
# fastboot boot if a phone freezes with the modem link on.
if [ "${NOMODEM:-0}" = 1 ]; then
	fdtput -t s "$DTB" /soc@0/pcie@1c10000 status disabled
	fdtput -t s "$DTB" /soc@0/phy@1c16000 status disabled
fi

# No root= on purpose: the minisw ramdisk finds the "userdata" partition by
# name and switch_roots into it.
"$MKBOOTIMG" --header_version 2 --pagesize 4096 --base 0 \
	--kernel_offset 0x8000 --ramdisk_offset 0x1000000 --dtb_offset 0x1f00000 \
	--tags_offset 0x100 --kernel "$KIMG" --dtb "$DTB" --ramdisk "$RAMDISK" \
	--cmdline "console=tty0 loglevel=4 clk_ignore_unused pd_ignore_unused panic=0" \
	-o "$OUT"
cp "$DTB" "${OUT%.img}.dtb"
sha256sum "$OUT" 2>/dev/null || shasum -a 256 "$OUT"
