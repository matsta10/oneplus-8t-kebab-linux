#!/bin/sh
# Kernel install/update, run ON the phone as root (installed as kebab-update):
#
#   kebab-update [--dry-run] [--force] [TAG]
#   kebab-update [--dry-run] [--force] --from DIR
#
#   TAG          release to fetch from GitHub (default: the latest release)
#   --from DIR   use DIR/SHA256SUMS, DIR/kebab-boot-*.img and DIR/modules-*.tgz
#                instead of downloading (bootstrap.sh uses this)
#
# Release files come in pairs, kebab-boot-<label>.img and modules-<label>.tgz.
# The label names the build (7.2.0-kebab-v8.1); the kernel release that
# uname -r shows is read from the tarball (lib/modules/7.2.0-kebab-v8/), so a
# fixed kernel can ship under a new label without changing its module path.
#
# 1. checks the sha256 of the boot image and the modules tarball, the boot
#    image header, and every member of the tarball;
# 2. unpacks the modules into a staging directory, moves any existing tree of
#    the same release to /var/lib/kebab/modules-backup/, puts the new tree in
#    /usr/lib/modules and runs depmod (the old tree goes back if depmod fails).
#    Never "tar -C /": /lib is a symlink on this merged-usr system;
# 3. if the current slot's boot partition (boot_a normally) does not already
#    hold this image: saves a copy of it to /var/lib/kebab/boot-backup/, writes
#    the new image with dd, reads it back and re-arms the slot with qbootctl.
# The other slot is never written. It does not reboot.
set -eu
REPO=${KEBAB_REPO:-matsta10/oneplus-8t-kebab-linux}
DRY=0 FORCE=0 TAG='' FROM=''
die() { echo "ERROR: $*" >&2; exit 1; }
while [ $# -gt 0 ]; do
	case $1 in
	--dry-run) DRY=1 ;;
	--force) FORCE=1 ;;
	--from) [ $# -ge 2 ] || die "--from needs a directory"; FROM=$(cd "$2" && pwd) || die "no directory $2"; shift ;;
	-h|--help) sed -n 2,20p "$0"; exit 0 ;;
	-*) die "unknown option: $1 (see --help)" ;;
	*) [ -z "$TAG" ] || die "only one release tag, please"; TAG=$1 ;;
	esac
	shift
done
[ -z "$FROM" ] || [ -z "$TAG" ] || die "give either a release tag or --from DIR, not both"
run() { if [ $DRY = 1 ]; then echo "(dry run) $*"; else echo "\$ $*"; "$@"; fi; }
[ "$(id -u)" = 0 ] || die "run as root"
for c in sha256sum qbootctl depmod dd blockdev od tar flock; do command -v $c >/dev/null || die "$c missing"; done
# Check merged-usr before touching anything.
[ "$(readlink /lib)" = usr/lib ] || die "/lib is not a symlink to usr/lib; fix that first (see README)"
exec 9>/run/kebab-update.lock
flock -n 9 || die "another kebab-update is running"

SUF=$(qbootctl -x | tr -d ' \n')                 # _a or _b
case $SUF in _a|_b) ;; *) die "cannot read current slot" ;; esac
CUR=/dev/disk/by-partlabel/boot$SUF
[ -b "$CUR" ] || die "no $CUR"

STAGE=$(mktemp -d /var/tmp/kebab-update.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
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
	W=$STAGE/dl; mkdir "$W"
	echo "release $TAG from $REPO"
	dl() { curl -fL --retry 3 --retry-delay 2 -o "$W/$1.part" "$URL/$1" && mv "$W/$1.part" "$W/$1" ||
		{ rm -f "$W/$1.part"; die "cannot download $1 from release $TAG"; }; }
	dl SHA256SUMS
fi
cd "$W"
BOOT=$(sed -n 's/^[0-9a-f]\{64\} *\*\{0,1\}\(kebab-boot-[^ ]*\.img\)$/\1/p' SHA256SUMS | grep -v nomodem | head -1)
[ -n "$BOOT" ] || die "SHA256SUMS lists no kebab-boot-*.img"
# The modules must come from the same build as the boot image.
LABEL=${BOOT#kebab-boot-}; LABEL=${LABEL%.img}
case $LABEL in *[!A-Za-z0-9._+-]*|'') die "unexpected release label '$LABEL'" ;; esac
MODS=modules-$LABEL.tgz
grep -q " \*\{0,1\}$MODS\$" SHA256SUMS || die "SHA256SUMS lists $BOOT but not $MODS"
echo "boot image: $BOOT   modules: $MODS"
[ -n "$FROM" ] || for f in "$BOOT" "$MODS"; do dl "$f"; done
for f in "$BOOT" "$MODS"; do [ -f "$f" ] && [ ! -L "$f" ] || die "$f missing or not a regular file"; done
grep -E " \*?($BOOT|$MODS)\$" SHA256SUMS | sha256sum -c - || die "checksum mismatch, nothing changed"
head -c 8 "$BOOT" | grep -q 'ANDROID!' || die "$BOOT is not an Android boot image"
u32() { od -An -tu4 -j"$2" -N4 "$1" | tr -d ' \n'; }
[ "$(u32 "$BOOT" 40)" = 2 ] || die "$BOOT is not a header version 2 boot image"
[ "$(u32 "$BOOT" 1648)" != 0 ] || die "$BOOT has no device tree section"
sz=$(stat -c %s "$BOOT"); psz=$(blockdev --getsize64 "$CUR")
[ "$sz" -le "$psz" ] || die "image ($sz) larger than boot$SUF ($psz)"

# The kernel release is the one directory under lib/modules/ in the tarball.
tar tzf "$MODS" > "$STAGE/names" || die "cannot read $MODS"
REL=$(sed -n 's#^lib/modules/\([^/]*\)/.*#\1#p' "$STAGE/names" | sort -u)
[ "$(printf '%s\n' "$REL" | grep -c .)" = 1 ] || die "$MODS must hold exactly one lib/modules/<release>/"
case $REL in *[!A-Za-z0-9._+-]*|'') die "unexpected kernel release name '$REL'" ;; esac
echo "kernel release (uname -r after reboot): $REL"
# Every member: a plain file or directory, under lib/modules/$REL/, no "..",
# no spaces, no links. GNU tar -tv prints 6 fields for such a member.
tar tzvf "$MODS" > "$STAGE/list" || die "cannot read $MODS"
awk -v rel="$REL" '
	{ t = substr($1, 1, 1); n = $NF }
	NF != 6 || (t != "-" && t != "d") { print "bad member: " $0; bad = 1; next }
	n ~ /(^|\/)\.\.(\/|$)/ { print "bad path: " n; bad = 1; next }
	n != "lib/" && n != "lib/modules/" && index(n, "lib/modules/" rel "/") != 1 { print "outside lib/modules/" rel ": " n; bad = 1 }
	END { exit bad }' "$STAGE/list" || die "$MODS has unexpected members; nothing changed"
