#!/usr/bin/env python3
"""Add DisplayPort/HDMI audio links to a Zenbook A14 device tree blob.

The Zenbook A14 sound card in the upstream device tree only describes the
speakers, headset and microphones. The audio topology (linux-firmware) and the
UCM profile (alsa-ucm-conf) already handle DisplayPort 0/1/2, so all that is
missing is three DAI links in the /sound node, the same ones the ThinkPad T14s
has:

    displayport-N-dai-link {
        link-name = "DisplayPortN Playback";
        codec    { sound-dai = <&mdss_dpN>; };
        cpu      { sound-dai = <&q6apmbedai DISPLAY_PORT_RX_N>; };
        platform { sound-dai = <&q6apm>; };
    };

DP0 and DP1 are the two USB-C ports, DP2 is the HDMI port (through the Parade
PS185HDM DP-to-HDMI bridge).

Usage:
    dt_dp_audio.py check FILE          exit 0 if FILE already has the links
    dt_dp_audio.py patch IN OUT        write a patched copy of IN to OUT
    dt_dp_audio.py patch IN OUT --from-live
                                       same, for a copy of /sys/firmware/fdt:
                                       drops the boot-time /chosen entries

Pure Python, no dtc needed. Works on any DTB, with or without __symbols__.
"""
import struct
import sys

FDT_MAGIC = 0xD00DFEED
FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9

# include/dt-bindings/sound/qcom,q6dsp-lpass-ports.h
DISPLAY_PORT_RX = {0: 104, 1: 129, 2: 130}
# MDSS DisplayPort controllers on X1E80100 / X1P42100 (hamoa.dtsi)
DP_CONTROLLERS = {0: "displayport-controller@ae90000",
                  1: "displayport-controller@ae98000",
                  2: "displayport-controller@ae9a000"}
# Extra first "compatible" entry on the patched tree. systemd-stub (Fedora 44+
# kernels) swaps the device tree GRUB loaded for its built-in one when the
# first compatible strings match; a unique first entry keeps ours. Every other
# entry stays, so drivers matching the board or SoC still see them.
TAG_COMPAT = b"armbook,dp-audio"


class Node:
    def __init__(self, name):
        self.name = name
        self.props = []  # list of [name, bytes]
        self.children = []

    def prop(self, name):
        for p in self.props:
            if p[0] == name:
                return p[1]
        return None

    def set(self, name, value):
        for p in self.props:
            if p[0] == name:
                p[1] = value
                return
        self.props.append([name, value])

    def child(self, name):
        for c in self.children:
            if c.name == name:
                return c
        return None

    def walk(self, path=""):
        here = path + "/" + self.name if self.name else ""
        yield (here or "/"), self
        for c in self.children:
            yield from c.walk(here)


def u32(*vals):
    return b"".join(struct.pack(">I", v) for v in vals)


def strlist(*items):
    return b"".join(i + b"\0" for i in items)


def compatibles(node):
    raw = node.prop("compatible")
    return [s for s in raw.split(b"\0") if s] if raw else []


def parse(blob):
    (magic, totalsize, off_struct, off_strings, off_rsv, version, _last,
     boot_cpu, size_strings, size_struct) = struct.unpack(">10I", blob[:40])
    if magic != FDT_MAGIC:
        raise ValueError("not a device tree blob")
    if version < 17:
        raise ValueError("device tree version %d is too old" % version)
    strings = blob[off_strings:off_strings + size_strings]
    rsv = []
    off = off_rsv
    while True:
        addr, size = struct.unpack(">QQ", blob[off:off + 16])
        off += 16
        if addr == 0 and size == 0:
            break
        rsv.append((addr, size))

    off = off_struct
    stack = []
    root = None
    while True:
        (tok,) = struct.unpack(">I", blob[off:off + 4])
        off += 4
        if tok == FDT_BEGIN_NODE:
            end = blob.index(b"\0", off)
            node = Node(blob[off:end].decode())
            off = (end + 1 + 3) & ~3
            if stack:
                stack[-1].children.append(node)
            else:
                root = node
            stack.append(node)
        elif tok == FDT_END_NODE:
            stack.pop()
        elif tok == FDT_PROP:
            length, nameoff = struct.unpack(">II", blob[off:off + 8])
            off += 8
            name = strings[nameoff:strings.index(b"\0", nameoff)].decode()
            stack[-1].props.append([name, blob[off:off + length]])
            off = (off + length + 3) & ~3
        elif tok == FDT_NOP:
            continue
        elif tok == FDT_END:
            break
        else:
            raise ValueError("bad token %d at %d" % (tok, off - 4))
    return root, rsv, boot_cpu


