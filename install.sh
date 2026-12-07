#!/bin/sh
# Install Debian (Armbian's official kebab root filesystem) with the kebab
# kernel (release v8.1 by default) on an unlocked OnePlus 8T, from a Linux or macOS computer.
#
#   ./install.sh [--dry-run] [--dir DIR] [--armbian NAME|latest] [--release TAG]
#   ./install.sh --bootstrap [--dir DIR] [--release TAG]
#
# Part 1 (phone in fastboot mode):
#   downloads into DIR (default ./kebab-install; big files already there are reused)
#     - Armbian's trixie minimal rootfs for oneplus-kebab, with its .sha and .asc
#     - this project's release: boot images, modules, bootstrap bundle, SHA256SUMS
#   checks every checksum (and Armbian's signature if gpg is installed), checks
#   the phone, then flashes the kebab boot image to boot_a and the rootfs to
#   userdata (ERASES the phone), makes slot a active and reboots.
#   --dry-run downloads and checks, but writes nothing to the phone.
# Part 2 (--bootstrap, phone booted, USB cable in):
#   copies the release files to the phone over USB (172.16.42.1) and runs
#   kebab/bootstrap.sh there: new root password, modules, Wi-Fi, firmware, services.
#
# Never written: boot_b, dtbo, vbmeta, recovery, modem, persist, or anything else.
# (--slot b --i-know-slot-b-is-untested writes boot_b instead of boot_a.)
set -eu

REPO=${KEBAB_REPO:-matsta10/oneplus-8t-kebab-linux}
RELEASE=v8.1
# sha256 of each release's SHA256SUMS, so a changed release on GitHub is caught.
pin_release() {
	case $1 in
	v8) echo 917236b9fbde639a85e9f36909f7b02e67fdbe592730a091df10c2000ea34338 ;;
	v8.1) echo 2e0ff6ccf1cc8513deb7a3222a3564510a8a8523d8813dd223b96cc962754be9 ;;
	esac
}
ARMBIAN_BASE=${ARMBIAN_BASE:-https://dl.armbian.com/oneplus-kebab/archive}
ARMBIAN=Armbian_26.11.3_Oneplus-kebab_trixie_current_6.18.65_minimal
# sha256 of that rootfs, checked against Armbian's .sha when this was written.
# Armbian's .asc for it does not verify (see README, "Checks"), so this pin is
# the independent check for the default version.
PIN_ARMBIAN=Armbian_26.11.3_Oneplus-kebab_trixie_current_6.18.65_minimal
PIN_SHA=936ac91c12b72fc7711642c944a183edc60d23adbc56c31bc16756e11243c5c3
# Armbian's image signing key (Igor Pecovnik), as published on keyserver.ubuntu.com.
ARMBIAN_FPR=DF00FAF1C577104B50BF1D0093D6889F9F0E78D5
PHONE=172.16.42.1

die() { echo "ERROR: $*" >&2; exit 1; }
DRY=0 DIR=./kebab-install MODE=flash SLOT=a SLOTB_OK=0
while [ $# -gt 0 ]; do
	case $1 in
	--dir|--armbian|--release|--slot) [ $# -ge 2 ] || die "$1 needs a value (see --help)" ;;
	esac
	case $1 in
	--dry-run) DRY=1 ;;
	--dir) DIR=$2; shift ;;
	--armbian) ARMBIAN=$2; shift ;;
	--release) RELEASE=$2; shift ;;
	--slot) SLOT=$2; shift ;;
	--i-know-slot-b-is-untested) SLOTB_OK=1 ;;
	--bootstrap) MODE=bootstrap ;;
	-h|--help) sed -n 2,21p "$0"; exit 0 ;;
	*) die "unknown option: $1 (see --help)" ;;
	esac
	shift
