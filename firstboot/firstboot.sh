#!/bin/sh
# One-time setup on the phone, run as root (bootstrap.sh calls it):
#   kebab-firstboot [--password-only]
# Safe to run again; it only (re)installs files and enables services.
set -eu
PWONLY=0; [ "${1:-}" = --password-only ] && PWONLY=1
HERE=$(dirname "$(readlink -f "$0")")
SHARE=$(dirname "$HERE")
PRE=$HERE/prebuilt            # optional binaries from the GitHub release
say() { printf '\n== %s\n' "$*"; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }

if [ $PWONLY = 0 ]; then
say "Device"
prj=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^androidboot.prjname=//p')
case "$prj" in
19805|20809|20828) echo "OnePlus 8T project $prj: OK" ;;
*) echo "WARNING: project '$prj' is not a known OnePlus 8T (kebab) project id."
   echo "This build is for the 8T only. Press Enter to continue anyway, Ctrl-C to stop."; read -r _ ;;
esac
uname -r
fi

say "Root password"
# The image ships with Armbian's default password. Refuse to continue until it is changed.
hash=$(getent shadow root | cut -d: -f2)
is_default() { [ "$(perl -e 'print crypt($ARGV[0], $ARGV[1])' 1234 "$hash")" = "$hash" ]; }
while [ -z "$hash" ] || [ "$hash" = "!" ] || [ "$hash" = "*" ] || is_default; do
	echo "Set a new root password (the default one is public):"
	passwd root || true
	hash=$(getent shadow root | cut -d: -f2)
done
echo "root password is set"
# Armbian's image autologins root on every VT; turn that off now a password exists.
rm -f /etc/systemd/system/getty@.service.d/override.conf
# Armbian's own first-login wizard would ask for a new password again; skip it.
# (armbian-config sets locale, time zone and a normal user later if you want them.)
rm -f /root/.not_logged_in_yet
[ $PWONLY = 1 ] && exit 0

if [ ! -e /etc/netplan/30-wifi.yaml ]; then
	say "Wi-Fi (optional)"
	printf 'SSID (empty to skip): '; read -r ssid
	if [ -n "$ssid" ]; then
		stty -echo; printf 'Password: '; read -r psk; stty echo; echo
		( umask 077
		printf 'network:\n  version: 2\n  wifis:\n    wlp1s0:\n      dhcp4: true\n      access-points:\n        "%s":\n          password: "%s"\n' "$ssid" "$psk" > /etc/netplan/30-wifi.yaml )
		netplan apply && sleep 10 && ip -br a show wlp1s0 || echo "Wi-Fi not up yet; check with: ip -br a"
	fi
fi

say "Armbian's kernel hook"
# Armbian's postinst hook (zz-update-abl-kernel) writes its own 6.18 kernel to
# the slot named in armbianEnv.txt (boot_b) on every kernel package upgrade.
# That kernel does not boot on this phone's bootloader, and this setup does not
# use it, so blank the label (the hook then exits) and hold the packages.
sed -i 's/^abl_boot_partition_label=.*/abl_boot_partition_label=/' /boot/armbianEnv.txt 2>/dev/null || true
apt-mark hold linux-image-current-sm8250 linux-dtb-current-sm8250 >/dev/null 2>&1 || true

say "Scripts and services"
install -m 755 "$HERE/bin/gpu-cap.sh" /usr/local/bin/gpu-cap.sh
install -m 755 "$HERE/bin/screen-idle.py" /usr/local/bin/screen-idle.py
install -m 755 "$SHARE/dash/kebab-dash-v2.sh" /usr/local/bin/kebab-dash
install -D -m 644 "$HERE/etc/powerkey.conf" /etc/systemd/logind.conf.d/powerkey.conf
for u in mark-boot-successful gpu-cap screen-idle kebab-dash llama-server llama-gpu; do
	install -m 644 "$HERE/systemd/$u.service" /etc/systemd/system/
done
if [ -x "$PRE/kebab-dash-rs" ]; then
	install -m 755 "$PRE/kebab-dash-rs" /usr/local/bin/kebab-dash-rs
	install -D -m 644 "$HERE/systemd/kebab-dash-rs.conf" /etc/systemd/system/kebab-dash.service.d/rs.conf
fi
install -m 755 "$SHARE/update.sh" /usr/local/sbin/kebab-update

say "Firmware from this phone's modem partition"
sh "$HERE/firmware.sh"

say "Modem stack (installed, not enabled)"
M=$HERE/modem
install -D -m 644 "$M/sdx55-killswitch.conf" /usr/local/share/kebab/modem/sdx55-killswitch.conf
[ -e /etc/modprobe.d/sdx55-killswitch.conf ] || [ -L /etc/systemd/system/multi-user.target.wants/tqftpserv-sdx55.service ] ||
	install -m 644 "$M/sdx55-killswitch.conf" /etc/modprobe.d/
install -m 644 "$M"/udev/*.rules /etc/udev/rules.d/
install -m 644 "$M"/systemd/*.service /etc/systemd/system/
install -m 755 "$M/kebab-modem" /usr/local/sbin/kebab-modem
install -m 755 "$M/kebab-uim-provision" /usr/local/sbin/kebab-uim-provision
for b in tqftpserv-sdx55 mhi_efs_sync; do
	if [ -x "$PRE/$b" ]; then install -m 755 "$PRE/$b" /usr/local/bin/$b; fi
done
udevadm control --reload 2>/dev/null || true

say "Enable"
systemctl daemon-reload
systemctl enable mark-boot-successful gpu-cap screen-idle kebab-dash llama-server
qbootctl -m && qbootctl


mkdir -p /var/lib/kebab && date > /var/lib/kebab/firstboot.done
say "Done. llama-server starts once /opt/llama/cpu and the model exist (docs/llm.md)."
