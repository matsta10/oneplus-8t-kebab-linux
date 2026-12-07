#!/bin/sh
# Install Debian (Armbian's official kebab root filesystem) with the kebab-v8
# kernel on an unlocked OnePlus 8T, from a Linux or macOS computer.
#
#   ./install.sh [--dry-run] [--dir DIR] [--armbian NAME|latest] [--release TAG] [--slot a|b]
#   ./install.sh --bootstrap [--dir DIR] [--release TAG]
#
# Part 1 (phone in fastboot mode):
#   downloads into DIR (default ./kebab-install, files already there are reused)
#     - Armbian's trixie minimal rootfs for oneplus-kebab, with its .sha and .asc
#     - this project's release: kebab-boot image, modules, bootstrap bundle, SHA256SUMS
#   checks every checksum (and Armbian's signature if gpg is installed), checks
#   the phone, then flashes the kebab-v8 boot image to boot_a and the rootfs to
#   userdata (ERASES the phone), makes slot a active and reboots.
# Part 2 (--bootstrap, phone booted, USB cable in):
#   copies the release files to the phone over USB (172.16.42.1) and runs
#   kebab/bootstrap.sh there: new root password, modules, Wi-Fi, firmware, services.
#
# Never written: boot_b, dtbo, vbmeta, recovery, modem, persist, or anything else.
set -eu

REPO=${KEBAB_REPO:-matsta10/oneplus-8t-kebab-linux}
RELEASE=v8
ARMBIAN_BASE=${ARMBIAN_BASE:-https://dl.armbian.com/oneplus-kebab/archive}
ARMBIAN=Armbian_26.11.3_Oneplus-kebab_trixie_current_6.18.65_minimal
# sha256 of that rootfs, checked against Armbian's .sha when this was written.
# Armbian's .asc for it does not verify (see README, "Checks"), so this pin
# is the independent check for the default version.
PIN_ARMBIAN=Armbian_26.11.3_Oneplus-kebab_trixie_current_6.18.65_minimal
PIN_SHA=936ac91c12b72fc7711642c944a183edc60d23adbc56c31bc16756e11243c5c3
# Armbian's image signing key (Igor Pecovnik), as published on keyserver.ubuntu.com.
ARMBIAN_FPR=DF00FAF1C577104B50BF1D0093D6889F9F0E78D5
PHONE=172.16.42.1

DRY=0 DIR=./kebab-install MODE=flash SLOT_ARG=
while [ $# -gt 0 ]; do
	case $1 in
	--dry-run) DRY=1 ;;
	--dir) DIR=$2; shift ;;
	--armbian) ARMBIAN=$2; shift ;;
	--release) RELEASE=$2; shift ;;
	--slot) SLOT_ARG=$2; shift ;;
	--bootstrap) MODE=bootstrap ;;
	-h|--help) sed -n 2,22p "$0"; exit 0 ;;
	*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done
BUNDLE=kebab-bootstrap-$RELEASE.tar.gz
GH=https://github.com/$REPO/releases/download/$RELEASE

die() { echo "ERROR: $*" >&2; exit 1; }
step() { printf '\n[%s] %s\n' "$1" "$2"; }
run() { if [ $DRY = 1 ]; then echo "  (dry run) $*"; else echo "  \$ $*"; "$@"; fi; }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
fetch() {	# fetch URL FILE: download unless already present
	[ -s "$DIR/$2" ] && { echo "  have $2"; return 0; }
	echo "  get  $2"
	curl -fL --retry 3 -C - -o "$DIR/$2.part" "$1" && mv "$DIR/$2.part" "$DIR/$2"
}
want() { grep " \*\{0,1\}$1\$" "$DIR/SHA256SUMS" | cut -d' ' -f1; }
check_release_file() {
	w=$(want "$1"); [ -n "$w" ] || die "$1 is not listed in SHA256SUMS"
	printf '  %s ... ' "$1"; [ "$(sha "$DIR/$1")" = "$w" ] || die "checksum mismatch for $1 (delete it and run again)"; echo OK
}
command -v curl >/dev/null || die "curl not found"
mkdir -p "$DIR"; DIR=$(cd "$DIR" && pwd)