done
case $SLOT in
a) ;;
b) [ $SLOTB_OK = 1 ] || die "slot b is untested with this boot image; add --i-know-slot-b-is-untested to use it anyway" ;;
*) die "--slot must be a or b" ;;
esac
# Accept the archive's full file name as well as the bare image name.
ARMBIAN=${ARMBIAN%.sha}; ARMBIAN=${ARMBIAN%.asc}; ARMBIAN=${ARMBIAN%.xz}; ARMBIAN=${ARMBIAN%.img}; ARMBIAN=${ARMBIAN%.rootfs}
BUNDLE=kebab-bootstrap-$RELEASE.tar.gz
GH=${KEBAB_RELEASE_URL:-https://github.com/$REPO/releases/download/$RELEASE}   # override for a mirror

step() { printf '\n[%s] %s\n' "$1" "$2"; }
run() { if [ $DRY = 1 ]; then echo "  (dry run) $*"; else echo "  \$ $*"; "$@"; fi; }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
u32() { od -An -tu4 -j"$2" -N4 "$1" | tr -d ' \n'; }
get() {	# get URL FILE: always download (to FILE.part first)
	echo "  get  $2"
	curl -fL --retry 3 --retry-delay 2 -o "$DIR/$2.part" "$1" && mv "$DIR/$2.part" "$DIR/$2" ||
		{ rm -f "$DIR/$2.part"; return 1; }
}
fetch() {	# fetch URL FILE: download unless already present, resuming a partial one
	[ -s "$DIR/$2" ] && { echo "  have $2"; return 0; }
	echo "  get  $2"
	curl -fL --retry 3 --retry-delay 2 -C - -o "$DIR/$2.part" "$1" && mv "$DIR/$2.part" "$DIR/$2"
}
want() { grep " \*\{0,1\}$1\$" "$DIR/SHA256SUMS" | cut -d' ' -f1; }
check_release_file() {	# returns 1 (and deletes the file) on a mismatch
	w=$(want "$1"); [ -n "$w" ] || die "$1 is not listed in SHA256SUMS"
	printf '  %s ... ' "$1"
	if [ "$(sha "$DIR/$1")" = "$w" ]; then echo OK; return 0; fi
	echo "mismatch"; rm -f "$DIR/$1"; return 1
}
command -v curl >/dev/null || die "curl not found"
mkdir -p "$DIR"; DIR=$(cd "$DIR" && pwd)

step 1 "This project's release $RELEASE"
get "$GH/SHA256SUMS" SHA256SUMS || die "cannot download $GH/SHA256SUMS"
pin=$(pin_release "$RELEASE")
if [ -n "$pin" ]; then
	[ "$(sha "$DIR/SHA256SUMS")" = "$pin" ] || die "SHA256SUMS of $RELEASE does not match the value pinned in install.sh"
	echo "  SHA256SUMS matches the value pinned in install.sh"
else
	echo "  WARNING: no pinned checksum for release $RELEASE in this install.sh; trusting GitHub's copy"
fi
BOOT=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(kebab-boot-[^ ]*\.img\)$/\1/p' "$DIR/SHA256SUMS" | grep -v nomodem | head -1)
[ -n "$BOOT" ] || die "SHA256SUMS lists no boot image"
REL=${BOOT#kebab-boot-}; REL=${REL%.img}
MODS=modules-$REL.tgz NOMODEM=kebab-boot-$REL-nomodem.img
# A cached file from another release or a broken download is fetched once more.
for f in "$BOOT" "$NOMODEM" "$MODS" "$BUNDLE"; do
	fetch "$GH/$f" "$f" || die "cannot download $f"
	check_release_file "$f" && continue
	fetch "$GH/$f" "$f" || die "cannot download $f"
	check_release_file "$f" || die "checksum mismatch for $f after a fresh download"
done
head -c 8 "$DIR/$BOOT" | grep -q 'ANDROID!' || die "$BOOT is not an Android boot image"
[ "$(u32 "$DIR/$BOOT" 40)" = 2 ] || die "$BOOT is not a header version 2 boot image"
[ "$(u32 "$DIR/$BOOT" 1648)" != 0 ] || die "$BOOT has no device tree section"

if [ $MODE = bootstrap ]; then
	step 2 "Copy to the phone and run the bootstrap"
	echo "  The phone's USB network address $PHONE comes from Armbian's kebab BSP"
	echo "  (usbgadget-rndis.service; unudhcpd gives this computer 172.16.42.2)."
	echo "  Log in as root. On a fresh install the password is Armbian's default, 1234;"
	echo "  the bootstrap makes you change it before it does anything else."
	R=/root/kebab-install
	if [ $DRY = 1 ]; then
		echo "  (dry run) ssh root@$PHONE mkdir -p $R"
		echo "  (dry run) scp SHA256SUMS $BOOT $MODS $BUNDLE root@$PHONE:$R/"
		echo "  (dry run) ssh -t root@$PHONE 'cd $R && sha256sum -c --ignore-missing SHA256SUMS && tar xzf $BUNDLE && sh kebab/bootstrap.sh $R'"
		exit 0
	fi
	# A reinstalled phone has new host keys, so start every run with an empty known_hosts.
	KH=$(mktemp); CM=/tmp/kebab-ssh-$$
	sshx() { ssh -o UserKnownHostsFile="$KH" -o StrictHostKeyChecking=accept-new -o ControlPath="$CM" \
		-o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 "$@"; }
	scpx() { scp -o UserKnownHostsFile="$KH" -o StrictHostKeyChecking=accept-new -o ControlPath="$CM" \
		-o ConnectTimeout=10 "$@"; }
	sshx -o ControlMaster=yes -o ControlPersist=600 -fN root@$PHONE ||
		die "cannot reach root@$PHONE over USB (see README, 'If it does not boot')"
	trap 'sshx -O exit root@$PHONE 2>/dev/null; rm -f "$KH"' EXIT
	sshx root@$PHONE "mkdir -p $R"
	(cd "$DIR" && scpx SHA256SUMS "$BOOT" "$MODS" "$BUNDLE" root@$PHONE:$R/)
	sshx -t root@$PHONE "cd $R && sha256sum -c --ignore-missing SHA256SUMS && tar xzf $BUNDLE && sh kebab/bootstrap.sh $R"
	exit 0
fi

step 2 "Armbian root filesystem"
if [ "$ARMBIAN" = latest ]; then
	ARMBIAN=$(curl -fsSL "$ARMBIAN_BASE/" | grep -o 'Armbian_[^"<>]*_Oneplus-kebab_trixie_current_[^"<>]*_minimal\.rootfs\.img\.xz' |
		sed 's/\.rootfs\.img\.xz$//' | sort -u | sort -V | tail -1)
	[ -n "$ARMBIAN" ] || die "no trixie minimal rootfs found at $ARMBIAN_BASE"
fi
RFS=$ARMBIAN.rootfs.img.xz
echo "  $RFS"
for f in "$RFS.sha" "$RFS"; do fetch "$ARMBIAN_BASE/$f" "$f" || die "cannot download $f"; done
fetch "$ARMBIAN_BASE/$RFS.asc" "$RFS.asc" || echo "  no .asc signature available"
got=$(sha "$DIR/$RFS")
[ "$got" = "$(cut -d' ' -f1 "$DIR/$RFS.sha")" ] || die "$RFS does not match Armbian's .sha (delete it and run again)"
echo "  sha256 matches Armbian's .sha"
PINNED=0
if [ "$ARMBIAN" = "$PIN_ARMBIAN" ]; then
	[ "$got" = "$PIN_SHA" ] || die "$RFS does not match the sha256 pinned in install.sh"
	PINNED=1; echo "  sha256 matches the value pinned in install.sh"
fi
# Signature: the signer's primary key fingerprint must be Armbian's, read from
# gpg's machine-readable status output.
GPG=nogpg
if ! command -v gpg >/dev/null; then GPG=nogpg
elif [ ! -s "$DIR/$RFS.asc" ]; then GPG=noasc
else
	G=$(mktemp -d); trap 'rm -rf "$G"' EXIT
	if curl -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$ARMBIAN_FPR" | GNUPGHOME=$G gpg -q --import 2>/dev/null; then
		GNUPGHOME=$G gpg --status-fd 1 --verify "$DIR/$RFS.asc" "$DIR/$RFS" 2>/dev/null > "$G/status" || true
		if grep -q '^\[GNUPG:\] GOODSIG ' "$G/status" &&
			awk -v f="$ARMBIAN_FPR" '$2 == "VALIDSIG" && ($3 == f || $NF == f) { ok = 1 } END { exit !ok }' "$G/status"; then
			GPG=good
		else
			GPG=bad
		fi
	else
		GPG=nokey
	fi
fi
case $GPG in
good) echo "  Armbian's signature: good (key $ARMBIAN_FPR)" ;;
nogpg) echo "  signature NOT checked: gpg is not installed" ;;
noasc) echo "  signature NOT checked: no .asc file" ;;
nokey) echo "  signature NOT checked: could not fetch Armbian's key from keyserver.ubuntu.com" ;;
bad) echo "  WARNING: Armbian's .asc signature does NOT verify for this file." ;;
esac
if [ $GPG != good ]; then
	if [ $PINNED = 1 ]; then
		echo "  For $PIN_ARMBIAN the sha256 pin above is the check that counts (its .asc is known not to verify)."
	elif [ $DRY = 1 ]; then
		echo "  (dry run) the real run will ask you to type YES to use this unverified image"
	else
		printf '  This image has no pinned checksum and no good signature. Type YES to use it anyway: '
		read -r a || a=; [ "$a" = YES ] || die "stopped"
	fi
