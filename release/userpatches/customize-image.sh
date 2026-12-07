#!/bin/bash
# Armbian userpatch: runs inside the image chroot during ./compile.sh.
# release/make-overlay.sh fills userpatches/overlay/ (mounted here as /tmp/overlay)
# with the kebab-v8 modules tarball, this repo's firstboot/ and dash script, and
# the optional prebuilt binaries.
set -e
O=/tmp/overlay
apt-get install -y --no-install-recommends python3 kbd libqmi-utils qbootctl qrtr-tools

# Kernel modules for the kebab boot image. Into /usr: /lib is a symlink here.
tar xzf $O/modules-*.tgz -C /usr
for d in /usr/lib/modules/*kebab*; do depmod -a "$(basename "$d")"; done

mkdir -p /usr/local/share/kebab
cp -R $O/kebab/. /usr/local/share/kebab/
ln -sf /usr/local/share/kebab/firstboot/firstboot.sh /usr/local/sbin/kebab-firstboot
cat > /etc/profile.d/kebab-firstboot.sh <<'EOS'
[ "$(id -u)" = 0 ] && [ ! -e /var/lib/kebab/firstboot.done ] &&
	echo "OnePlus 8T: run 'kebab-firstboot' once to finish the setup."
EOS
# The boot image does not use Armbian's 6.18 kernel; keep apt from updating it.
apt-mark hold linux-image-current-sm8250 linux-dtb-current-sm8250 || true
