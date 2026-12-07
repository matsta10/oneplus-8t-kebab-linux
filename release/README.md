# Release artifacts

Large files go in GitHub releases, not in git. Each release has these files and one `SHA256SUMS` covering all of them. `install.sh` and `update.sh` find files by these names.

| File | Size (v8) | Required by | How to build |
|---|---|---|---|
| `kebab-boot-7.2.0-kebab-v8.img` | 15.6 MB | install, update | `kernel/README.md`. sha256 `16a49cc555ccbb099f9b6bbfacee09a7e91dd9f243bab0f841f4fd25eaea7ed1` |
| `kebab-boot-7.2.0-kebab-v8-nomodem.img` | 15.6 MB | recovery only | same kernel, modem PCIe disabled in the DTB (`kernel/README.md`). sha256 `3cd58e2234b4c4b41016e8be0f956734f86f3a1b1eb288e4c76093cd0a3d223d` |
| `modules-7.2.0-kebab-v8.tgz` | 22.6 MB | update, rootfs build | `kernel/README.md`. Root of the tarball is `lib/`. sha256 `9876f458691da4e84eb255854d72d16db54ce50fa2c848bb22e6ddd93c5dd10e` |
| `kebab-rootfs-trixie.img.xz` | about 1 GB (5.2 GB unpacked) | install | below |
| `kebab-dash-rs` | 1.2 MB | optional | `cd dash/kebab-dash && cargo build --release` on aarch64 (Rust 1.85 or newer) |
| `kebab-modem-tools-arm64.tar.gz` | small | optional | `tqftpserv-sdx55` and `mhi_efs_sync`, see `docs/modem.md` |
| `SHA256SUMS` | | everything | `sha256sum * > SHA256SUMS` |

The rootfs size is from the base Armbian image; the customised one should be close. No release file may contain a proprietary Qualcomm or OnePlus blob that Armbian does not already ship. DSP and modem firmware is copied from each phone's own partitions at first boot.

## Root filesystem

The rootfs is Armbian's OnePlus kebab board (Debian 13 trixie, minimal) built from [armbian/build](https://github.com/armbian/build) with this repo's `userpatches`. The build adds the kebab-v8 modules, puts `firstboot/`, the dashboard script and `update.sh` in `/usr/local/share/kebab/`, installs `python3`, `kbd`, `libqmi-utils`, `qbootctl` and `qrtr-tools`, and holds Armbian's own 6.18 kernel packages, which the boot image does not use.

```sh
git clone https://github.com/armbian/build && cd build
git checkout 908ba57            # the commit the tested image was built from
../release/make-overlay.sh "$PWD" ../modules-7.2.0-kebab-v8.tgz ../prebuilt   # prebuilt dir optional
./compile.sh build BOARD=oneplus-kebab BRANCH=current RELEASE=trixie \
    BUILD_MINIMAL=yes BUILD_DESKTOP=no KERNEL_CONFIGURE=no
cp output/images/*_minimal.rootfs.img.xz ../kebab-rootfs-trixie.img.xz
```

Armbian builds want a Linux host with loop devices. In a container that means a privileged one.

Before uploading, check the image:

- root's password is still Armbian's default `1234`, which Armbian forces you to change at first login, and `kebab-firstboot` refuses to run until it is changed;
- `/etc/ssh/ssh_host_*` does not exist (Debian creates new host keys on first boot);
- there is nothing in `/etc/netplan/` apart from Armbian's DHCP file, and no `/root/.ssh`.

```sh
sudo mount -o loop,ro kebab-rootfs-trixie.img /mnt
ls /mnt/etc/ssh/ssh_host_* /mnt/root/.ssh /mnt/etc/netplan 2>&1
sudo umount /mnt
```