fi

step 3 "Unpack the root filesystem"
IMG=$DIR/${RFS%.xz}
ext4() { [ "$(od -An -tx1 -j1080 -N2 "$1" | tr -d ' \n')" = 53ef ]; }
if [ -s "$IMG" ] && [ -s "$IMG.ok" ] && [ "$(cat "$IMG.ok")" = "$got" ] && ext4 "$IMG"; then
	echo "  have ${RFS%.xz} (unpacked from the checked .xz)"
	IMGSZ=$(wc -c < "$IMG" | tr -d ' ')
elif [ $DRY = 1 ]; then
	echo "  (dry run) xz -dc $RFS > ${RFS%.xz}   (not unpacked in a dry run)"
	IMGSZ=$(xz --robot -l "$DIR/$RFS" 2>/dev/null | awk '$1 == "totals" { print $5 }')
else
	command -v xz >/dev/null || die "xz not found"
	rm -f "$IMG" "$IMG.ok"
	xz -dc "$DIR/$RFS" > "$IMG.tmp" || { rm -f "$IMG.tmp"; die "unpacking $RFS failed"; }
	ext4 "$IMG.tmp" || { rm -f "$IMG.tmp"; die "unpacked file is not an ext4 filesystem"; }
	mv "$IMG.tmp" "$IMG" && echo "$got" > "$IMG.ok"
	IMGSZ=$(wc -c < "$IMG" | tr -d ' ')