step 1 "This project's release $RELEASE"
fetch "$GH/SHA256SUMS" SHA256SUMS || die "cannot download $GH/SHA256SUMS"
BOOT=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(kebab-boot-[^ ]*\.img\)$/\1/p' "$DIR/SHA256SUMS" | grep -v nomodem | head -1)
MODS=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(modules-[^ ]*\.tgz\)$/\1/p' "$DIR/SHA256SUMS" | head -1)
[ -n "$BOOT" ] && [ -n "$MODS" ] || die "SHA256SUMS lists no boot image or modules"
for f in "$BOOT" "$MODS" "$BUNDLE"; do fetch "$GH/$f" "$f" || die "cannot download $f"; check_release_file "$f"; done
head -c 8 "$DIR/$BOOT" | grep -q 'ANDROID!' || die "$BOOT is not an Android boot image"

if [ $MODE = bootstrap ]; then
	step 2 "Copy to the phone and run the bootstrap"
	echo "  The phone's USB network address $PHONE comes from Armbian's kebab BSP"
	echo "  (usbgadget-rndis.service; unudhcpd gives this computer 172.16.42.2)."
	echo "  Log in as root. On a fresh install the password is Armbian's default, 1234;"
	echo "  the bootstrap makes you change it before it does anything else."
	CM=/tmp/kebab-ssh-$$
	O="-o UserKnownHostsFile=$DIR/known_hosts -o StrictHostKeyChecking=accept-new -o ControlPath=$CM"
	R=/root/kebab-install
	if [ $DRY = 1 ]; then
		echo "  (dry run) ssh root@$PHONE mkdir -p $R"
		echo "  (dry run) scp SHA256SUMS $BOOT $MODS $BUNDLE root@$PHONE:$R/"
		echo "  (dry run) ssh -t root@$PHONE 'cd $R && sha256sum -c --ignore-missing SHA256SUMS && tar xzf $BUNDLE && sh kebab/bootstrap.sh $R'"
		exit 0
	fi
	# shellcheck disable=SC2086
	ssh $O -o ControlMaster=yes -o ControlPersist=600 -fN root@$PHONE || die "cannot reach root@$PHONE over USB"
	trap 'ssh $O -O exit root@$PHONE 2>/dev/null' EXIT
	ssh $O root@$PHONE "mkdir -p $R"
	(cd "$DIR" && scp $O SHA256SUMS "$BOOT" "$MODS" "$BUNDLE" root@$PHONE:$R/)
	ssh $O -t root@$PHONE "cd $R && sha256sum -c --ignore-missing SHA256SUMS && tar xzf $BUNDLE && sh kebab/bootstrap.sh $R"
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
GPG=none
if command -v gpg >/dev/null && [ -s "$DIR/$RFS.asc" ]; then
	G=$(mktemp -d); trap 'rm -rf "$G"' EXIT
	if curl -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$ARMBIAN_FPR" | GNUPGHOME=$G gpg -q --import 2>/dev/null &&
		GNUPGHOME=$G gpg --list-keys --with-colons 2>/dev/null | grep -q "^fpr:*$ARMBIAN_FPR:"; then
		if GNUPGHOME=$G gpg --verify "$DIR/$RFS.asc" "$DIR/$RFS" 2>/dev/null; then GPG=good; else GPG=bad; fi
	else
		GPG=nokey
	fi
fi
case $GPG in
good) echo "  Armbian's signature: good" ;;
none) echo "  gpg not installed (or no .asc): signature not checked" ;;
nokey) echo "  could not fetch Armbian's signing key: signature not checked" ;;
bad)
	echo "  WARNING: Armbian's .asc signature does NOT verify for this file."
	if [ $PINNED = 1 ]; then
		echo "  This is known for $PIN_ARMBIAN; the sha256 pin above is the check that counts."
	else
		[ $DRY = 1 ] || { printf '  Type YES to use it anyway: '; read -r a; [ "$a" = YES ] || die "stopped"; }
	fi ;;
