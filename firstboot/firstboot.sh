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
ask() { [ -t 0 ] && read -r "$1" || eval "$1="; }   # empty answer when not interactive
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }

if [ $PWONLY = 0 ]; then
say "Device"
prj=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^androidboot.prjname=//p')
case "$prj" in
19805|20809|20828) echo "OnePlus 8T project $prj: OK" ;;
*) echo "WARNING: project '$prj' is not a known OnePlus 8T (kebab) project id."
   echo "This build is for the 8T only. Press Enter to continue anyway, Ctrl-C to stop."; ask _ ;;
esac
uname -r
fi

say "Root password"
# The image ships with Armbian's public default password. The first time this
# runs, a new password is required whatever the hash looks like; after that, a
# password that still matches the default (or none at all) is refused too.
MARK=/var/lib/kebab/password.set
hash=$(getent shadow root | cut -d: -f2)
start=$hash
is_default() { [ "$(perl -e 'print crypt($ARGV[0], $ARGV[1])' 1234 "$hash")" = "$hash" ]; }
weak() { [ -z "$hash" ] || [ "$hash" = "!" ] || [ "$hash" = "*" ] || is_default || { [ ! -e $MARK ] && [ "$hash" = "$start" ]; }; }
tries=0
while weak; do
	[ $tries -lt 5 ] || { echo "root password not changed; stopping"; exit 1; }
	tries=$((tries + 1))
	echo "Set a new root password (the default one is public):"
	passwd root || true
	hash=$(getent shadow root | cut -d: -f2)
done
mkdir -p /var/lib/kebab && touch $MARK
echo "root password is set"
# Armbian's image logs root in automatically on the consoles; armbian-firstlogin
# removes these four drop-ins, so do the same now that a password exists.
rm -f /etc/systemd/system/getty@.service.d/override.conf /etc/systemd/system/getty@tty1.service.d/override.conf \
	/etc/systemd/system/serial-getty@.service.d/override.conf /etc/systemd/system/serial-getty@ttyGS0.service.d/override.conf
systemctl daemon-reload
# Armbian's own first-login wizard would ask for a new password again; skip it.
# (armbian-config sets locale, time zone and a normal user later if you want them.)
rm -f /root/.not_logged_in_yet
[ $PWONLY = 1 ] && exit 0

if [ ! -e /etc/netplan/30-wifi.yaml ]; then
	say "Wi-Fi (optional)"
	WIF=''
	for n in /sys/class/net/wl*; do [ -e "$n" ] && { WIF=${n##*/}; break; }; done
	if [ -z "$WIF" ]; then
		echo "No Wi-Fi interface yet (the driver loads once the kebab modules are in). Later:"
		echo "  cp $HERE/etc/30-wifi.yaml.example /etc/netplan/30-wifi.yaml; edit it; netplan apply"
	elif ! command -v wpa_supplicant >/dev/null; then
		echo "wpa_supplicant is missing (apt install wpasupplicant); skipping Wi-Fi"
	else
		ssid='' psk=''
		printf 'SSID for %s (empty to skip): ' "$WIF"; ask ssid
		if [ -n "$ssid" ]; then
			stty -echo; printf 'Password: '; ask psk; stty echo; echo
			# YAML double-quoted strings: escape backslash and double quote.
			esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
			( umask 077
			printf 'network:\n  version: 2\n  renderer: networkd\n  wifis:\n    %s:\n      dhcp4: true\n      access-points:\n        "%s":\n          password: "%s"\n' \
				"$WIF" "$(esc "$ssid")" "$(esc "$psk")" > /etc/netplan/30-wifi.yaml )
			if netplan apply; then
				sleep 10; ip -br a show "$WIF"
			else
				echo "netplan apply failed; check /etc/netplan/30-wifi.yaml"
			fi
		fi
	fi
fi

say "Armbian's kernel hook"
# Armbian's postinst hook (zz-update-abl-kernel) writes its own 6.18 kernel to
# the slot named in armbianEnv.txt (boot_b) on every kernel package upgrade.
# That kernel does not boot on this phone's bootloader, and this setup does not
# use it. The kebab ramdisk already blanks the label at every boot; do it here
# too for phones started another way, and hold the packages.
ENV=/boot/armbianEnv.txt
if [ -f $ENV ]; then
	sed -i 's/^[[:space:]]*abl_boot_partition_label=.*/abl_boot_partition_label=/' $ENV
	# The hook sources this file, so the last assignment is the one that counts.
	lab=$(sed -n 's/^[[:space:]]*abl_boot_partition_label=//p' $ENV | tail -1 | tr -d ' \t"'"'"'')
	[ -z "$lab" ] || { echo "ERROR: $ENV still sets abl_boot_partition_label=$lab."; \
		echo "Fix: edit $ENV so the line reads exactly 'abl_boot_partition_label=', then run kebab-firstboot again."; exit 1; }
	echo "abl_boot_partition_label is empty: Armbian's hook will not write a boot partition"
else
	echo "no $ENV: Armbian's hook cannot run (it needs that file)"
fi
for p in linux-image-current-sm8250 linux-dtb-current-sm8250; do
	dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' || continue
	apt-mark hold "$p" >/dev/null
	apt-mark showhold | grep -qx "$p" || { echo "ERROR: could not hold $p."; \
		echo "Fix: run 'apt-mark hold $p' by hand, then run kebab-firstboot again."; exit 1; }
	echo "held $p"
done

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
sh "$HERE/firmware.sh" || echo "WARN: firmware step failed; the rest of the setup continues"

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