grep -q " lib/modules/$REL/modules.order\$" "$STAGE/list" || die "$MODS has no lib/modules/$REL/modules.order"

new=$(sha256sum < "$BOOT" | cut -d' ' -f1)
have=$(head -c "$sz" "$CUR" | sha256sum | cut -d' ' -f1)
WRITE=1; [ "$new" = "$have" ] && WRITE=0
# Replacing the running kernel's modules with a different build of the same
# release would leave the running kernel with mismatched modules.
# (v8 -> v8.1 is such a case on purpose: same release string, compatible
# modules, see the release notes.)
[ $WRITE = 0 ] || [ "$REL" != "$(uname -r)" ] || [ $FORCE = 1 ] ||
	die "the new build keeps kernel release $REL, which is running now; if its release notes say the modules are compatible (v8 to v8.1 is), run again with --force"

echo "== modules -> /usr/lib/modules/$REL"
D=/usr/lib/modules/$REL MB=/var/lib/kebab/modules-backup
run mkdir "$STAGE/x"
run tar xzf "$MODS" -C "$STAGE/x" --no-same-owner --no-same-permissions
OLDMODS=''
if [ -d "$D" ]; then
	OLDMODS=$MB/$REL-$(date +%Y%m%d-%H%M%S)
	run mkdir -p "$MB"
	echo "previous $D -> $OLDMODS"
	run mv "$D" "$OLDMODS"
fi
run mv "$STAGE/x/lib/modules/$REL" "$D"
if [ $DRY = 0 ] && ! depmod -a "$REL"; then
	rm -rf "$D"
	[ -z "$OLDMODS" ] || mv "$OLDMODS" "$D"
	die "depmod failed; previous modules restored, boot partition untouched"
fi
[ $DRY = 1 ] || ls -1dt "$MB"/*/ 2>/dev/null | tail -n +4 | xargs -r rm -rf   # keep the newest 3

if [ $WRITE = 0 ]; then
	echo "boot$SUF already holds $BOOT; not rewriting it"
else
	B=/var/lib/kebab/boot-backup
	run mkdir -p $B
	OLD=$B/boot$SUF-$(uname -r)-$(date +%Y%m%d-%H%M%S).img
	echo "== backup of boot$SUF -> $OLD"
	run dd if="$CUR" of="$OLD" bs=4M status=none
	[ $DRY = 1 ] || ls -1t $B/*.img | tail -n +4 | xargs -r rm -f    # keep the newest 3
	echo "== new kernel -> boot$SUF"
	run dd if="$BOOT" of="$CUR" bs=4M conv=fsync status=none
	if [ $DRY = 0 ]; then
		[ "$(head -c "$sz" "$CUR" | sha256sum | cut -d' ' -f1)" = "$new" ] ||
			die "read-back of boot$SUF does not match; restore with: dd if=$OLD of=$CUR bs=4M conv=fsync"
	fi
	run qbootctl -s "${SUF#_}"
	cat <<EOF

Slot: ${SUF#_}   previous boot image saved as: $OLD
BEFORE rebooting, copy it to your computer, for example:
    scp root@<phone address>:$OLD .
If the new kernel does not come up, flash it back from fastboot:
    fastboot flash boot$SUF $(basename "$OLD")
Undo now, without rebooting: dd if=$OLD of=$CUR bs=4M conv=fsync
EOF
fi
if systemctl is-enabled -q mark-boot-successful 2>/dev/null || systemctl is-enabled -q qbootctl 2>/dev/null; then
	echo "Done. Reboot when ready; the slot is marked good once the system is up."
else
	echo "Done. WARNING: no service marks the slot good at boot; run kebab-firstboot before rebooting."
fi