esac

step 3 "Phone"
command -v fastboot >/dev/null || die "fastboot not found (Android platform-tools)"
command -v xz >/dev/null || die "xz not found"
n=$(fastboot devices | grep -c fastboot || true)
var() { fastboot getvar "$1" 2>&1 | sed -n "s/^$1: *//p" | head -1 | tr -d '\r'; }
if [ "$n" = 0 ] && [ $DRY = 1 ]; then
	echo "  no phone in fastboot; dry run continues without device checks"
	CUR=a
else
	[ "$n" = 1 ] || die "expected exactly one device in fastboot mode, found $n"
	product=$(var product); unlocked=$(var unlocked); slots=$(var slot-count)
	bootsz=$(var partition-size:boot_a); udsz=$(var partition-size:userdata)
	CUR=$(var current-slot); CUR=${CUR#_}
	echo "  product=$product unlocked=$unlocked slot-count=$slots current-slot=$CUR boot_a=$bootsz"
	[ "$product" = kona ] || die "product is '$product'; a OnePlus 8T reports 'kona'"
	[ "$unlocked" = yes ] || die "bootloader is locked: unlock it first (see README)"
	[ "$slots" = 2 ] || die "expected an A/B device"
	[ "$bootsz" = 0x6000000 ] || die "boot_a is $bootsz, expected 0x6000000 (96 MiB) on the 8T"
	[ -n "$udsz" ] || die "no userdata partition reported"
	case $CUR in a|b) ;; *) die "could not read current-slot ($CUR)" ;; esac
fi
SLOT=${SLOT_ARG:-a}
case $SLOT in a|b) ;; *) die "--slot must be a or b" ;; esac
if [ "$CUR" != "$SLOT" ] && [ -z "$SLOT_ARG" ]; then
	cat <<EOF
  Your phone currently runs from slot $CUR. This setup has only been tested on slot a.
  Making a different slot active also switches to that slot's copy of the
  bootloader firmware, which can be an older OxygenOS build. Choose explicitly:
    ./install.sh --slot a    (the tested slot)
    ./install.sh --slot $CUR    (stay on the current slot; untested)
EOF
	die "slot not chosen"
fi
echo "  fastboot only reports the platform (kona), so it cannot confirm the exact model."
printf '  Model number from the box or Settings > About (KB2001/KB2003/KB2005/KB2007): '
read -r model
case $model in KB2001|KB2003|KB2005|KB2007) ;; *) die "this release is for the OnePlus 8T (KB200x) only" ;; esac

step 4 "Plan"
cat <<EOF
  fastboot flash boot_$SLOT   $BOOT
  fastboot flash userdata $RFS (unpacked; ERASES all data on the phone)
  fastboot set_active $SLOT
  fastboot reboot
EOF
[ $DRY = 1 ] || { printf 'This erases everything on the phone and replaces Android with Linux.\nType ERASE to continue: '; read -r a; [ "$a" = ERASE ] || die "stopped, nothing was written"; }

step 5 "Unpack the root filesystem"
IMG=$DIR/${RFS%.xz}
if [ -s "$IMG" ]; then echo "  have ${RFS%.xz}"
elif [ $DRY = 1 ]; then echo "  (dry run) xz -dk $RFS"
else xz -dk "$DIR/$RFS"; fi

step 6 "Flash"
run fastboot flash "boot_$SLOT" "$DIR/$BOOT"
echo "  The root filesystem is about 5 GB; fastboot sends it in chunks. Do not unplug."
run fastboot flash userdata "$IMG"
run fastboot set_active "$SLOT"
run fastboot reboot

step 7 "Next"
cat <<EOF
  The first boot takes a minute or two. Leave the cable in; the phone appears as
  a USB network adapter and Armbian's first-run service grows the filesystem.
  The screen can stay on the boot logo until the bootstrap has installed the modules.
  Then run:
    ./install.sh --bootstrap --dir "$DIR"
  If nothing answers at $PHONE after 5 minutes, see README "If it does not boot".
EOF
