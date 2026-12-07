#!/bin/sh
# Kernel update, run ON the phone as root (installed as kebab-update):
#
#   kebab-update [--dry-run] [--force] [TAG]      TAG defaults to the latest release
#
# 1. downloads SHA256SUMS, the boot image and the modules tarball from the
#    GitHub release and checks every sha256;
# 2. backs up the running boot partition to /var/lib/kebab/boot-backup/;
# 3. installs the modules under /usr/lib/modules (never "tar -C /": /lib is a
#    symlink on this merged-usr system and replacing it breaks every program);
# 4. copies the old boot image to the OTHER slot, so if the new kernel never
#    marks itself good, ABL falls back to the kernel you had;
# 5. writes the new image to the current slot (boot_a normally) with dd,
#    reads it back, and re-arms the slot with qbootctl.
# It does not reboot. Reboot when you are ready.
set -eu
REPO=${KEBAB_REPO:-matsta10/oneplus-8t-kebab-linux}
DRY=0 FORCE=0 TAG=
for a in "$@"; do
	case $a in
	--dry-run) DRY=1 ;;
	--force) FORCE=1 ;;
	-h|--help) sed -n 2,16p "$0"; exit 0 ;;
	*) TAG=$a ;;
	esac
done
die() { echo "ERROR: $*" >&2; exit 1; }
run() { if [ $DRY = 1 ]; then echo "(dry run) $*"; else echo "\$ $*"; "$@"; fi; }
[ "$(id -u)" = 0 ] || die "run as root"
for c in curl sha256sum qbootctl depmod dd; do command -v $c >/dev/null || die "$c missing"; done

SUF=$(qbootctl -x | tr -d ' \n')                 # _a or _b
case $SUF in _a) OTHER=_b ;; _b) OTHER=_a ;; *) die "cannot read current slot" ;; esac
CUR=/dev/disk/by-partlabel/boot$SUF
[ -b "$CUR" ] || die "no $CUR"

if [ -z "$TAG" ]; then
	TAG=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" |
		sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)
	[ -n "$TAG" ] || die "could not find the latest release of $REPO"
fi
URL=https://github.com/$REPO/releases/download/$TAG
W=$(mktemp -d /var/tmp/kebab-update.XXXXXX); trap 'rm -rf "$W"' EXIT
cd "$W"
echo "release $TAG from $REPO"
curl -fsSLO "$URL/SHA256SUMS" || die "no SHA256SUMS in release $TAG"
BOOT=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(kebab-boot-[^ ]*\.img\)$/\1/p' SHA256SUMS | grep -v nomodem | head -1)
MODS=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(modules-[^ ]*\.tgz\)$/\1/p' SHA256SUMS | head -1)
[ -n "$BOOT" ] && [ -n "$MODS" ] || die "release $TAG lacks a kebab-boot-*.img or modules-*.tgz"
REL=${MODS#modules-}; REL=${REL%.tgz}
echo "boot image: $BOOT   modules: $MODS   kernel release: $REL"
[ "$REL" != "$(uname -r)" ] || [ $FORCE = 1 ] ||
	die "$REL is the running kernel; its modules would be replaced in use (use --force to do it anyway)"
for f in "$BOOT" "$MODS"; do curl -fL# -o "$f" "$URL/$f"; done
grep -E " \*?($BOOT|$MODS)\$" SHA256SUMS | sha256sum -c - || die "checksum mismatch, nothing changed"
head -c 8 "$BOOT" | grep -q 'ANDROID!' || die "$BOOT is not an Android boot image"
sz=$(stat -c %s "$BOOT"); psz=$(blockdev --getsize64 "$CUR")
[ "$sz" -le "$psz" ] || die "image ($sz) larger than boot$SUF ($psz)"
tar tzf "$MODS" | grep -q "^lib/modules/$REL/" || die "modules tarball has no lib/modules/$REL/"

B=/var/lib/kebab/boot-backup
run mkdir -p $B
OLD=$B/boot$SUF-$(uname -r)-$(date +%Y%m%d-%H%M%S).img
echo "backup of running boot$SUF -> $OLD"
run dd if="$CUR" of="$OLD" bs=4M status=none
[ $DRY = 1 ] || ls -1t $B/*.img | tail -n +4 | xargs -r rm -f    # keep the newest 3

echo "modules -> /usr/lib/modules/$REL"
run tar xzf "$MODS" -C /usr
run depmod -a "$REL"
[ "$(readlink /lib)" = usr/lib ] || die "/lib is no longer a symlink to usr/lib; do not reboot, see README"

echo "previous kernel -> boot$OTHER (fallback slot)"
run dd if="$OLD" of=/dev/disk/by-partlabel/boot$OTHER bs=4M conv=fsync status=none
echo "new kernel -> boot$SUF"
run dd if="$BOOT" of="$CUR" bs=4M conv=fsync status=none
if [ $DRY = 0 ]; then
	[ "$(head -c "$sz" "$CUR" | sha256sum | cut -d' ' -f1)" = "$(sha256sum < "$BOOT" | cut -d' ' -f1)" ] ||
		die "read-back of boot$SUF does not match; restore with: dd if=$OLD of=$CUR bs=4M conv=fsync"
fi
run qbootctl -s "${SUF#_}"
echo
echo "Done. Reboot when ready. mark-boot-successful.service marks the new kernel good once it is up."
echo "Undo before rebooting: dd if=$OLD of=$CUR bs=4M conv=fsync"
