# Troubleshooting

Start with `sudo ./hwtest.sh`. Each FAIL line has a hint under it.

## Battery shows nothing, or no sound

Both come from the audio DSP (ADSP). Check whether it's running:

```bash
grep . /sys/class/remoteproc/*/{name,state}
```

- **`offline` or `crashed`:** the firmware is missing or the wrong version. Run `sudo ./install-firmware.sh --dry-run` and check that nothing under `qcom/` is listed as missing. Then make sure the initramfs was rebuilt (`lsinitrd | grep zenbook-a14`) and reboot.
- **Running but still no sound:** update `linux-firmware` and `alsa-ucm-conf` (`sudo dnf upgrade linux-firmware alsa-ucm-conf`), then reboot. Look for topology errors with `sudo dmesg | grep -i tplg`.

## No sound over HDMI or a USB-C monitor

The picture works but the sound card has no HDMI output. The kernel's device tree for this laptop doesn't connect the DisplayPort outputs (the HDMI port is DisplayPort 2 behind a converter chip) to the sound card. The audio firmware and the UCM profile already handle it.

```bash
./hdmi-audio.sh --check        # shows what's missing
sudo ./hdmi-audio.sh           # adds an "(HDMI audio)" boot entry, used on the next restart
```

After the restart, choose the HDMI output in Settings > Sound. If it works, `sudo ./hdmi-audio.sh --make-default` keeps it. New kernels get their own HDMI audio entry automatically. `sudo ./hdmi-audio.sh --undo` removes it all.

- **Secure Boot on:** GRUB won't load a custom device tree with Secure Boot on. Turn it off in the firmware setup (F2 at power-on).
- **Camera kernel:** patch 0035 adds the same links, so rebuild it with `sudo ./build-kernel.sh` instead.
- **Still no HDMI output in Settings:** check `./hdmi-audio.sh --check` says the links are there and the HDMI port is plugged in, then `systemctl --user restart wireplumber`.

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
