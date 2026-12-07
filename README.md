# Mainline Linux on the OnePlus 8T (kebab)

Debian 13 (trixie) on a 7.2 mainline-based kernel, for running an unlocked OnePlus 8T as a small always-on server. The root filesystem is Armbian's official image for this phone; this project adds the kernel, a boot image that works with the stock bootloader and overlays, and the setup on top. One script on a Linux or Mac computer downloads, checks and flashes everything.

This came out of turning one 8T into a local LLM box. Everything here has been tested on that one phone. Treat it as a hobby project, not a product.

## Hardware

**OnePlus 8T (codename kebab) only.** Model numbers KB2001, KB2003, KB2005 and KB2007. KB2003 and KB2005 unlock with the normal steps below. KB2007 (T-Mobile) does not: this guide has no unlock steps for it, so treat it as unsupported unless your KB2007 is already unlocked, and even then it is untested.

It is not for the OnePlus 8 (instantnoodle) or the 8 Pro (instantnoodlep). Those share the SoC but have different boards, and the device tree here is kebab's.

The tested phone reports project 19805 and runs OxygenOS 14 firmware. The boot image is built to accept the stock overlays from both OxygenOS 13.1 (KB2001 13.1.0.583) and 14 (KB2001 14.0.0.1311). The overlay table also has two other kebab project ids, 20809 and 20828; phones with those have not been tested.

## What works

| Area | State |
|---|---|
| Boot | From `boot_a` with the stock `dtbo`, Armbian's root filesystem on `userdata` |
| Display | Framebuffer console and the pixel dashboard on the 1080×2400 panel; backlight off after 60 s idle, touch or a key wakes it |
| Touch, buttons | Work. A short press of the power key only wakes the screen; a long press powers off |
| GPU | Adreno 650 with Mesa Turnip (Vulkan), 305 to 925 MHz |
| Wi-Fi | Works (QCA6390, `wlp1s0`) |
| USB | Device mode: USB network to the computer at 172.16.42.1. Host mode (OTG): the phone powers USB devices, USB-C Ethernet (r8153) works |
| Charging | MP2650 charger driver: 1.1 A, 4.35 V per cell, 9 V USB PD, charge limit and inhibit. See [docs/charging.md](docs/charging.md) |
| Battery gauge | Works (`bq28z610-0`) |
| Modem (SDX55) | Boots to mission mode and reports its LTE and 5G bands. SIM, registration, data, SMS and calls not tested. See [docs/modem.md](docs/modem.md) |
| LLM inference | llama.cpp on CPU (about 30 t/s with Ling-3.0-tiny) or GPU. See below |

## What does not work, or is untested

