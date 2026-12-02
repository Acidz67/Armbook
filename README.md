# Zenbook A14 on Fedora

Get the Asus Zenbook A14 (Snapdragon X, **UX3407QA** and **UX3407RA**) fully working on Fedora: battery info, Wi-Fi, audio, GPU acceleration, and on the UX3407QA the webcam, the IR camera and Windows-Hello-style face login.

## Why this exists

Fedora's kernel already supports this laptop. What's missing is **firmware**: Qualcomm firmware files that Asus only ships inside its Windows drivers. Without them the audio DSP never starts. The battery readings and sound both run through that DSP, so both break. Wi-Fi also fails because the Wi-Fi chip has no calibration (board) file for this model.

This project pulls the firmware out of the official Asus driver packages **on your own machine** and installs it where Fedora looks for it. No firmware is stored in this repository, because Asus doesn't allow it to be redistributed.

## Quick start

You need an internet connection for the first run. The built-in Wi-Fi won't work yet, so use a USB Wi-Fi adapter, Ethernet, or USB tethering from a phone.

1. **Run the setup:**

   ```bash
   curl -fsSL https://raw.githubusercontent.com/Acidz67/Armbook/main/setup.sh | bash
   ```

   Or clone it first:

   ```bash
   git clone https://github.com/Acidz67/Armbook.git && cd Armbook && ./setup.sh
   ```

   This downloads the Asus "Qualcomm Board Support Package" for Windows (about 370 MB) straight from Asus. It checks the checksum when one is known, extracts the firmware and installs it.

2. **Reboot**, then check everything:

   ```bash
   sudo ./hwtest.sh
   ```

If the automatic download fails (Asus sometimes changes its site), see [docs/FIRMWARE.md](docs/FIRMWARE.md) for the manual way. It's one download.

## Cameras and face login (UX3407QA)

Fedora's kernel doesn't support the webcam or the IR camera yet. `install-camera.sh` builds a patched kernel that does, then sets up face login with [Howdy](https://github.com/boltgolt/howdy):

```bash
sudo ./install-camera.sh        # menu: kernel -> reboot -> Howdy -> register face -> face login
```

| Step | What happens |
|---|---|
| 1. Camera kernel | Builds Linux 7.2.11 plus the patches in `patches/kernel/` with your Fedora config (about 1–2 hours), adds a boot entry and optionally makes it the default. Reboot afterwards. |
| 2. Howdy | Builds Howdy 3 and dlib as RPMs for your Fedora, with a small reader for the IR camera's raw format. |
| 3. Register face | Runs `howdy add`. Three models in different light work best. |
| 4. Face login | Face unlock for `sudo` and the KDE lock screen (press Enter, look at the screen). Your password always still works. The login screen is unchanged. |
| 5. Webcam tuning | Optional libcamera tuning file for the webcam. |

Details, credits for the kernel patches and troubleshooting: [docs/CAMERA.md](docs/CAMERA.md).

## What's in here

| Script | What it does |
|---|---|
| `setup.sh` | One command: installs the needed Fedora packages, then runs `install-firmware.sh`. |
| `install-firmware.sh` | Downloads the Asus driver package (or uses ones you downloaded), unpacks it and installs the firmware your device tree asks for, plus the Wi-Fi board file. Adds it to the initramfs. `--dry-run` shows what it would do. |
| `hwtest.sh` | Checks firmware, DSPs, battery, Wi-Fi, Bluetooth, audio, camera, GPU, backlight, input, USB and suspend. Prints PASS, FAIL or WARN for each. `--report` saves a file you can attach to an issue. |
| `poweroff-check.sh` | Works out why "Shut down" restarts the laptop: reads how the last boot ended, checks pending updates, crash logs and the charger. `--try-psci` switches power-off to the PSCI path, `--undo` reverts it. |
| `uninstall.sh` | Removes everything `install-firmware.sh` added. |
| `install-camera.sh` | Cameras and face login: camera kernel, Howdy, face registration, PAM for sudo and the lock screen. `status` and `uninstall` too. |
| `build-kernel.sh` | Builds and installs the camera kernel (used by `install-camera.sh`). `--make-default`, `--remove`. Your Fedora kernels stay installed. |

## How it works

- `install-firmware.sh` reads the `firmware-name` entries from your running device tree (`/proc/device-tree`). So it installs exactly the files your kernel will request, at the exact paths, for either model.
- Files go to `/lib/firmware/updates/`. Fedora searches there first, and nothing installed by RPM packages gets overwritten. Every file is recorded in `/var/lib/zenbook-a14-fedora/manifest` for `uninstall.sh`.
- The DSPs can start before your root filesystem is mounted, so the firmware is also added to the initramfs through `/etc/dracut.conf.d/90-zenbook-a14.conf`.
- For Wi-Fi (UX3407QA, WCN6855 / ath11k), Fedora's `board-2.bin` has no entry for this laptop. The kernel then falls back to `board.bin`, so the script installs the Asus board file (`bdwlan_*_UX3407Q.elf`) under that name.

## Hardware status

See [docs/HARDWARE-STATUS.md](docs/HARDWARE-STATUS.md). In short: everything except the TPM and the embedded controller works once firmware is installed. The UX3407QA cameras work with the camera kernel from `install-camera.sh`.

## Help

[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) covers the common failures. When opening an issue, attach the output of `sudo ./hwtest.sh --report`.

## Credits

Built on the upstream kernel work for this laptop by Aleksandrs Vinarskis and others ([linux-x1e80100-zenbook-a14](https://github.com/alexVinarskis/linux-x1e80100-zenbook-a14)). The camera patches are by Bryan O'Donoghue (Linaro), Wenmeng Liu (Qualcomm), Jesse Casco, Kieran Bingham, Ramshouriesh and Jake Steinman. See [docs/CAMERA.md](docs/CAMERA.md) for which patch is whose. Face login uses [Howdy](https://github.com/boltgolt/howdy) and [dlib](http://dlib.net), with the Fedora packaging from the [principis/howdy-beta](https://copr.fedorainfracloud.org/coprs/principis/howdy-beta/) COPR. Firmware remains the property of Qualcomm and Asus.

**Built with Claude.** The scripts, the camera fixes (CAMSS start-failure cleanup, OV02C10 power sequencing, the HM1092 port to Purwa, the Howdy IR reader) and this documentation were written and tested on the laptop with [Claude Code](https://claude.com/claude-code), Anthropic's AI coding assistant, working with the repository owner. Patches written this way say so with a `Co-Authored-By: Claude` line. Please review anything before you rely on it, as with any community project.

## License

Scripts and docs are MIT licensed; see [LICENSE](LICENSE). Firmware isn't covered and isn't included.
