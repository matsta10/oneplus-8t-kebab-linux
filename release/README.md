# Release files

Large files go in GitHub releases, not in git. `install.sh`, `bootstrap.sh` and `update.sh` find them by these names, through the release's `SHA256SUMS`.

The root filesystem is not part of a release. Users get Armbian's official image straight from Armbian, and `install.sh` checks it.

## v8

| File | sha256 | What it is |
|---|---|---|
| `kebab-boot-7.2.0-kebab-v8.img` | `3441cb16bcc711650b9d5a099e0c598b61aae512a870591049789be8904b167f` | boot image, kernel 7.2.0-kebab-v8 |
| `kebab-boot-7.2.0-kebab-v8-nomodem.img` | `0026d2a9446604877bb3a9476989cb5107b2119d05eabe01d3cc8022d567a28c` | same kernel, modem PCIe link disabled in the device tree; for `fastboot boot` if the phone freezes with the modem on |
| `modules-7.2.0-kebab-v8.tgz` | `e7df4e152a57fa25ec55046c43aa5495eab85318b6ecadf892be105bcebc131e` | kernel modules, tarball root `lib/` |
| `kebab-bootstrap-v8.tar.gz` | listed in `SHA256SUMS` | `bootstrap.sh`, `update.sh`, `firstboot/` and the bash dashboard, under `kebab/` |
| `SHA256SUMS` | | sha256 of the four files above |

The kernel and device tree are the ones running on the test phone, whose boot image (sha256 `16a49cc5…`) was built the same way. The released images differ only in the ramdisk: it now includes `umount`, prints how to reach the phone when the root filesystem cannot be mounted, and blanks Armbian's `abl_boot_partition_label` before the system starts. The ramdisk changes have not been booted on hardware yet.

The modules are the build that runs on the test phone, repacked without the `build` symlink that pointed into the build machine's source tree. The module files themselves are unchanged.

Both boot images carry the same tiny ramdisk: `kernel/minisw-init` as `/init`, eleven klibc programs from Debian's `klibc-utils` 2.0.14-1 (`cat`, `dmesg`, `ipconfig`, `ln`, `ls`, `mkdir`, `mount`, `run-init`, `sh`, `sleep`, `umount`) and the klibc library. Nothing else is in it.

## Building them

- Boot images and modules: `kernel/README.md`.
- Bootstrap bundle: `release/make-bundle.sh v8 <outdir>`.
- Checksums: in the output folder, `sha256sum kebab-boot-* modules-* kebab-bootstrap-* > SHA256SUMS`. Then put the sha256 of that `SHA256SUMS` into `pin_release` in `install.sh` and into the README's one-line bootstrap, in the same commit.
- Optional extras for `firstboot/prebuilt/` (picked up when present): `kebab-dash-rs` (`cd dash/kebab-dash && cargo build --release` on aarch64, Rust 1.85 or newer), and `tqftpserv-sdx55` and `mhi_efs_sync` (see `docs/modem.md`).

## Advanced: a custom root filesystem

Not needed for a normal install. If you want an image with the modules and this repo's files already inside, build Armbian yourself with the files in `release/userpatches/`:

```sh
git clone https://github.com/armbian/build && cd build
../release/make-overlay.sh "$PWD" ../modules-7.2.0-kebab-v8.tgz ../prebuilt   # prebuilt dir optional
./compile.sh build BOARD=oneplus-kebab BRANCH=current RELEASE=trixie \
    BUILD_MINIMAL=yes BUILD_DESKTOP=no KERNEL_CONFIGURE=no
```

`customize-image.sh` installs the modules under `/usr`, puts `firstboot/`, `update.sh` and the dashboard script in `/usr/local/share/kebab/`, and holds Armbian's kernel packages. Flash the result with `install.sh --armbian <name>` from a folder that already holds the image and its `.sha`, or with `fastboot flash userdata`. Armbian builds want a Linux host with loop devices; in a container that means a privileged one.
