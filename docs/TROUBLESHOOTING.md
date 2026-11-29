# Troubleshooting

Start with `sudo ./hwtest.sh`. Each FAIL line has a hint under it.

## Battery shows nothing, or no sound

Both come from the audio DSP (ADSP). Check whether it's running:

```bash
grep . /sys/class/remoteproc/*/{name,state}
```

- **`offline` or `crashed`:** the firmware is missing or the wrong version. Run `sudo ./install-firmware.sh --dry-run` and check that nothing under `qcom/` is listed as missing. Then make sure the initramfs was rebuilt (`lsinitrd | grep zenbook-a14`) and reboot.
- **Running but still no sound:** update `linux-firmware` and `alsa-ucm-conf` (`sudo dnf upgrade linux-firmware alsa-ucm-conf`), then reboot. Look for topology errors with `sudo dmesg | grep -i tplg`.

## Wi-Fi not showing up

```bash
sudo dmesg | grep ath11k
```

- **`failed to fetch board data ... variant=UX3407Q`:** the board file isn't installed. Download the Asus WLAN package and run `install-firmware.sh` again.
- **Board file loads but Wi-Fi still fails:** try the Asus Wi-Fi firmware too: `sudo ./install-firmware.sh --wifi-windows-fw`, then reboot.
- Reload the driver without rebooting: `sudo modprobe -r ath11k_pci && sudo modprobe ath11k_pci`.

## Webcam not detected

Fedora's kernel doesn't support the UX3407QA cameras yet. Run `sudo ./install-camera.sh` to build and boot the camera kernel, then check with `cam -l` (from `libcamera-tools`). See [CAMERA.md](CAMERA.md) for more.

## Freezes or reboots after waking from sleep

Check which sleep mode is in use (the one in brackets):

```bash
cat /sys/power/mem_sleep
```

If it says `s2idle [deep]`, the laptop uses `deep` sleep, which is less tested on Snapdragon X than `s2idle`. Switch to `s2idle` and reboot:

```bash
sudo grubby --update-kernel=ALL --args=mem_sleep_default=s2idle
```

If it still freezes, run `journalctl -b -1 -k | tail -50` after the next boot and attach the output to an issue.

## Undo everything

```bash
sudo ./uninstall.sh
```

This removes every installed file and rebuilds the initramfs. A custom kernel from `build-kernel.sh` is removed with `sudo kernel-install remove <version>`.
