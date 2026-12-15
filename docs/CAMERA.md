# Cameras and face login (UX3407QA)

The Zenbook A14 UX3407QA (Snapdragon X, X1P42100 "Purwa") has two cameras:

| Camera | Sensor | Bus | Status with this repo |
|---|---|---|---|
| Webcam | OmniVision OV02C10, 1928×1092 @ 30 fps | CCI1 → CSIPHY4 | Works in any libcamera/PipeWire app (Firefox, KDE camera, video calls) |
| IR camera | Himax HM1092, 648×368 mono NIR @ 30 fps, PM8550 IR LED | CCI0 → CSIPHY0 | Works for Howdy face login. Not a normal app camera |

Fedora's kernel doesn't support either one yet. `install-camera.sh` builds a kernel that does, then sets up Howdy for face login, similar to Windows Hello.

## Install

```bash
sudo ./install-camera.sh          # menu
```

1. **Camera kernel** (about 1–2 h build). Downloads Linux `patches/kernel/BASE_VERSION` from kernel.org and checks its sha256. Applies the 34 patches in `patches/kernel/` and builds with your Fedora config plus `config.fragment`. Installs it as `<version>-zenbookcam` with its own boot entry, which carries the right device tree. Your Fedora kernels stay installed. **Reboot into it.**
2. **Howdy.** Downloads the Howdy 3 beta source RPM ([principis/howdy-beta](https://copr.fedorainfracloud.org/coprs/principis/howdy-beta/) COPR) and dlib from PyPI, checking each sha256. Builds them as RPMs for your Fedora and Python, adds the IR camera reader, installs them and configures `/etc/howdy/config.ini`.
3. **Register your face.** Runs `howdy add`. Three models in different light work best.
4. **Face login.** Adds `auth sufficient pam_howdy.so` to `/etc/pam.d/sudo` and `/etc/pam.d/kde` (the lock screen). A face match unlocks; anything else falls through to your password. The SDDM login screen isn't changed, so KDE Wallet still unlocks with your password at login.
5. **Webcam tuning** (optional). Installs a libcamera tuning file for the OV02C10: black level and a colour matrix.

`sudo ./install-camera.sh status` shows what is set up. `sudo ./install-camera.sh uninstall` reverses everything. The PAM files are restored from `*.pre-howdy` backups.

**Lock screen:** press Enter with the password box empty while looking at the screen.

## What the kernel patches do

| Patches | What | Source |
|---|---|---|
| 0001–0016 | CAMSS PHY API, MIPI CSI-2 D-PHY driver, X1E80100 camera device tree | Bryan O'Donoghue (Linaro), on the mailing list |
| 0017–0021 | CAMSS CSID/VFE routing fixes | Bryan O'Donoghue, Jesse Casco |
| 0022–0024 | X1P42100 (Purwa) CAMSS support, Purwa clock fixes | Wenmeng Liu (Qualcomm), Ramshouriesh |
| 0025 | Device-tree macros for video interface devices | Kieran Bingham |
| 0026–0027 | A14 OV02C10 wiring, CSIPHY lane numbering fix | this project |
| 0028 | CAMSS: stop already-started blocks when the pipeline fails to start. Before this, one failure left the camera stuck until reboot | this project |
| 0029 | OV02C10: runtime-PM autosuspend, minimum power-off time, retry the mode write. Fixes `cci timeout` / `failed to set mode` when apps restart the camera quickly | this project |
| 0030–0032 | HM1092 driver (v8) | Ramshouriesh, Jake Steinman |
| 0033–0034 | HM1092 build fixes for 7.2, IR LED strobe while streaming, A14 Purwa wiring (CCI0 @0x24, CSIPHY0, MCLK0 19.2 MHz, l7m/l4m, PM8550 flash channel 4) | this project, based on the A14 HM1092 series |
| 0035 | A14 DisplayPort/HDMI audio links (same as the T14s) | this project |

## How the IR camera reaches Howdy

CAMSS's raw IR output only delivers MIPI-packed 10-bit greyscale (`Y10P`), which OpenCV and ffmpeg can't read. `camera/howdy/camss_ir_reader.py` is a small Howdy recorder (`recording_plugin = camss_ir`) that:

1. links `hm1092 → msm_csiphy0 → msm_csid3 → msm_vfe1_rdi0` with `media-ctl`
2. sets the sensor exposure and gain
3. streams with `v4l2-ctl --stream-to=-` and unpacks Y10P to 8-bit greyscale for Howdy

The camera only runs while Howdy is checking a face. There's no loopback device and no background service. A udev rule gives the video node a stable name, `/dev/howdy-ir`.

The IR LED is a PMIC flash channel with a hardware safety timeout, so the driver fires 50 ms pulses 10 times a second. Frames taken while it's off are dark; Howdy skips them (`dark_threshold = 95`).

## Troubleshooting

- **`howdy test` says the recorder isn't supported:** expected, because that command only works with OpenCV. Use `python3 camera/howdy/howdy-debug.py $USER` instead. It prints, for each frame, the darkness, the faces found and the match distance; under 0.35 is a match.
- **Not recognised:** add more models (`sudo howdy add`) in the light you usually sit in. If faces are found but the distances are high, the models were taken in very different light.
- **IR camera missing:** `journalctl -k -b | grep -iE 'hm1092|cci'`. `cat /sys/class/video4linux/v4l-subdev*/name` should list `hm1092 …` and `ov02c10 …`.
- **Webcam stops working after an app crash:** reload the modules: `sudo modprobe -r qcom_camss ov02c10 && sudo modprobe qcom_camss && sudo modprobe ov02c10`
- **Raw IR capture by hand:** `camera/tools/ir-setup.sh`, then `v4l2-ctl -d /dev/howdy-ir --stream-mmap --stream-count=30 --stream-to=ir.raw`, then convert one frame with `camera/tools/y10p2pgm.py ir.raw out.pgm 648 368 816 -1`.

## Limits

- Only the UX3407QA (X1P42100) is wired up. The UX3407RA (X1E80100) needs its own device-tree changes.
- The camera kernel is pinned to one upstream version. Fedora kernel updates don't replace it, but they also don't include the cameras.
- Hands-free unlock: Plasma 6.8's lock screen has a non-interactive `kde-face` PAM service. Pointing it at Howdy should unlock without pressing Enter, but this hasn't been tested yet.