- The full install (`install.sh`, the bootstrap, `kebab-update`) has not yet been run end to end on a wiped phone. The kernel, boot image and services are what runs on the test phone, and `install.sh --dry-run` works against the real downloads, but the sequence as a whole is untested. The released boot images also carry a slightly newer ramdisk than the one on the test phone (it blanks Armbian's boot-slot setting and has `umount`); that ramdisk has not been booted on hardware yet.
- Calls, SMS and mobile data (see the modem doc for what is missing).
- Cameras.
- Audio has not been set up or tested.
- Fast charging (65 W Warp). Charging is capped at 1.1 A by design.
- Suspend. The phone is meant to stay on; nothing here has been tested with suspend.
- A USB PD power-role swap from sink to source (a dock that hands power back) has not been tested and may still hit the old Type-C problem described in the charging doc.
- Bluetooth has not been tested.
- Starting the modem automatically at boot has not been tested; the tested path is starting it by hand.

## Install

You need:

- an unlocked 8T (below);
- a Linux or macOS computer with `curl`, `xz`, `ssh` and a recent Android platform-tools (`adb` and `fastboot`); `gpg` is optional;
- a USB-C data cable and about 7 GB of free disk space.

Getting the tools and the script:

```sh
# macOS (Homebrew)
brew install --cask android-platform-tools && brew install xz
# Debian or Ubuntu
sudo apt install android-sdk-platform-tools xz-utils curl openssh-client
# Linux only: let your user reach the phone without root
sudo apt install android-sdk-platform-tools-common && sudo usermod -aG plugdev "$USER"   # log out and in again

git clone https://github.com/matsta10/oneplus-8t-kebab-linux
cd oneplus-8t-kebab-linux
```

The first `adb` command makes the phone ask whether to trust this computer; accept it on the phone.

**Installing erases everything on the phone and Android will be gone.** To go back to Android later, OnePlus's MSM Download Tool restores stock firmware.

### 0. Preflight, before you unlock anything

Unlocking wipes the phone, so first make sure the downloads and your computer's tools work. No phone is needed for this:

```sh
chmod +x install.sh        # only needed if you downloaded install.sh on its own
./install.sh --dry-run
```

The dry run downloads about 1 GB into `./kebab-install/` (the real run reuses it), checks every checksum and Armbian's signature, and prints what it would flash. It writes nothing to any phone and works without `fastboot`. Fix anything it complains about before going on. Note your phone's model number now (Settings > About phone); the installer asks for it.

### 1. Unlock the bootloader

On Android: Settings > About phone, tap the build number until Developer options appear, then turn on OEM unlocking and USB debugging there. Then:

```sh
adb reboot bootloader
fastboot oem unlock        # confirm on the phone; this wipes it
```

After the wipe the phone restarts into Android's setup screens, not fastboot.

### 2. Flash

Power the phone off, then hold volume up + volume down + power until fastboot mode appears, and connect it. In the cloned folder:

```sh
./install.sh
```

Other options: `--dir DIR` to keep the downloads elsewhere, `--armbian latest` or `--armbian <file name>` for another Armbian image, `--help` for the rest.

The script:

1. downloads this project's release into `./kebab-install/` (the boot image, the no-modem recovery boot image, the kernel modules, a small bootstrap bundle and `SHA256SUMS`), checks `SHA256SUMS` against a value pinned in `install.sh`, and checks each file's sha256;
2. downloads Armbian's trixie minimal root filesystem for `oneplus-kebab` from [dl.armbian.com](https://dl.armbian.com/oneplus-kebab/archive/) with its `.sha` and `.asc` files, and checks it (see Checks below);
3. unpacks the root filesystem and checks it is an ext4 filesystem;
4. checks the phone: exactly one device in fastboot mode (every later fastboot command goes to that phone by serial number), platform `kona`, bootloader unlocked, two slots, a 96 MiB `boot_a`, and that the boot image and root filesystem fit their partitions. Fastboot cannot tell an 8T from the OnePlus 8 or 8 Pro, which report the same platform, so it asks for the model number and repeats it in the final warning. Only go on if the phone really is an 8T;
5. shows exactly what it will write and waits until you type `ERASE`;
6. flashes the kebab boot image (v8.1 by default; `--release v8` for the previous one) to `boot_a` and the root filesystem to `userdata`, makes slot A active and reboots.

It never writes `boot_b`, `dtbo`, `vbmeta`, `recovery`, the modem partitions or `persist`. Large files already in `./kebab-install/` are reused, so a second run does not download them again. If the phone currently runs from slot B, the script still makes slot A active and says so; `--slot b --i-know-slot-b-is-untested` writes `boot_b` instead, which has never been tested.

On macOS, large `fastboot` transfers sometimes fail with IOKit errors (`e00002ed` and similar). If that happens, use another cable or port, or a Linux computer, and run the script again.

### 3. Bootstrap over USB

The first boot takes a minute or two while Armbian's first-run service grows the filesystem. The screen can stay on the boot logo until the next step. Leave the cable in. Armbian's kebab support package (`armbian-bsp-cli-oneplus-kebab-current`) starts a USB network gadget at boot: its `usbgadget-rndis.service` gives the phone 172.16.42.1, and `unudhcpd` hands your computer 172.16.42.2.

If 172.16.42.1 does not answer after five minutes, force a restart (power + volume up) once and try again.

The phone has no Wi-Fi yet at this point, because the Wi-Fi driver is one of the kernel modules that still has to be installed. So the computer copies the files over:

```sh
./install.sh --bootstrap     # add --dir DIR if you used one above
```

This logs in as root (Armbian's default password is `1234`), copies the release files to `/root/kebab-install/` on the phone, checks their sha256 there and runs `kebab/bootstrap.sh`, which:

1. makes you set a new root password before anything else, and skips Armbian's own first-login wizard (run `armbian-config` later for locale, time zone or a normal user);
2. installs the kernel modules into `/usr/lib/modules` (never with `tar -C /`, which breaks merged-usr systems) using the same code as `kebab-update`, and writes the boot image to `boot_a` only if it is not already there;
3. loads the Wi-Fi driver and runs `kebab-firstboot`, which:
   - asks for your Wi-Fi network and password (stored in `/etc/netplan/30-wifi.yaml`, readable only by root);
   - holds Armbian's kernel packages (see below);
   - links the GPU firmware and copies the DSP firmware from the phone's own modem partition (no firmware ships in this repo);
   - installs the boot-slot service, GPU clock cap, screen blanking, power key setting, dashboard, LLM server units and the modem tools (the modem stays off);
4. marks the slot good with `qbootctl` and offers to reboot.

If the phone already has network some other way, the same bootstrap can run on the phone directly:

```sh
cd /root && curl -fL --remote-name-all https://github.com/matsta10/oneplus-8t-kebab-linux/releases/download/v8.1/{SHA256SUMS,kebab-boot-7.2.0-kebab-v8.1.img,modules-7.2.0-kebab-v8.1.tgz,kebab-bootstrap-v8.1.tar.gz} \
  && echo "2e0ff6ccf1cc8513deb7a3222a3564510a8a8523d8813dd223b96cc962754be9  SHA256SUMS" | sha256sum -c \
  && sha256sum -c --ignore-missing SHA256SUMS && tar xzf kebab-bootstrap-v8.1.tar.gz && sh kebab/bootstrap.sh /root
```

The second line checks `SHA256SUMS` against the same value `install.sh` pins.

If you plan to use the modem, run `kebab-modem backup` afterwards and copy the result off the phone. It holds your IMEI and RF calibration, so keep it private.

### Checks

Every release file is checked against the release's `SHA256SUMS`, and that file against a sha256 pinned in `install.sh` for each release it knows. The Armbian root filesystem is checked against Armbian's `.sha` file and, for the default version, against a sha256 pinned in `install.sh`. If `gpg` is installed, the script also fetches Armbian's image signing key (fingerprint `DF00FAF1C577104B50BF1D0093D6889F9F0E78D5`) from keyserver.ubuntu.com and checks the `.asc` signature. For `Armbian_26.11.3_Oneplus-kebab_trixie_current_6.18.65_minimal.rootfs.img.xz` that signature does not verify, against either the compressed or the unpacked file, even though the sha256 matches Armbian's `.sha`. The script reports it and relies on the pinned sha256 for that version. For any other version the signature has to verify with Armbian's key (the script checks the signer's fingerprint in gpg's status output); if it does not, or if `gpg`, the `.asc` file or the key server is missing, you have to type `YES` to go on.

## Why not Armbian's own boot image

Armbian publishes a boot image next to the root filesystem, and its instructions flash it to `boot_b`. On the test phone (OxygenOS 14 firmware) Armbian's 6.18 kernel never booted:

- Armbian's image is an Android boot image with header version 0 and the device tree glued to the end of the kernel. This phone's bootloader expects header version 2 with a separate device tree section.
- With the stock `dtbo` in place, the bootloader applies OnePlus's overlay to the device tree. A mainline device tree without the matching labels makes that fail and the phone stays in fastboot. The kebab-v8 image carries the labels (see `kernel/README.md`).
- On slot B with `dtbo_b` erased, both a 7.2 kernel and Armbian's 6.18 kernel (repacked as header version 2) started and then died without any output.
- The phone's logs since the root filesystem was created show only the 7.2 kebab kernels booting, never 6.18.

The working combination on this phone is slot A, the stock `dtbo_a` and the kebab boot image, so that is what the installer writes. Armbian's root filesystem does not care which kernel starts it: the boot image's small ramdisk mounts the partition called `userdata` and starts its `/sbin/init`.

Armbian's kernel package also has a hook (`zz-update-abl-kernel`) that writes Armbian's kernel to the partition named in `/boot/armbianEnv.txt` (`boot_b`) on every kernel package upgrade. The kebab boot image's ramdisk blanks that name on every boot, before the system starts, so the hook does nothing even if Armbian's first-run service upgrades packages before the bootstrap. It changes only that one value, and only if the file exists. The bootstrap also holds Armbian's kernel packages.

## Why it does not end up in recovery

The 8T is an A/B phone. The bootloader (ABL) counts boots of a slot that has not been marked successful. When the count runs out it marks that slot unbootable and switches to the other one. Slot B still holds Android's boot image, which cannot find its data partition on a Linux root filesystem and drops into Android recovery. That is the boot loop people hit.

Here slot A is marked good on every boot, from the very first one: Armbian's image already enables `qbootctl.service`, and the bootstrap adds `mark-boot-successful.service`. Both run `qbootctl -m`.

`boot_b` is left as it is on purpose. Our boot image has only been tested on slot A, and slot B on the test phone died silently even with kernels that worked on A. If slot A ever fails seven times in a row and you land in Android recovery, that is the sign to go back to fastboot and flash `boot_a` again. `qbootctl` with no arguments shows the state of both slots.

## If it does not boot

- **Force a restart:** hold power + volume up.
- **Fastboot mode:** hold volume up + volume down + power.
- **Android recovery appeared:** choose reboot to bootloader, then, from the folder you downloaded into (`kebab-install/` unless you used `--dir`): `fastboot flash boot_a kebab-boot-7.2.0-kebab-v8.1.img`, `fastboot set_active a`, `fastboot reboot`.
- **Black screen with the modem link on:** from fastboot, `fastboot boot kebab-boot-7.2.0-kebab-v8.1-nomodem.img` (also in that folder) starts the same kernel once without the modem PCIe link. It writes nothing.
- **Root filesystem will not mount:** the ramdisk does not reboot. It starts USB networking with the phone at 172.16.42.1, but without a DHCP server, and prints on screen how to give the computer 172.16.42.2 by hand. To reinstall, force a restart into fastboot (hold volume up + volume down + power) and run `install.sh` again.
- **A kernel update went wrong:** flash the previous boot image to `boot_a` from fastboot. `kebab-update` keeps copies of the last three in `/var/lib/kebab/boot-backup/` on the phone; copy them to your computer while the phone still works.

## Updates

Userspace is normal Debian: `apt update && apt full-upgrade`. Armbian's own 6.18 kernel packages are held, because the boot image does not use them.

Kernel updates come from this repo's GitHub releases; what changed in each is in [CHANGELOG.md](CHANGELOG.md). On the phone:

```sh
kebab-update --dry-run
kebab-update               # or: kebab-update <tag>
```

Going from v8 to v8.1 needs the new scripts first and `--force`, because the kernel release string stays `7.2.0-kebab-v8`; the exact commands are in the changelog.

Before rebooting, copy the saved boot image to your computer. `kebab-update` prints its exact path and slot; on your computer:

```sh
scp root@<phone address>:/var/lib/kebab/boot-backup/<file printed by kebab-update> .
```

Then reboot the phone. If the new kernel does not come up, put the phone in fastboot mode and `fastboot flash boot_a <that file>`.

`kebab-update` downloads the boot image and the modules of the same build, checks their sha256, the boot image header and every file in the modules tarball, unpacks the modules into a staging folder and swaps them into `/usr/lib/modules` (keeping the previous tree in `/var/lib/kebab/modules-backup/`, and putting it back if `depmod` fails), saves a copy of the current boot partition, writes the new image to the current slot (`boot_a` normally) with `dd`, reads it back and re-arms the slot with `qbootctl`. It never writes the other slot. The bootstrap runs the same script with `--from` on the files it was given.

## Local LLMs

The phone runs llama.cpp's `llama-server` on port 8080. It listens only on the phone itself (127.0.0.1) by default, because it has no authentication. To use it from other machines on your network, for example Open WebUI, run `echo LLAMA_HOST=0.0.0.0 > /etc/default/llama-server` and restart the service. Ling-3.0-tiny (Q4_0) on the four big CPU cores is the default at about 30 t/s generation. The Adreno 650 can run it through Vulkan too, at about 27 t/s.

Generation speed (tg64, t/s), before and after. "Before" is stock llama.cpp on the stock Armbian setup (GPU at 587 MHz) when this work started on 5 December 2026:

| Model | GPU before | GPU now | CPU before | CPU now |
|---|---|---|---|---|
| Ling-3.0-tiny Q4_0 | crashed on first token | 26.8 | 27.9 | 29.96 |
| LFM2.5-8B-A1B Q4_0 | 4.73 | 25.7 | 22.8 | 24.77 |
| Qwen3.5-9B Q4_0 | 2.0 | 4.96 (previous GPU build) | 4.7 | 5.16 |

Prompt processing now (pp512, t/s): Ling 86.9 GPU / 86.7 CPU, LFM2.5 75.1 / 61.4, Qwen3.5-9B 14.5 / 20.9 (GPU figure from the previous GPU build).

The GPU gains come from llama.cpp patches for Turnip on the Adreno 650 plus the higher GPU clock (925 MHz). The current GPU build no longer needs the `FD_DEV_FEATURES` setting and fixes a prefill accuracy bug in the repacked q4_0 expert matmuls; see the LLM notes. The CPU gains are smaller: an in-place state update for Ling, and for LFM2.5 a model file with a Q4_0 output head. The "before" CPU figures for LFM2.5 and Qwen used the earlier model files, so treat those two as approximate.

Memory bandwidth (LPDDR4X, about 29 GB/s measured) sets the ceiling for both. The patches are in `llm/patches/`. Build steps, the model recipe, perplexity checks and the Turnip pitfalls are in [docs/llm.md](docs/llm.md).

The screen shows a dashboard (`dash/`) with the server's speed, GPU load and clock, battery and temperatures. The Rust version draws straight to the framebuffer; a bash version is the fallback.

## Repository layout

| Path | What |
|---|---|
| `install.sh` | host-side installer: downloads, checks, flashes, then runs the bootstrap over USB |
| `bootstrap.sh` | first setup on the phone (password, modules, Wi-Fi, `kebab-firstboot`) |
| `update.sh` | on-phone kernel updater, installed as `kebab-update` |
| `firstboot/` | `kebab-firstboot`, firmware extraction, systemd units, modem tools |
| `kernel/` | patch series, `.config`, boot image and ramdisk scripts |
| `dash/` | the screen dashboard (Rust and bash) |
| `llm/patches/` | llama.cpp and Mesa patches |
| `docs/` | charging, modem and LLM notes |
| `CHANGELOG.md` | what changed in each release |
| `release/` | what goes in a GitHub release, how to build each file, and an optional custom root filesystem |

## Credits

This builds directly on other people's work:

- [oianmol/linux-omamobile](https://github.com/oianmol/linux-omamobile) by Anmol Verma: the `kebab-sm8250-7.2` kernel tree and OnePlus 8T device tree this kernel is based on.
- The upstream SM8250 effort, [sm8250-mainline](https://gitlab.com/sm8250-mainline/linux), and postmarketOS's [pmaports](https://gitlab.postmarketos.org/postmarketOS/pmaports) (`device-oneplus-kebab` and the SM8250 kernel).
- [jfbobier/Oneplus-8T-kebab-pmos-bringup](https://github.com/jfbobier/Oneplus-8T-kebab-pmos-bringup): the SDX55 kernel patches, `tqftpserv-sdx55`, `mhi_efs_sync`, `kebab-uim-provision`, the udev rules and the modem research this work started from. The two tools trace back to [royka1/Xiaomi-Apollo-pmOS-packages](https://github.com/royka1/Xiaomi-Apollo-pmOS-packages).
- [derekross/omamobile](https://github.com/derekross/omamobile) (issue #808) and [inumineq/omamobile-instantnoodlep](https://github.com/inumineq/omamobile-instantnoodlep): the overlay sink that lets a mainline DTB boot with the stock dtbo.
- [darknagel/oneplus-instantnoodlep-nura-unofficial](https://github.com/darknagel/oneplus-instantnoodlep-nura-unofficial) (OnePlus 8 Pro): USB PD, DSI and fastrpc patches.
- [minhtritt1996/lemonades-linux](https://github.com/minhtritt1996/lemonades-linux) (OnePlus 9R): the MP2650 charge-limit interface, the panel fix and the MHI channel fix.
- [Clap404/pmos-xiaomi-apollo](https://github.com/Clap404/pmos-xiaomi-apollo): the SDX55 bring-up on another SM8250 phone and the ModemManager patches.
- [armada-os/armada](https://github.com/armada-os/armada) and [ROCKNIX](https://github.com/ROCKNIX/distribution): SM8250 GPU tuning and GMU fixes.
- [naughtyGitCat/armbian-oneplus-kebab](https://github.com/naughtyGitCat/armbian-oneplus-kebab): Armbian on kebab notes.
- [Armbian](https://www.armbian.com/oneplus-kebab/): the `oneplus-kebab` board in [armbian/build](https://github.com/armbian/build), maintained by amazingfate. The root filesystem is Armbian's official image.
- [LineageOS/android_kernel_oneplus_sm8250](https://github.com/LineageOS/android_kernel_oneplus_sm8250): the reference for every MP2650 register value.
- Teguh Sobirin, for the mainline PM8150B charger driver.
- [linux-msm](https://github.com/linux-msm): `qrtr`, `tqftpserv` and [`qbootctl`](https://github.com/linux-msm/qbootctl).
- [llama.cpp](https://github.com/ggml-org/llama.cpp) and Mesa's Turnip driver.
- [faut2025/oneplus-ota-tracker](https://github.com/faut2025/oneplus-ota-tracker), for the stock OTA links the dtbo labels came from.
- [inclusionAI](https://huggingface.co/inclusionAI) for Ling-3.0-tiny and [bartowski](https://huggingface.co/bartowski) for the importance matrix.
- LlamaStash (MIT) for the dashboard's colours and card style, and JetBrains Mono (OFL) for its font.

## Licence

The kernel patches are GPL-2.0, like the kernel. `dash/kebab-dash` is MIT (with the font under the OFL). `firstboot/modem/kebab-uim-provision` comes from jfbobier's repo (GPL-2.0). Everything else (scripts, services, docs) is MIT, see `LICENSE`.
