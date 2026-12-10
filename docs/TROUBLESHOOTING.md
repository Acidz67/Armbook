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

## Shut down restarts the laptop instead of turning it off

Shut down once, let it come back up, then run:

```bash
sudo ./poweroff-check.sh
```

It reads how the previous boot ended and tells you which of these it is:

- **It goes to a blue or dark "Installing updates" screen, then restarts, and shutting down from the login screen afterwards works.** That's Fedora's offline updates: Discover downloads updates in the background and installs them at the next shutdown, then restarts. It's not a power fault. To stop it, open Discover → Settings (or System Settings → Software Update) and set updates to apply manually, or install them with "Update and restart" yourself.
- **Linux asked for a restart, not a power off.** Usually pending updates: Fedora installs offline updates during shutdown and then restarts. Finish them once (`sudo dnf offline reboot`, or let Discover finish), then shut down again. Also try `sudo systemctl poweroff` in a terminal, which skips the desktop's button.
- **Linux asked for power off, and the machine restarted anyway, or the log just stops.** By default Linux powers off through the UEFI firmware's `ResetSystem` call. Try the direct PSCI path instead:

  ```bash
  sudo ./poweroff-check.sh --try-psci   # adds efi=noruntime to every boot entry
  ```

  Reboot, then shut down. If it stays off, keep it. If not, undo it with `sudo ./poweroff-check.sh --undo`. With `efi=noruntime` Linux can't use the UEFI runtime services, so firmware capsule updates from `fwupd` don't work; EFI variables and the clock on this laptop go through a separate Qualcomm path (`qcom_qseecom`), so they should keep working.
- **It only restarts with the charger or a USB-C device plugged in.** Try once on battery with nothing connected. If it stays off, the charger is waking it, not Linux.
- **Crash records in pstore.** Something crashes during shutdown, and the crash restarts the laptop. Attach `sudo ./poweroff-check.sh --report` to an issue.

If the previous boot has no log, make the journal persistent first (`sudo mkdir -p /var/log/journal && sudo systemctl restart systemd-journald`) and try again.

## Undo everything

```bash
sudo ./uninstall.sh
```

This removes every installed file and rebuilds the initramfs. A custom kernel from `build-kernel.sh` is removed with `sudo kernel-install remove <version>`.
