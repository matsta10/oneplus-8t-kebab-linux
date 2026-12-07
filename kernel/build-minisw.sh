#!/bin/sh
# Build minisw.cpio.gz, the tiny ramdisk in the boot image: klibc tools from
# Debian (klibc-utils + libklibc, arm64) and kernel/minisw-init as /init.
#
#   kernel/build-minisw.sh [out.cpio.gz]
#
# Runs on any Linux or macOS host with curl, ar, tar, gzip and GNU cpio or
# bsdtar (macOS tar).
set -eu
OUT=$(cd "$(dirname "${1:-minisw.cpio.gz}")" && pwd)/$(basename "${1:-minisw.cpio.gz}")
HERE=$(cd "$(dirname "$0")" && pwd)
V=${KLIBC_VERSION:-2.0.14-1}
POOL=${DEBIAN_POOL:-https://deb.debian.org/debian/pool/main/k/klibc}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cd "$T"
for p in klibc-utils libklibc; do
	curl -fsSLo "$p.deb" "$POOL/${p}_${V}_arm64.deb"
	mkdir "x-$p" && (cd "x-$p" && ar x "../$p.deb" && tar xf data.tar.*)
done
R=$T/root
mkdir -p "$R/usr/bin" "$R/usr/lib" "$R/dev" "$R/proc" "$R/sys" "$R/root"
ln -s usr/bin "$R/bin"; ln -s usr/lib "$R/lib"
cp x-libklibc/usr/lib/klibc-*.so "$R/usr/lib/"
B=x-klibc-utils/usr/lib/klibc/bin
cp "$B/sh" "$R/usr/bin/sh"
for f in cat dmesg ipconfig ln ls mkdir mount run-init sleep umount; do cp "$B/$f" "$R/usr/bin/$f"; done
install -m 755 "$HERE/minisw-init" "$R/init"
cd "$R"
# Fixed timestamps. GNU cpio --reproducible also renumbers inodes, so on Linux
# the same inputs give the same archive; bsdtar keeps real inode numbers.
find . -exec touch -h -t 202601010000 {} +
# Files owned by root:root inside the archive, in a fixed order.
if cpio --version 2>/dev/null | grep -q GNU; then
	find . | LC_ALL=C sort | cpio -o -H newc -R 0:0 --reproducible --quiet | gzip -9n > "$OUT"
elif tar --version 2>/dev/null | grep -q bsdtar; then
	find . | LC_ALL=C sort | tar -c -n --format newc --uid 0 --gid 0 --uname root --gname root -f - -T - | gzip -9n > "$OUT"
else
	echo "need GNU cpio or bsdtar" >&2; exit 1
fi
echo "wrote $OUT"
