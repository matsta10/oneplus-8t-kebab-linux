# Release files

Large files go in GitHub releases, not in git. `install.sh`, `bootstrap.sh` and `update.sh` find them by these names, through the release's `SHA256SUMS`.

The root filesystem is not part of a release. Users get Armbian's official image straight from Armbian, and `install.sh` checks it.

## v8.1

| File | sha256 | What it is |
|---|---|---|
| `kebab-boot-7.2.0-kebab-v8.1.img` | `d09774464c4e541f773a6bd7559bbb199b90eeb8eef408c557ce54772b4fd546` | boot image: v8.1 kernel (OTG fix), same device tree |
| `kebab-boot-7.2.0-kebab-v8.1-nomodem.img` | `6607655cf7bdcfca958ac72ca0b50a48a27d6fa9ce434148d7e7be446be9643b` | same, modem PCIe link disabled |
| `modules-7.2.0-kebab-v8.1.tgz` | `ae1d76cb06d1a4ede187c4f01e31c8d7c70288d62ecb5eb6966f77e1fd1faef5` | v8's modules with the review-fixed MP2650 module; still under `lib/modules/7.2.0-kebab-v8/` |
| `kebab-bootstrap-v8.1.tar.gz` | `cd5c5325f625fcd05404e5de31553259e3f21282e344c5cad629d8eee276253e` | bootstrap bundle |
| `SHA256SUMS` | | sha256 of the four files above; its own sha256 is pinned in `install.sh` |

File names carry the build label (`7.2.0-kebab-v8.1`); the kernel release (`uname -r`) stays `7.2.0-kebab-v8`, and `update.sh` reads it from the tarball. The boot images were built with `kernel/build-bootimg.sh` from the v8.1 `Image.gz` (sha256 `63f711b0e006c891526fcdf375efa897f7bf886f9cb236d96133adfb128c01af`), the kernel-built DTB (the result matches v8's, `b1de8b47…`) and the v8 release ramdisk. Given the phone's older ramdisk instead, the same script rebuilds the image the test phone runs (`b276914f…`) byte for byte. The MP2650 module is the one loaded on the test phone (md5 `0bdf359a2b84d3396d222c9d90a28f18`). See `CHANGELOG.md` for what was tested.

## v8

| File | sha256 | What it is |
|---|---|---|
| `kebab-boot-7.2.0-kebab-v8.img` | `db45ee78f195fde040c22812609ca1f549fa75420288dacbda0374461933fd07` | boot image, kernel 7.2.0-kebab-v8 |
| `kebab-boot-7.2.0-kebab-v8-nomodem.img` | `8fa275cea9cb2b5383b5c190a084a80b11bb8ff1793c926aab2ef2745c1c7294` | same kernel, modem PCIe link disabled in the device tree; for `fastboot boot` if the phone freezes with the modem on |
| `modules-7.2.0-kebab-v8.tgz` | `e7df4e152a57fa25ec55046c43aa5495eab85318b6ecadf892be105bcebc131e` | kernel modules, tarball root `lib/` |
| `kebab-bootstrap-v8.tar.gz` | listed in `SHA256SUMS` | `bootstrap.sh`, `update.sh`, `firstboot/` and the bash dashboard, under `kebab/` |
| `SHA256SUMS` | | sha256 of the four files above |

The kernel and device tree are the ones running on the test phone, whose boot image (sha256 `16a49cc5…`) was built the same way. The released images differ only in the ramdisk: it now includes `umount`, blanks Armbian's `abl_boot_partition_label` before the system starts, binds exactly one USB controller in its fallback mode, tells a failed mount apart from a missing `/sbin/init`, and prints how to reach the phone in that mode. The v8 and v8.1 release images, with this ramdisk, were both RAM-booted on the test phone before release.

The modules are the build that runs on the test phone, repacked without the `build` symlink that pointed into the build machine's source tree. The module files themselves are unchanged.

Both boot images carry the same tiny ramdisk: `kernel/minisw-init` as `/init`, eleven klibc programs from Debian's `klibc-utils` 2.0.14-1 (`cat`, `dmesg`, `ipconfig`, `ln`, `ls`, `mkdir`, `mount`, `run-init`, `sh`, `sleep`, `umount`) and the klibc library. Nothing else is in it.

## Building them

- Boot images and modules: `kernel/README.md`.
- Bootstrap bundle: `release/make-bundle.sh <tag> <outdir>`.
- Checksums: in the output folder, `sha256sum kebab-boot-* modules-* kebab-bootstrap-* > SHA256SUMS`. Then put the sha256 of that `SHA256SUMS` into `pin_release` in `install.sh` and into the README's one-line bootstrap, in the same commit.
- Optional extras for `firstboot/prebuilt/` (picked up when present): `kebab-dash-rs` (`cd dash/kebab-dash && cargo build --release` on aarch64, Rust 1.85 or newer), and `tqftpserv-sdx55` and `mhi_efs_sync` (see `docs/modem.md`).

## Advanced: a custom root filesystem

Not needed for a normal install. If you want an image with the modules and this repo's files already inside, build Armbian yourself with the files in `release/userpatches/`:

```sh
git clone https://github.com/armbian/build && cd build
../release/make-overlay.sh "$PWD" ../modules-7.2.0-kebab-v8.tgz
./compile.sh build BOARD=oneplus-kebab BRANCH=current RELEASE=trixie \
    BUILD_MINIMAL=yes BUILD_DESKTOP=no KERNEL_CONFIGURE=no
```

`customize-image.sh` installs the modules under `/usr`, puts `firstboot/`, `update.sh` and the dashboard script in `/usr/local/share/kebab/`, and holds Armbian's kernel packages. To flash the result, copy the image and its `.sha` into a download folder and point the installer at it: `./install.sh --dir <folder> --armbian <image file name>`. Armbian builds want a Linux host with loop devices; in a container that means a privileged one.

## Known limitations

- `kernel/build-minisw.sh` downloads Debian's `klibc-utils` and `libklibc` packages over HTTPS from deb.debian.org but does not verify them against Debian's signed package lists.
- The LLM server units run llama-server as root. They listen only on 127.0.0.1 by default; a separate unprivileged user is not set up.
