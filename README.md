# Mainline Linux on the OnePlus 8T (kebab)

Debian 13 (trixie, via Armbian) on a 7.2 mainline-based kernel, for running an unlocked OnePlus 8T as a small always-on server. It boots from the phone's normal boot partition, keeps the stock bootloader and overlays, and installs with one script from a Linux or Mac computer.

This came out of turning one 8T into a local LLM box. Everything here has been tested on that one phone. Treat it as a hobby project, not a product.

## Hardware

**OnePlus 8T (codename kebab) only.** Model numbers KB2001, KB2003, KB2005 and KB2007. KB2007 (T-Mobile) is hard to bootloader-unlock.

It is not for the OnePlus 8 (instantnoodle) or the 8 Pro (instantnoodlep). Those share the SoC but have different boards, and the device tree here is kebab's.

The tested phone reports project 19805 and runs OxygenOS 14 firmware. The boot image is built to accept the stock overlays from both OxygenOS 13.1 (KB2001 13.1.0.583) and 14 (KB2001 14.0.0.1311). The overlay table also has two other kebab project ids, 20809 and 20828; phones with those have not been tested.

## What works

| Area | State |
|---|---|
| Boot | From `boot_a` with the stock `dtbo`, root filesystem on `userdata`. Same kernel in both slots |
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

- The full install (`install.sh`, `kebab-firstboot`, `update.sh`) has not yet been run end to end on a wiped phone. Each piece was checked separately, and `install.sh --dry-run` works. Prebuilt images will go up as a release once that test is done.
- Calls, SMS and mobile data (see the modem doc for what is missing).
- Cameras.
- Audio has not been set up or tested.
- Fast charging (65 W Warp). Charging is capped at 1.1 A by design.
- Suspend. The phone is meant to stay on; nothing here has been tested with suspend.
- The fix for a USB-C port stuck in source role after unplugging an adapter has not been confirmed on hardware. A manual reset is in the charging doc.
- Bluetooth has not been tested.
- Starting the modem automatically at boot has not been tested; the tested path is starting it by hand.

## Install

You need:

- an unlocked 8T (below);
- a Linux or macOS computer with Android platform-tools (`fastboot`) and `xz`;
- a USB-C data cable;
- the release files: `kebab-boot-7.2.0-kebab-v8.img`, `kebab-rootfs-trixie.img.xz` and `SHA256SUMS`.

**Installing erases everything on the phone and Android will be gone.** To go back to Android later, OnePlus's MSM Download Tool restores stock firmware.

### 1. Unlock the bootloader

On Android: Settings > About phone, tap the build number until Developer options appear, then turn on OEM unlocking and USB debugging there. Then:

```sh
adb reboot bootloader
fastboot oem unlock        # confirm on the phone; this wipes it
```

### 2. Run the installer

Put the phone in fastboot mode (it is already there after unlocking; otherwise hold volume up + volume down + power) and connect it. In the folder with the release files:

```sh
./install.sh --dry-run     # checks everything, writes nothing
./install.sh
```

The script:

1. checks for `fastboot` and `xz`;
2. checks the sha256 of the boot image and the root filesystem against `SHA256SUMS`;
3. checks the phone: platform `kona`, bootloader unlocked, two slots, a 96 MiB `boot_a`. Fastboot cannot tell an 8T from other kona phones, so it also asks for the model number;
4. shows exactly what it will write and waits until you type `ERASE`;
5. unpacks the root filesystem to a temporary file;
6. flashes the boot image to `boot_a` and `boot_b`, the root filesystem to `userdata`, makes the current slot active again and reboots.

It never touches `dtbo`, `vbmeta`, `recovery`, the modem partitions or `persist`.

On macOS, large `fastboot` transfers sometimes fail with IOKit errors (`e00002ed` and similar). If that happens, use another cable or port, or a Linux computer, and run the script again.

### 3. First boot

The first boot takes a minute or two. Leave the cable in; the phone appears as a USB network adapter.

```sh
ssh root@172.16.42.1         # password 1234; you must change it straight away
kebab-firstboot
```

`kebab-firstboot`:

- checks the phone's project id;
- refuses to continue while root still has the default password, then turns off Armbian's console autologin;
- copies the DSP and video firmware from the phone's own modem partition into place (no firmware ships in this repo);
- installs the boot-slot service, GPU clock cap, screen blanking, power key setting and dashboard;
- installs the LLM server units and the modem tools without enabling the modem;
- asks for your Wi-Fi network and password and writes `/etc/netplan/30-wifi.yaml` (or copy `firstboot/etc/30-wifi.yaml.example` there yourself).

If you plan to use the modem, run `kebab-modem backup` next and copy the result off the phone. It holds your IMEI and RF calibration, so keep it private.

## Why it does not end up in recovery

The 8T is an A/B phone. The bootloader (ABL) counts boots of a slot that has not been marked successful. When the count runs out it marks that slot unbootable and switches to the other one. On a phone that used to run Android, the other slot still has Android's kernel, which cannot find its data partition and drops into Android recovery. That is the boot loop people hit.

This setup avoids it in two ways:

- `mark-boot-successful.service` runs `qbootctl -m` on every boot, so the running slot is always marked good;
- both `boot_a` and `boot_b` hold the Linux kernel, so a fallback still boots Linux.