fi
BOOTSZ=$(wc -c < "$DIR/$BOOT" | tr -d ' ')
echo "  boot image $BOOTSZ bytes, root filesystem ${IMGSZ:-?} bytes"

step 4 "Phone"
# Every fastboot command goes to the one phone found here, by serial number.
SER=''
fb() { fastboot -s "$SER" "$@"; }
var() { fb getvar "$1" 2>&1 | tr -d '\r' | sed -n "s/^\(([a-z]*) \)\{0,1\}$1: *//p" | head -1; }
num() {	# hex or decimal size -> decimal, empty if malformed
	case $1 in
	0x*|0X*) case ${1#0[xX]} in *[!0-9a-fA-F]*|'') ;; *) printf '%d' "$1" ;; esac ;;
	*[!0-9]*|'') ;;
	*) echo "$1" ;;
	esac
}
PHONE_OK=0
if [ $DRY = 1 ] && ! command -v fastboot >/dev/null; then
	echo "  fastboot not installed; dry run continues without device checks"; CUR=$SLOT
else
	command -v fastboot >/dev/null || die "fastboot not found (Android platform-tools)"
	n=$(fastboot devices | awk '$2 == "fastboot"' | wc -l | tr -d ' ')
	if [ "$n" = 0 ] && [ $DRY = 1 ]; then
		echo "  no phone in fastboot; dry run continues without device checks"; CUR=$SLOT
	else
		[ "$n" = 1 ] || die "expected exactly one device in fastboot mode, found $n"
		SER=$(fastboot devices | awk '$2 == "fastboot" { print $1 }')
		product=$(var product); unlocked=$(var unlocked); slots=$(var slot-count)
		bootsz=$(num "$(var "partition-size:boot_$SLOT")"); udsz=$(num "$(var partition-size:userdata)")
		CUR=$(var current-slot); CUR=${CUR#_}
		echo "  product=$product unlocked=$unlocked slot-count=$slots current-slot=$CUR"
		echo "  boot_$SLOT=${bootsz:-?} bytes, userdata=${udsz:-?} bytes"
		[ "$product" = kona ] || die "product is '$product'; a OnePlus 8T reports 'kona'"
		[ "$unlocked" = yes ] || die "bootloader is locked: unlock it first (see README)"
		[ "$slots" = 2 ] || die "expected an A/B device"
		[ "$bootsz" = 100663296 ] || die "boot_$SLOT is ${bootsz:-unknown} bytes, expected 100663296 (96 MiB) on the 8T"
		[ -n "$udsz" ] || die "could not read the userdata partition size"
		case $CUR in a|b) ;; *) die "could not read current-slot ($CUR)" ;; esac
		[ "$BOOTSZ" -le "$bootsz" ] || die "boot image ($BOOTSZ bytes) does not fit boot_$SLOT"
		[ -n "$IMGSZ" ] && [ "$IMGSZ" -le "$udsz" ] || die "root filesystem (${IMGSZ:-unknown} bytes) does not fit userdata ($udsz)"
		PHONE_OK=1
	fi
