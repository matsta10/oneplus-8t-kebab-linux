# Kernel 7.2.0-kebab-v8

The kernel is Anmol Verma's OnePlus 8T tree ([oianmol/linux-omamobile](https://github.com/oianmol/linux-omamobile), branch `kebab-sm8250-7.2`, commit `7921e86b5`, tag `kebab-v1-20261129`) plus the six patches in `patches/`. Applying them to that commit reproduces the touched files of the tree the released image was built from, byte for byte.

| Patch | What it does |
|---|---|
| `0001-arm64-dts-kebab-board` | sm8250 GPU OPPs from 305 to 925 MHz with ACD; kebab board: GPU interconnect, i2c5 and the MP2650 node, connector `vbus-supply`, 5 V/3 A + 9 V/2 A sink PDOs, pcie2 with MBI and the modem GPIO states |
| `0002-drm-msm-gpu-and-panel` | a650 GMU/HFI fixes, ACV bcms, msm_gem lock order, DSI 7nm PLL fixes, fbdev flag, amb655x panel prepare/unprepare |
| `0003-fastrpc-soc-interconnect` | fastrpc fixes for the v66 DSPs, `qcom,kona` compatibles, writable interconnect debugfs client (root only) |
| `0004-regulator-mp2650` | new MP2650 driver: OTG boost regulator and a conservative 2S charger (`mp2650-charger`) |
| `0005-typec-tcpm-kebab` | USB PD on kebab, PR_SWAP fixes, a poll that frees a port stuck in source role |
| `0006-mhi-sdx55-modem` | SDX55 support: Sahara v2 loader, fusion profile, `no_m3`, EFS port, channel config re-program |

`config-7.2.0-kebab-v8` is the full `.config`. `CONFIG_LOCALVERSION` is `-kebab-v8`, so modules land in their own directory.

## Build

On an aarch64 Debian host (or cross-compile with `ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-`):

```sh
git clone -b kebab-sm8250-7.2 https://github.com/oianmol/linux-omamobile linux
cd linux && git checkout 7921e86b5
git apply ../kernel/patches/*.patch
cp ../kernel/config-7.2.0-kebab-v8 .config
make olddefconfig
make -j"$(nproc)" Image.gz modules dtbs
make INSTALL_MOD_PATH="$PWD/mods" INSTALL_MOD_STRIP=1 modules_install
tar czf modules-7.2.0-kebab-v8.tgz -C mods lib      # tarball root must be lib/
```

## Boot image

```sh
kernel/build-minisw.sh minisw.cpio.gz
kernel/build-bootimg.sh linux/arch/arm64/boot/Image.gz \
    linux/arch/arm64/boot/dts/qcom/sm8250-oneplus-kebab.dtb minisw.cpio.gz kebab-boot-7.2.0-kebab-v8.img
```

`build-bootimg.sh` with the released `Image.gz` and the released ramdisk gives an image with sha256 `16a49cc555ccbb099f9b6bbfacee09a7e91dd9f243bab0f841f4fd25eaea7ed1`, the same as the release. A freshly built ramdisk has the same files but different cpio timestamps, so its image hash differs.

Three things about the image matter on this phone:

- **The stock dtbo stays.** ABL applies OnePlus's overlay from `dtbo_a`/`dtbo_b` to whatever DTB it boots. The script adds `oplus,dtsi_no = <0x4d5d>` and `oplus,pcb_range = <0 0x38>` (copied from the stock 19805 base DTB) and an `/oplus-sink` node with one disabled child per label in `sink-labels.txt`, plus a `__symbols__` table pointing each label there. The overlay then applies into a subtree nothing probes. `sink-labels.txt` is the union of the labels used by every dtbo entry of OxygenOS KB2001 13.1.0.583 and 14.0.0.1311. The recipe comes from the OnePlus 8 Pro port (derekross/omamobile#808, inumineq/omamobile-instantnoodlep).
- **No `root=`.** `minisw-init` mounts the partition named `userdata` and switches to it. If that fails it starts a USB network gadget at 172.16.42.1 and waits, rather than rebooting. Without `root=` ABL appends `rootwait ro init=/init`, which this ramdisk ignores.
- **Header v2, page size 4096**, kernel under 48 MB.

A second image with the modem PCIe link switched off (`kebab-boot-7.2.0-kebab-v8-nomodem.img`) is the same kernel with `/soc@0/pcie@1c10000` and `/soc@0/phy@1c16000` set to `disabled` in the DTB:

```sh
fdtput -t s kebab.dtb /soc@0/pcie@1c10000 status disabled
fdtput -t s kebab.dtb /soc@0/phy@1c16000 status disabled
```

## Modules

Install them under `/usr`, never with `tar -C /`. The rootfs is merged-usr, `/lib` is a symlink to `usr/lib`, and GNU tar without `--keep-directory-symlink` replaces it with a real directory. After that no program can find its libraries.

```sh
tar xzf modules-7.2.0-kebab-v8.tgz -C /usr && depmod -a 7.2.0-kebab-v8
```