`qbootctl` with no arguments shows the state of both slots.

## If it does not boot

- **Force a restart:** hold power + volume up.
- **Fastboot mode:** hold volume up + volume down + power.
- **Black screen with the modem link on:** from fastboot, `fastboot boot kebab-boot-7.2.0-kebab-v8-nomodem.img` starts the same kernel once without the modem PCIe link. It writes nothing.
- **Root filesystem will not mount:** the ramdisk does not reboot; it starts USB networking at 172.16.42.1 so you can see the phone is alive. Re-run `install.sh`.
- **A kernel update went wrong:** the previous kernel is in the other slot. `fastboot set_active b` (or `a`) and reboot, or restore the backup that `kebab-update` saved in `/var/lib/kebab/boot-backup/`.

## Updates

Userspace is normal Debian: `apt update && apt full-upgrade`. Armbian's own 6.18 kernel packages are held, because the boot image does not use them.

Kernel updates come from this repo's GitHub releases. On the phone:

```sh
kebab-update --dry-run
kebab-update               # or: kebab-update <tag>
reboot
```

`kebab-update` downloads the boot image and modules, checks their sha256, saves a copy of the running boot partition, installs the modules under `/usr/lib/modules`, copies the old kernel to the other slot, writes the new one to the current slot (`boot_a` normally) with `dd`, reads it back and re-arms the slot with `qbootctl`. If the new kernel never comes up, ABL falls back to the old one after its retries run out.

## Local LLMs

The phone runs llama.cpp's `llama-server` on port 8080. Ling-3.0-tiny (Q4_0) on the four big CPU cores is the default at about 30 t/s generation. The Adreno 650 can run it through Vulkan too, at about 26 t/s.

Generation speed (tg64, t/s), before and after. "Before" is stock llama.cpp on the stock Armbian setup (GPU at 587 MHz) when this work started on 5 December 2026:

| Model | GPU before | GPU now | CPU before | CPU now |
|---|---|---|---|---|
| Ling-3.0-tiny Q4_0 | crashed on first token | 25.66 | 27.9 | 29.96 |
| LFM2.5-8B-A1B Q4_0 | 4.73 | 24.96 | 22.8 | 24.77 |
| Qwen3.5-9B Q4_0 | 2.0 | 4.96 | 4.7 | 5.16 |

Prompt processing now (pp512, t/s): Ling 74.9 GPU / 86.7 CPU, LFM2.5 70.1 / 61.4, Qwen3.5-9B 14.5 / 20.9.

The GPU gains come from llama.cpp patches for Turnip on the Adreno 650 plus the higher GPU clock (925 MHz). The CPU gains are smaller: an in-place state update for Ling, and for LFM2.5 a model file with a Q4_0 output head. The "before" CPU figures for LFM2.5 and Qwen used the earlier model files, so treat those two as approximate.

Memory bandwidth (LPDDR4X, about 29 GB/s measured) sets the ceiling for both. The patches are in `llm/patches/`. Build steps, the model recipe, perplexity checks and the Turnip pitfalls are in [docs/llm.md](docs/llm.md).

The screen shows a dashboard (`dash/`) with the server's speed, GPU load and clock, battery and temperatures. The Rust version draws straight to the framebuffer; a bash version is the fallback.

## Repository layout

| Path | What |
|---|---|
| `install.sh` | host-side installer (fastboot) |
| `update.sh` | on-phone kernel updater, installed as `kebab-update` |
| `firstboot/` | `kebab-firstboot`, firmware extraction, systemd units, modem tools |
| `kernel/` | patch series, `.config`, boot image and ramdisk scripts |
| `dash/` | the screen dashboard (Rust and bash) |
| `llm/patches/` | llama.cpp and Mesa patches |
| `docs/` | charging, modem and LLM notes |
| `release/` | what goes in a GitHub release and how to build each file |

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
- [Armbian](https://www.armbian.com/oneplus-kebab/): the `oneplus-kebab` board in [armbian/build](https://github.com/armbian/build), maintained by amazingfate, which the root filesystem is built from.
- [LineageOS/android_kernel_oneplus_sm8250](https://github.com/LineageOS/android_kernel_oneplus_sm8250): the reference for every MP2650 register value.
- Teguh Sobirin, for the mainline PM8150B charger driver.
- [linux-msm](https://github.com/linux-msm): `qrtr`, `tqftpserv` and [`qbootctl`](https://github.com/linux-msm/qbootctl).
- [llama.cpp](https://github.com/ggml-org/llama.cpp) and Mesa's Turnip driver.
- [faut2025/oneplus-ota-tracker](https://github.com/faut2025/oneplus-ota-tracker), for the stock OTA links the dtbo labels came from.
- [inclusionAI](https://huggingface.co/inclusionAI) for Ling-3.0-tiny and [bartowski](https://huggingface.co/bartowski) for the importance matrix.
- LlamaStash (MIT) for the dashboard's colours and card style, and JetBrains Mono (OFL) for its font.

## Licence

The kernel patches are GPL-2.0, like the kernel. `dash/kebab-dash` is MIT (with the font under the OFL). `firstboot/modem/kebab-uim-provision` comes from jfbobier's repo (GPL-2.0). Everything else (scripts, services, docs) is MIT, see `LICENSE`.
