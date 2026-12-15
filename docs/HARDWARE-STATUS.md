# Hardware status

Status after running `setup.sh` on a current Fedora kernel. "Firmware" means it works once `install-firmware.sh` has run.

| Hardware | UX3407QA (X Plus) | Notes |
|---|---|---|
| Keyboard, touchpad, lid switch | Works | |
| Display and brightness | Works | OLED and LCD variants |
| NVMe, USB-C, USB-A | Works | USB-A and DisplayPort alt mode need firmware |
| Battery info and charging | Firmware | Battery readings come from the ADSP |
| Speakers, microphones, headphone jack | Firmware | Also needs current `linux-firmware` and `alsa-ucm-conf` |
| Audio over HDMI and USB-C DisplayPort | `hdmi-audio.sh` | The kernel's device tree leaves the DisplayPort audio links out; `hdmi-audio.sh` adds them (the camera kernel has them built in) |
| Wi-Fi (WCN6855, ath11k) | Firmware | Needs the Asus board file |
| Bluetooth | Works | |
| GPU acceleration | Firmware | Fedora's `linux-firmware` usually has it already |
| Suspend | Works | Power use while asleep isn't as low as on Windows yet |
| Webcam (OV02C10) | Camera kernel | 1080p30 through libcamera/PipeWire; needs `install-camera.sh` (see [CAMERA.md](CAMERA.md)) |
| IR camera (HM1092) + face login | Camera kernel | Howdy face unlock for sudo and the lock screen; needs `install-camera.sh` |
| Hardware video decode | In progress | |
| TPM, embedded controller | Not supported | |

Based on upstream reports as of early 2026. Run `sudo ./hwtest.sh` to see the real state on your machine.
