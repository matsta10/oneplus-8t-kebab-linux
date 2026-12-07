#!/bin/sh
# First setup on the phone, run as root from the unpacked kebab-bootstrap bundle:
#   sh kebab/bootstrap.sh [DIR]
# DIR holds SHA256SUMS, kebab-boot-*.img and modules-*.tgz (default: the
# directory above kebab/, where install.sh --bootstrap copies them).
#
# 1. makes you replace the default root password;
# 2. installs the kernel modules and, if needed, the boot image (update.sh);
# 3. loads the Wi-Fi driver so the Wi-Fi question in the next step can work;
# 4. runs firstboot.sh: Wi-Fi, firmware, services, modem tools;
# 5. marks the slot good with qbootctl and offers to reboot.
set -eu
HERE=$(dirname "$(readlink -f "$0")")
DIR=$(cd "${1:-$HERE/..}" && pwd)
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }

echo "== Install the bundle to /usr/local/share/kebab"
if [ "$HERE" != /usr/local/share/kebab ]; then
	mkdir -p /usr/local/share/kebab
	cp -R "$HERE"/. /usr/local/share/kebab/
fi
ln -sf /usr/local/share/kebab/firstboot/firstboot.sh /usr/local/sbin/kebab-firstboot
K=/usr/local/share/kebab

sh $K/firstboot/firstboot.sh --password-only

echo "== Kernel and modules"
sh $K/update.sh --from "$DIR"

# Running a kebab kernel whose modules are now installed: go on without a reboot.
k=$(uname -r)
if case $k in *kebab*) true ;; *) false ;; esac && [ -d "/usr/lib/modules/$k/kernel" ]; then
	modprobe ath11k_pci 2>/dev/null && sleep 3 || true
	sh $K/firstboot/firstboot.sh
else
	echo "Running $(uname -r), not the kebab kernel. Reboot, then run: kebab-firstboot"
fi

echo "== Boot slots"
qbootctl -m
qbootctl
printf '\nReboot now? [y/N] '; a=; [ -t 0 ] && read -r a || true
case $a in y|Y|yes) systemctl reboot ;; *) echo "Reboot later with: systemctl reboot" ;; esac
