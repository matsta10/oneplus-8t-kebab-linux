#!/bin/sh
# Build kebab-bootstrap-<tag>.tar.gz: what bootstrap.sh needs on the phone.
#   release/make-bundle.sh <tag> <outdir>
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
TAG=$1 OUT=$(cd "$2" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/kebab/dash"
cp "$REPO/bootstrap.sh" "$REPO/update.sh" "$T/kebab/"
cp -R "$REPO/firstboot" "$T/kebab/"
cp "$REPO/dash/kebab-dash-v2.sh" "$T/kebab/dash/"
rm -rf "$T/kebab/firstboot/prebuilt"
if tar --version 2>/dev/null | grep -q bsdtar; then
	own="--uid 0 --gid 0 --uname root --gname root"
else
	own="--owner=0 --group=0 --numeric-owner"
fi
# shellcheck disable=SC2086
(cd "$T" && COPYFILE_DISABLE=1 tar $own -cf - kebab) > "$T/b.tar"
gzip -9n < "$T/b.tar" > "$OUT/kebab-bootstrap-$TAG.tar.gz"
echo "wrote $OUT/kebab-bootstrap-$TAG.tar.gz"
