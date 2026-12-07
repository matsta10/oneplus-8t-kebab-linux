#!/bin/sh
# Kernel install/update, run ON the phone as root (installed as kebab-update):
#
#   kebab-update [--dry-run] [--force] [--from DIR] [TAG]
#
#   TAG          release to fetch from GitHub (default: the latest release)
#   --from DIR   use DIR/SHA256SUMS, DIR/kebab-boot-*.img and DIR/modules-*.tgz
#                instead of downloading (bootstrap.sh uses this)
#
# 1. checks the sha256 of the boot image and the modules tarball;
# 2. installs the modules under /usr/lib/modules (never "tar -C /": /lib is a
#    symlink on this merged-usr system and replacing it breaks every program);
# 3. if the current slot's boot partition (boot_a normally) does not already
#    hold this image: saves a copy of it to /var/lib/kebab/boot-backup/, writes
#    the new image with dd, reads it back and re-arms the slot with qbootctl.
# The other slot is never written. It does not reboot.
set -eu
REPO=${KEBAB_REPO:-matsta10/oneplus-8t-kebab-linux}
DRY=0 FORCE=0 TAG='' FROM=''
while [ $# -gt 0 ]; do
	case $1 in
	--dry-run) DRY=1 ;;
	--force) FORCE=1 ;;
	--from) FROM=$(cd "$2" && pwd); shift ;;
	-h|--help) sed -n 2,17p "$0"; exit 0 ;;
	*) TAG=$1 ;;
	esac
	shift
done
die() { echo "ERROR: $*" >&2; exit 1; }
run() { if [ $DRY = 1 ]; then echo "(dry run) $*"; else echo "\$ $*"; "$@"; fi; }
[ "$(id -u)" = 0 ] || die "run as root"
for c in sha256sum qbootctl depmod dd blockdev od; do command -v $c >/dev/null || die "$c missing"; done

SUF=$(qbootctl -x | tr -d ' \n')                 # _a or _b
case $SUF in _a|_b) ;; *) die "cannot read current slot" ;; esac
CUR=/dev/disk/by-partlabel/boot$SUF
[ -b "$CUR" ] || die "no $CUR"

if [ -n "$FROM" ]; then
	W=$FROM
	[ -f "$W/SHA256SUMS" ] || die "no SHA256SUMS in $W"
else
	command -v curl >/dev/null || die "curl missing"
	if [ -z "$TAG" ]; then
		TAG=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" |
			sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
		[ -n "$TAG" ] || die "could not find the latest release of $REPO"
	fi
	URL=https://github.com/$REPO/releases/download/$TAG
	W=$(mktemp -d /var/tmp/kebab-update.XXXXXX); trap 'rm -rf "$W"' EXIT
	echo "release $TAG from $REPO"
	dl() { curl -fL --retry 3 --retry-delay 2 -o "$W/$1.part" "$URL/$1" && mv "$W/$1.part" "$W/$1" ||
		{ rm -f "$W/$1.part"; die "cannot download $1 from release $TAG"; }; }
	dl SHA256SUMS
fi
cd "$W"
BOOT=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(kebab-boot-[^ ]*\.img\)$/\1/p' SHA256SUMS | grep -v nomodem | head -1)
[ -n "$BOOT" ] || die "SHA256SUMS lists no kebab-boot-*.img"
# The modules must come from the same build as the boot image.
REL=${BOOT#kebab-boot-}; REL=${REL%.img}
MODS=modules-$REL.tgz
grep -q " \*\{0,1\}$MODS\$" SHA256SUMS || die "SHA256SUMS lists $BOOT but not $MODS"
echo "boot image: $BOOT   modules: $MODS   kernel release: $REL"
[ -n "$FROM" ] || for f in "$BOOT" "$MODS"; do dl "$f"; done
grep -E " \*?($BOOT|$MODS)\$" SHA256SUMS | sha256sum -c - || die "checksum mismatch, nothing changed"
head -c 8 "$BOOT" | grep -q 'ANDROID!' || die "$BOOT is not an Android boot image"
u32() { od -An -tu4 -j"$2" -N4 "$1" | tr -d ' \n'; }
[ "$(u32 "$BOOT" 40)" = 2 ] || die "$BOOT is not a header version 2 boot image"
[ "$(u32 "$BOOT" 1648)" != 0 ] || die "$BOOT has no device tree section"
sz=$(stat -c %s "$BOOT"); psz=$(blockdev --getsize64 "$CUR")
[ "$sz" -le "$psz" ] || die "image ($sz) larger than boot$SUF ($psz)"
tar tzf "$MODS" | grep -q "^lib/modules/$REL/" || die "modules tarball has no lib/modules/$REL/"

new=$(sha256sum < "$BOOT" | cut -d' ' -f1)
have=$(head -c "$sz" "$CUR" | sha256sum | cut -d' ' -f1)
WRITE=1; [ "$new" = "$have" ] && WRITE=0
# Replacing the running kernel's modules with a different build of the same
# release would leave the running kernel with mismatched modules.
[ $WRITE = 0 ] || [ "$REL" != "$(uname -r)" ] || [ $FORCE = 1 ] ||
	die "$REL is the running kernel but boot$SUF holds a different build (use --force)"

echo "modules -> /usr/lib/modules/$REL"
run tar xzf "$MODS" -C /usr
run depmod -a "$REL"
[ "$(readlink /lib)" = usr/lib ] || die "/lib is no longer a symlink to usr/lib; do not reboot, see README"

if [ $WRITE = 0 ]; then
	echo "boot$SUF already holds $BOOT; not rewriting it"
else
	B=/var/lib/kebab/boot-backup
	run mkdir -p $B
	OLD=$B/boot$SUF-$(uname -r)-$(date +%Y%m%d-%H%M%S).img
	echo "backup of boot$SUF -> $OLD (copy it off the phone too)"
	run dd if="$CUR" of="$OLD" bs=4M status=none
	[ $DRY = 1 ] || ls -1t $B/*.img | tail -n +4 | xargs -r rm -f    # keep the newest 3
	echo "new kernel -> boot$SUF"
	run dd if="$BOOT" of="$CUR" bs=4M conv=fsync status=none
	if [ $DRY = 0 ]; then
		[ "$(head -c "$sz" "$CUR" | sha256sum | cut -d' ' -f1)" = "$new" ] ||
			die "read-back of boot$SUF does not match; restore with: dd if=$OLD of=$CUR bs=4M conv=fsync"
	fi
	run qbootctl -s "${SUF#_}"
	echo "Undo before rebooting: dd if=$OLD of=$CUR bs=4M conv=fsync"
fi
echo "Done. Reboot when ready; mark-boot-successful.service marks the slot good once it is up."
