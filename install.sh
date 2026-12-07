#!/bin/sh
# Install mainline Linux on an unlocked OnePlus 8T (kebab) from a Linux or macOS host.
#
#   ./install.sh [--dry-run] [--dir DIR] [--boot FILE] [--rootfs FILE]
#
# Put the release files in DIR (default: the current directory):
#   kebab-boot-7.2.0-kebab-v8.img
#   kebab-rootfs-trixie.img.xz   (or the decompressed .img)
#   SHA256SUMS
# Then put the phone in fastboot mode (volume up + volume down + power) and plug it in.
#
# What it writes: boot_a, boot_b (same image in both slots) and userdata (the
# Linux root filesystem; this ERASES the phone's data). It never touches dtbo,
# vbmeta, recovery, modem, persist or any other partition.
set -eu

DRY=0 DIR=. BOOT= ROOTFS=
while [ $# -gt 0 ]; do
	case $1 in
	--dry-run) DRY=1 ;;
	--dir) DIR=$2; shift ;;
	--boot) BOOT=$2; shift ;;
	--rootfs) ROOTFS=$2; shift ;;
	-h|--help) sed -n 2,14p "$0"; exit 0 ;;
	*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done
BOOT=${BOOT:-$DIR/kebab-boot-7.2.0-kebab-v8.img}
if [ -z "$ROOTFS" ]; then
	ROOTFS=$DIR/kebab-rootfs-trixie.img.xz
	[ -f "$ROOTFS" ] || ROOTFS=$DIR/kebab-rootfs-trixie.img
fi
SUMS=$DIR/SHA256SUMS

die() { echo "ERROR: $*" >&2; exit 1; }
step() { printf '\n[%s] %s\n' "$1" "$2"; }
run() {
	if [ $DRY = 1 ]; then echo "  (dry run) $*"; else echo "  \$ $*"; "$@"; fi
}
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
var() { fastboot getvar "$1" 2>&1 | sed -n "s/^$1: *//p" | head -1 | tr -d '\r'; }
confirm() {	# confirm "question" "word to type"
	printf '%s\nType %s to continue: ' "$1" "$2"
	read -r ans
	[ "$ans" = "$2" ] || die "stopped, nothing was written"
}

step 1 "Host tools"
command -v fastboot >/dev/null || die "fastboot not found (Android platform-tools)"
fastboot --version 2>/dev/null | head -1
case $ROOTFS in *.xz) command -v xz >/dev/null || die "xz not found" ;; esac

step 2 "Checksums"
[ -f "$SUMS" ] || die "missing $SUMS"
for f in "$BOOT" "$ROOTFS"; do
	[ -f "$f" ] || die "missing $f"
	want=$(grep " \*\{0,1\}$(basename "$f")\$" "$SUMS" | cut -d' ' -f1)
	[ -n "$want" ] || die "$(basename "$f") is not listed in SHA256SUMS"
	printf '  %s ... ' "$(basename "$f")"
	[ "$(sha "$f")" = "$want" ] || die "checksum mismatch for $f (re-download it)"
	echo OK
done
head -c 8 "$BOOT" | grep -q 'ANDROID!' || die "$BOOT is not an Android boot image"

step 3 "Phone"
n=$(fastboot devices | grep -c fastboot || true)
if [ "$n" = 0 ] && [ $DRY = 1 ]; then
	echo "  no phone in fastboot; dry run continues without device checks"
	SLOT=a
else
	[ "$n" = 1 ] || die "expected exactly one device in fastboot mode, found $n"
	product=$(var product); unlocked=$(var unlocked); slots=$(var slot-count)
	bootsz=$(var partition-size:boot_a); udsz=$(var partition-size:userdata)
	SLOT=$(var current-slot); SLOT=${SLOT#_}
	echo "  product=$product unlocked=$unlocked slot-count=$slots current-slot=$SLOT boot_a=$bootsz"
	[ "$product" = kona ] || die "product is '$product', an OnePlus 8T reports 'kona'"
	[ "$unlocked" = yes ] || die "bootloader is locked: unlock it first (see README)"
	[ "$slots" = 2 ] || die "expected an A/B device"
	[ "$bootsz" = 0x6000000 ] || die "boot_a is $bootsz, expected 0x6000000 (96 MiB) on the 8T"
	[ -n "$udsz" ] || die "no userdata partition reported"
	case $SLOT in a|b) ;; *) die "could not read current-slot ($SLOT)" ;; esac
fi
echo "  fastboot only reports the platform (kona), so it cannot confirm the exact model."
printf '  Model number from the box or Settings > About (KB2001/KB2003/KB2005/KB2007): '
read -r model
case $model in KB2001|KB2003|KB2005|KB2007) ;; *) die "this release is for the OnePlus 8T (KB200x) only" ;; esac

step 4 "Plan"
cat <<EOF
  fastboot flash boot_a   $(basename "$BOOT")
  fastboot flash boot_b   $(basename "$BOOT")     (same kernel in both slots, so a
                          fallback to the other slot still boots Linux, not Android recovery)
  fastboot flash userdata $(basename "$ROOTFS")   (ERASES all data on the phone)
  fastboot set_active $SLOT                       (stay on the current slot)
  fastboot reboot
EOF
[ $DRY = 1 ] || confirm "This erases everything on the phone and replaces Android with Linux." ERASE

IMG=$ROOTFS
case $ROOTFS in *.xz)
	step 5 "Decompress root filesystem"
	IMG=${TMPDIR:-/tmp}/kebab-rootfs.$$.img
	trap 'rm -f "$IMG"' EXIT
	if [ $DRY = 1 ]; then echo "  (dry run) xz -dc $ROOTFS > $IMG"; else xz -dc "$ROOTFS" > "$IMG"; fi ;;
esac

step 6 "Flash"
run fastboot flash boot_a "$BOOT"
run fastboot flash boot_b "$BOOT"
echo "  The root filesystem is several GB; fastboot sends it in chunks. Do not unplug."
run fastboot flash userdata "$IMG"
run fastboot set_active "$SLOT"
run fastboot reboot

step 7 "Next"
cat <<'EOF'
  First boot takes a minute or two (the filesystem grows to fill userdata).
  Keep the USB cable in: the phone shows up as a USB network device.
    ssh root@172.16.42.1        password: 1234 (you must change it at once)
    kebab-firstboot             sets your password, Wi-Fi, firmware and services
  If the screen stays on the bootloader warning for more than 5 minutes, hold
  power + volume up to force a restart. See README "If it does not boot".
EOF