def serialize(root, rsv, boot_cpu):
    strings = bytearray()
    str_off = {}
    out = bytearray()

    def name_offset(name):
        if name not in str_off:
            str_off[name] = len(strings)
            strings.extend(name.encode() + b"\0")
        return str_off[name]

    def pad():
        while len(out) % 4:
            out.append(0)

    def emit(node):
        out.extend(u32(FDT_BEGIN_NODE))
        out.extend(node.name.encode() + b"\0")
        pad()
        for name, val in node.props:
            out.extend(u32(FDT_PROP, len(val), name_offset(name)))
            out.extend(val)
            pad()
        for c in node.children:
            emit(c)
        out.extend(u32(FDT_END_NODE))

    emit(root)
    out.extend(u32(FDT_END))

    rsvmap = b"".join(struct.pack(">QQ", a, s) for a, s in rsv) + struct.pack(">QQ", 0, 0)
    off_rsv = 40
    off_struct = off_rsv + len(rsvmap)
    off_strings = off_struct + len(out)
    total = off_strings + len(strings)
    header = struct.pack(">10I", FDT_MAGIC, total, off_struct, off_strings, off_rsv,
                         17, 16, boot_cpu, len(strings), len(out))
    return header + rsvmap + bytes(out) + bytes(strings)


def find_compatible(root, compat):
    return [n for _, n in root.walk() if compat in compatibles(n)]


def find_named(root, name):
    return [n for _, n in root.walk() if n.name == name]


def sound_node(root):
    for _, n in root.walk():
        if any(c.endswith(b"-sndcard") for c in compatibles(n)):
            return n
    return None


def has_dp_links(root):
    snd = sound_node(root)
    return bool(snd and snd.child("displayport-2-dai-link"))


def phandle_of(root, node):
    """Return node's phandle, giving it a new one if nothing referenced it yet."""
    for key in ("phandle", "linux,phandle"):
        val = node.prop(key)
        if val:
            return struct.unpack(">I", val)[0]
    used = 0
    for _, n in root.walk():
        for key in ("phandle", "linux,phandle"):
            val = n.prop(key)
            if val:
                used = max(used, struct.unpack(">I", val)[0])
    new = used + 1
    node.set("phandle", u32(new))
    return new


def one(nodes, what):
    if len(nodes) != 1:
        raise SystemExit("error: expected one %s node, found %d" % (what, len(nodes)))
    return nodes[0]


def patch(root):
    snd = sound_node(root)
    if snd is None:
        raise SystemExit("error: no sound card node in this device tree")
    bedais = one(find_compatible(root, b"qcom,q6apm-lpass-dais"), "q6apm-lpass-dais")
    q6apm = one(find_compatible(root, b"qcom,q6apm"), "q6apm")
    ph_bedais = phandle_of(root, bedais)
    ph_q6apm = phandle_of(root, q6apm)

    links = []
    for i in (0, 1, 2):
        name = "displayport-%d-dai-link" % i
        if snd.child(name):
            continue
        dp = one(find_named(root, DP_CONTROLLERS[i]), DP_CONTROLLERS[i])
        if dp.prop("#sound-dai-cells") is None:
            dp.set("#sound-dai-cells", u32(0))
        ph_dp = phandle_of(root, dp)

        link = Node(name)
        link.set("link-name", b"DisplayPort%d Playback\0" % i)
        for sub, val in (("codec", u32(ph_dp)),
                         ("cpu", u32(ph_bedais, DISPLAY_PORT_RX[i])),
                         ("platform", u32(ph_q6apm))):
            n = Node(sub)
            n.set("sound-dai", val)
            link.children.append(n)
        links.append(link)

    # DP links go first, like in the T14s device tree. Backend links don't
    # create PCM devices, so this doesn't renumber the existing outputs.
    snd.children[0:0] = links

    compat = compatibles(root)
    if compat and compat[0] != TAG_COMPAT:
        root.set("compatible", strlist(TAG_COMPAT, *compat))
    return len(links)


def main(argv):
    if len(argv) >= 3 and argv[1] == "check":
        root, _, _ = parse(open(argv[2], "rb").read())
        return 0 if has_dp_links(root) else 1
    if len(argv) in (4, 5) and argv[1] == "patch":
        root, rsv, boot_cpu = parse(open(argv[2], "rb").read())
        if argv[4:] == ["--from-live"]:
            # The kernel's EFI stub filled these in for the last boot; it
            # writes fresh ones on the next boot.
            chosen = root.child("chosen")
            if chosen:
                chosen.props = [p for p in chosen.props
                                if not (p[0].startswith("linux,") or p[0] in
                                        ("bootargs", "kaslr-seed", "rng-seed"))]
        elif argv[4:]:
            sys.stderr.write(__doc__)
            return 2
        added = patch(root)
        blob = serialize(root, rsv, boot_cpu)
        # Round-trip check before writing anything.
        check, _, _ = parse(blob)
        if not has_dp_links(check):
            raise SystemExit("error: patched tree failed verification")
        with open(argv[3], "wb") as f:
            f.write(blob)
        print("added %d DisplayPort audio link(s)" % added)
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