fi
if [ "$CUR" != "$SLOT" ]; then
	echo "  NOTE: the phone currently runs from slot $CUR; this makes slot $SLOT active, which also"
	echo "  switches to that slot's copy of the bootloader firmware. Only slot a has been tested."
fi
echo "  This script cannot check the model: fastboot only reports the platform (kona),"
echo "  which the OnePlus 8 and 8 Pro share. Only go on if this phone is a OnePlus 8T."
printf '  Model number from the box or Settings > About (KB2001/KB2003/KB2005/KB2007): '
read -r model || model=
case $model in KB2001|KB2003|KB2005|KB2007) ;; *) die "this release is for the OnePlus 8T (KB200x) only" ;; esac

step 5 "Plan"
cat <<EOF
  fastboot flash boot_$SLOT   $BOOT
  fastboot flash userdata ${RFS%.xz} (ERASES all data on the phone)
  fastboot set_active $SLOT
  fastboot reboot
EOF
if [ $DRY = 0 ]; then
	[ $PHONE_OK = 1 ] || die "phone checks did not run"
	printf 'This erases everything on the %s (OnePlus 8T) and replaces Android with Linux.\nType ERASE to continue: ' "$model"
	read -r a || a=; [ "$a" = ERASE ] || die "stopped, nothing was written"
fi

step 6 "Flash"
if [ $DRY = 1 ]; then
	for c in "flash boot_$SLOT $DIR/$BOOT" "flash userdata $IMG" "set_active $SLOT" reboot; do
		echo "  (dry run) fastboot -s <serial> $c"
	done
else
	run fb flash "boot_$SLOT" "$DIR/$BOOT"
	echo "  The root filesystem is about 5 GB; fastboot sends it in chunks. Do not unplug."
	run fb flash userdata "$IMG"
	run fb set_active "$SLOT"
	run fb reboot
fi

step 7 "Next"
cat <<EOF
  The first boot takes a minute or two. Leave the cable in; the phone appears as
  a USB network adapter and Armbian's first-run service grows the filesystem.
  The screen can stay on the boot logo until the bootstrap has installed the modules.
  Then run:
    ./install.sh --bootstrap --dir "$DIR"
  If nothing answers at $PHONE after 5 minutes, see README "If it does not boot".
EOF
