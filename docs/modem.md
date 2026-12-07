# SDX55 modem

## Status

The 8T's modem is a separate Qualcomm SDX55 on the second PCIe link. It has no flash of its own: at power-on its bootloader waits for the host to send it firmware over the Sahara protocol.

On the kebab-v8 kernel, tested on one phone:

- The PCIe link comes up at boot (`17cb:0306` at `0002:01:00.0`) without the freeze earlier kernels had.
- Loaded by hand, the modem gets all its images over Sahara in about 6 s and reaches mission mode: QRTR node 3 publishes 41 services (NAS, WDS, UIM, voice, SMS and others).
- It stayed up for 21 minutes with no `ERRFATAL` or `SYS ERROR`.
- `qmicli` reports a valid IMEI and these capabilities: GSM 850/900E/1800/1900, WCDMA 800/850/900/1700/1900/2100, LTE bands 1, 2, 3, 4, 5, 7, 8, 12, 17, 18, 19, 20, 26, 34, 38, 39, 40, 41 (and 46), NR band 78. Networks: `gsm, umts, lte, 5gnr`.

Not tested: a SIM, putting the modem online, network registration, data, SMS and calls. The modem has never been set online. ModemManager needs a patched build to talk to this modem (see below), and that build is not part of the release. Treat the modem as a work in progress.

## What the stack is

| Piece | Where it comes from | Job |
|---|---|---|
| `mhi_pci_generic`, `mhi_sahara_modem` | kernel (`patches/0006`) | PCIe/MHI driver and the Sahara firmware loader |
| `tqftpserv-sdx55` | jfbobier/Oneplus-8T-kebab-pmos-bringup, `packages/tqftpserv-sdx55` | the modem's remote file system over QRTR, built to publish instance 3 (upstream tqftpserv publishes 1) |
| `mhi_efs_sync` | same repo, `packages/kebab-modem-tools` | hosts the modem's EFS. Runs in a safe mode that exports to `/var/lib/mhi-efs` and never writes a partition |
| `qrtr-ns` | Debian `qrtr-tools` | QRTR name service |
| `kebab-uim-provision` | same repo, `device/oneplus-kebab` | activates the SIM's provisioning session and, if `/etc/kebab-sim-pin` exists, verifies the PIN once, only when all 3 tries are left |
| udev rules | same repo plus our own | stop ModemManager probing the EFS port, which crashes the modem in about 2 s |

`rmtfs` is not needed. It serves modems that share memory with the SoC; the PCIe SDX55 uses TFTP over QRTR instead.

Build the two programs on an arm64 Debian trixie machine (or take them from the release):

```sh
apt install build-essential libqrtr-dev libzstd-dev
git clone https://github.com/jfbobier/Oneplus-8T-kebab-pmos-bringup kebab
cd kebab/packages/tqftpserv-sdx55
gcc -O2 -DHAVE_ZSTD -o tqftpserv-sdx55 tqftpserv.c translate.c zstd-decompress.c -I. -lqrtr -lzstd
cd ../kebab-modem-tools && gcc -O2 -o mhi_efs_sync mhi_efs_sync.c
install -m 755 ../tqftpserv-sdx55/tqftpserv-sdx55 mhi_efs_sync /usr/local/bin/
```

## The MCFG path fix

The modem asks for files under `/readonly/firmware/image/`. `tqftpserv-sdx55` looks for them next to the remoteproc firmware, in `/lib/firmware/qcom/sm8250/OnePlus/kebab/`. The carrier configuration (`modem_pr/mcfg/...`) lives on the phone's `modem_a` (or `modem_b`) partition. Without a link to it the modem's requests for `mcfg_hw/mbn_hw.dig` and similar are refused, and it reports no bands and no networks. With

```sh
ln -s /mnt/modemfw/image/modem_pr /lib/firmware/qcom/sm8250/OnePlus/kebab/modem_pr
```

in place (the service does this after mounting the partition read only), the band list above appears. An earlier idea was that serving the `mdm1oemnvbktmp` NV container as Sahara image 20 was what unlocked the bands. A run with each change on its own showed the link alone is enough; image 20 made no visible difference.

## Using it

All firmware comes from the phone's own partitions; nothing proprietary ships in this repo.

```sh
kebab-modem backup     # copies modem, EFS, NV and persist partitions to /root/modem-backup-*
kebab-modem install    # firmware from modem_<slot>, EFS images into /lib/firmware/sdx55m
kebab-modem start      # starts the services, loads MHI, waits for mission mode
kebab-modem status     # IMEI masked, bands, networks, SIM state
kebab-modem stop
```

The backup holds your IMEI and RF calibration. Copy it off the phone, keep it private and never post it. Nothing in this stack writes to `modem_*`, `mdm*`, `persist` or any other partition, and nothing should.

`kebab-modem enable` removes the kill switch and starts the modem at every boot. That has not been tested; the tested path is a manual `start` after boot.

## Kill switches

1. `/etc/modprobe.d/sdx55-killswitch.conf` (installed by default) blacklists `mhi_pci_generic` and `mhi_sahara_modem` and makes `mhi_net` a no-op. The PCIe link comes up but nothing talks to the modem until `kebab-modem start`.
2. If the phone ever freezes at boot with the modem link on, force a restart (power + volume up) and boot `kebab-boot-7.2.0-kebab-v8-nomodem.img` once with `fastboot boot`. It is the same kernel with the modem's PCIe controller disabled in the DTB.

## Next steps (not done)

- ModemManager 1.24 rebuilt with three patches from Clap404/pmos-xiaomi-apollo (`0002` mhi_net data ports for qcom-soc, `0003` QRTR bearer bind, `0004` QMAP multiplex), so it uses QMI over QRTR node 3.
- A SIM test: provisioning session, PIN, then online and registration.
- Data. lemonades-linux (OnePlus 9R) documents a download freeze at about 210 MB that its deeper download ring fixes. That change is not in this kernel yet.
