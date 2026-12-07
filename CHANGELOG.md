# Changelog

## v8.1 (7 December 2026)

### USB-C OTG fix

On v8, a USB device powered by the phone, such as a USB-C Ethernet adapter, was dropped about half a second after it came up and then reconnected, over and over. The Type-C driver rewrote the controller's role register when the advertised current changed after VBUS was already on. That restarted the controller's state machine, which then waited for VBUS to drop to 0 V before it would report the device as attached. The MP2650 kept VBUS at 5 V, so the detach poll saw nothing attached and dropped the device, and a real unplug raised no interrupt. v8.1 leaves the role register alone in that case.

Tested on the phone with the v8.1 kernel: an r8153 Ethernet adapter enumerates and stays up, an unplug is detected, the USB network to a Mac works, and the phone charges from a 9 V PD charger at about 1.05 A.

Not tested: a USB PD power-role swap from sink to source still writes the register and may still hit the problem.

### MP2650 charger driver

Fixes from review of the same driver for Armbian:

- a failed register read on the stop path now counts as "not stopped": the driver retries once, then latches a fault;
- OTG only starts once charging is confirmed off; if enabling the boost fails, the driver undoes it and resumes its normal charge control;
- on unbind the driver turns charging off before the chip's watchdog, and leaves the watchdog on if it cannot confirm the stop;
- `health` reports `Over voltage` only for a pack over-voltage, and `Unspecified failure` for other faults.

### Kernel release and files

- The kernel release string is still `7.2.0-kebab-v8`, so the modules stay in `/usr/lib/modules/7.2.0-kebab-v8`. Only the MP2650 module changed; the kernel's module symbol table is the same as v8's, and so is the device tree.
- Release files are named after the build: `kebab-boot-7.2.0-kebab-v8.1.img`, `kebab-boot-7.2.0-kebab-v8.1-nomodem.img` and `modules-7.2.0-kebab-v8.1.tgz`. `kebab-update` reads the kernel release from inside the modules tarball.
- The boot images use the same ramdisk as the v8 release (with `umount`, the `armbianEnv.txt` step and the single USB controller bind). The kernel and device tree are the ones tested on the phone, but the phone itself still boots them with its older ramdisk, so this ramdisk has not been booted on hardware yet.
- `kernel/patches/0005` stops the detach poll with `disable_delayed_work_sync()` at port stop, so a late callback cannot queue it again. The released v8.1 kernel was built just before that one-line change and still uses `cancel_delayed_work_sync()` there.

### Updating from v8

The `kebab-update` installed by v8 cannot read the v8.1 file names, so get the new scripts first. On the phone, as root:

```sh
mkdir -p /root/v8.1 && cd /root/v8.1
curl -fL --remote-name-all https://github.com/matsta10/oneplus-8t-kebab-linux/releases/download/v8.1/{SHA256SUMS,kebab-boot-7.2.0-kebab-v8.1.img,modules-7.2.0-kebab-v8.1.tgz,kebab-bootstrap-v8.1.tar.gz}
echo "2e0ff6ccf1cc8513deb7a3222a3564510a8a8523d8813dd223b96cc962754be9  SHA256SUMS" | sha256sum -c && sha256sum -c --ignore-missing SHA256SUMS
tar xzf kebab-bootstrap-v8.1.tar.gz && cp -R kebab/. /usr/local/share/kebab/
kebab-firstboot                          # installs the new kebab-update and service files
kebab-update --force --from /root/v8.1
```

`--force` is needed because the kernel release string does not change. That is safe for this update: the v8.1 modules are v8's with the fixed MP2650 module. Copy the boot backup that `kebab-update` prints to your computer before rebooting. A fresh install with `install.sh` uses v8.1 by default.

### Local LLMs on the GPU

The GPU build now has `llm/patches/gpu-11` to `gpu-14`:

- the GPU server no longer needs `FD_DEV_FEATURES=supports_double_threadsize=0`. llama.cpp asks Turnip for wave64 per pipeline instead, and its own subgroup kernels are back;
- a prefill accuracy fix: the batched matmul for repacked q4_0 expert weights accumulated in f16. The symptom was a prefill perplexity that was too low (LFM2.5 at `-ub 256`: 13.94 against 14.49 for single-token decode). It is now 14.46;
- generation is about 25.7 t/s for LFM2.5 and 26.8 t/s for Ling-3.0-tiny, and prompt processing about 75 and 87 t/s.

## v8 (7 December 2026)

First release: kernel 7.2.0-kebab-v8, installer for Armbian's official root filesystem, bootstrap and first-boot setup.
