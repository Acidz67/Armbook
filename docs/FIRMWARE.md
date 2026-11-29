# Getting the Asus firmware

## Automatic (default)

`install-firmware.sh` asks the Asus support API for the newest **Qualcomm Board Support Package** for your model. That one Windows package bundles every driver this laptop needs: ADSP, audio, Wi-Fi, graphics and camera. The script then downloads it (about 370 MB) and keeps it in `/var/cache/zenbook-a14-fedora/` for later runs. When the version's SHA-256 checksum is known, the download is verified against it.

## Manual (if the automatic download fails)

1. Open the [Asus UX3407QA download page](https://www.asus.com/supportonly/ux3407qa/helpdesk_download/). UX3407RA owners should use the UX3407RA page.
2. Choose **Windows 11 64-bit** and download **Qualcomm Board Support Package** (newest version).
3. Either put the file, still zipped, in `~/Downloads/zenbook-a14-drivers/` and run `sudo ./install-firmware.sh`, or copy the download link and run:

   ```bash
   sudo ./install-firmware.sh --bsp-url 'PASTE-LINK-HERE'
   ```

Older separate packages (chipset, WLAN, audio) also work: put them all in the same folder. The script searches every package and takes only the files it needs.

## Checking before installing

```bash
sudo ./install-firmware.sh --dry-run
```

This lists each file it found and where it would go, plus anything still missing.

## Where the files end up

| File | Installed to |
|---|---|
| ADSP / CDSP / GPU firmware | `/lib/firmware/updates/qcom/<soc>/ASUSTeK/zenbook-a14/` (exact path comes from your device tree) |
| Wi-Fi board file | `/lib/firmware/updates/ath11k/WCN6855/hw2.1/board.bin` |
| Wi-Fi firmware (only with `--wifi-windows-fw`) | `/lib/firmware/updates/ath11k/WCN6855/hw2.1/{amss,m3,regdb}.bin` |

Known package checksums (from the Asus site):

| Version | SHA-256 |
|---|---|
| V1.315.8800.0 | `A4DA90754407BD0348C507FC97989459C20C90BE39023CA11068072306AD722D` |
| V1.313.8100.0 | `66BF7E069BA620FF527F7C744E31B86C51B18896EA6A3E8408BDA7EE3742E233` |
