# Draft for LowEndTalk (not posted)

**Title:** OnePlus 8T as a tiny Linux server: Debian, mainline-based kernel, local LLM at ~30 t/s

---

I've had a OnePlus 8T running Debian 13 as a little always-on box for the last few days, and I've put the whole setup in a repo so anyone with an unlocked 8T can do the same: [link to repo]

**What it is.** An 8T (Snapdragon 865, 12 GB RAM on mine) running Armbian's official trixie image on a 7.2 kernel with a pile of patches for this phone. It boots from the normal boot partition with the stock bootloader, so there's no custom recovery or EDL involved. You run one script from a Linux or Mac box with `fastboot`: it downloads Armbian's image and my kernel, checks the hashes and the phone, shows you what it'll write and waits for you to type ERASE. A second run over the USB cable sets the password, installs the kernel modules and asks for your Wi-Fi.

I don't use Armbian's own boot image: it's built in an older format that this phone's bootloader (OxygenOS 14 firmware) won't start.

**What works on mine:**

- Wi-Fi, USB networking, USB-C Ethernet when the phone powers the adapter
- charging through the phone's real charger chip (an MP2650) at 1.1 A, 9 V USB PD, and a charge limit so it can sit at 80 % on the charger
- GPU (Adreno 650) through Mesa's Turnip Vulkan driver
- the screen shows a status dashboard and blanks itself after a minute
- the 5G modem boots and reports its bands, but I haven't tried a SIM yet, so no data or SMS

Cameras, audio, calls and fast charging don't work or haven't been tried. It's tested on one phone, so expect rough edges.

**Boot loops.** The usual way these installs go wrong is the A/B fallback: Linux never tells the bootloader the boot was good, so after a few boots it flips to the other slot, which still has Android, and you end up in Android recovery. Here the slot is marked good on every boot from the first one.

Honest caveat: I've built and checked every piece, and the kernel and services are what my phone runs, but I haven't yet wiped a phone and run the whole install from scratch.

**LLMs.** This is what I bought it for. llama.cpp's server on the four big cores does about 30 t/s generating with Ling-3.0-tiny (Q4_0), and about 26 t/s on the GPU. LFM2.5-8B-A1B is about 25 t/s either way. Memory bandwidth is the limit (LPDDR4X, about 29 GB/s measured), so the GPU only just catches the CPU on these mixture-of-experts models. Getting the GPU there took a stack of llama.cpp patches for Turnip on this GPU; they're in the repo with the numbers and the gotchas.

**Updates.** Kernel updates come from GitHub releases: `kebab-update` on the phone checks the hashes, keeps a backup, puts the old kernel in the other slot as a fallback and writes the new one. Everything else is plain `apt`.

Most of the hard work is other people's: Anmol Verma's kebab kernel tree, jfbobier's postmarketOS bring-up (the modem especially), the OnePlus 8 Pro and 9R ports, postmarketOS and Armbian. Credits with links are in the README.

Happy to answer questions. If you've got an 8T with a different model number (I've only tried project 19805), I'd like to hear whether it boots.
