# Kernel patches

`patches/kernel/` holds the patch stack for the Zenbook A14 camera kernel. It covers the webcam (OV02C10) and the IR camera (HM1092) on the UX3407QA, plus HDMI/DisplayPort audio (0035).

- `BASE_VERSION`: the upstream kernel version the patches apply to (downloaded from kernel.org)
- `*.patch`: applied in name order by `build-kernel.sh`
- `config.fragment`: config options merged into your Fedora kernel config

Where each patch comes from is listed in [docs/CAMERA.md](../docs/CAMERA.md). Patches marked `(local)` were written for this project with Claude Code and carry a `Co-Authored-By: Claude` trailer.
