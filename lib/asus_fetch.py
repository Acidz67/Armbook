#!/usr/bin/env python3
"""Find the download URL of the Asus "Qualcomm Board Support Package".

That one Windows package bundles every driver the Zenbook A14 needs
(ADSP, audio, Wi-Fi, graphics, camera). This asks the Asus support API for
the newest one and prints:  URL <tab> SHA256 (may be empty) <tab> VERSION

Usage: asus_fetch.py MODEL      e.g. asus_fetch.py UX3407QA
Exit 1 if nothing was found.
"""
import json
import re
import sys
import urllib.request

API = "https://www.asus.com/support/api/product.asmx"
UA = "Mozilla/5.0 (X11; Linux aarch64) zenbook-a14-fedora"
WANT = re.compile(r"board support package", re.I)


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def walk(o):
    if isinstance(o, dict):
        yield o
        for v in o.values():
            yield from walk(v)
    elif isinstance(o, list):
        for v in o:
            yield from walk(v)


def os_ids(model):
    """Windows 11 OS ids for this model, best guess first."""
    ids = []
    try:
        data = get(f"{API}/GetPDOS?website=global&model={model}")
        for d in walk(data):
            name = str(d.get("Name", ""))
            if "Windows 11" in name and d.get("Id") is not None:
                ids.append(str(d["Id"]))
    except Exception as e:  # noqa: BLE001
        print(f"GetPDOS failed: {e}", file=sys.stderr)
    for fallback in ("52", "53"):
        if fallback not in ids:
            ids.append(fallback)
    return ids


def url_of(d):
    u = d.get("DownloadUrl")
    if isinstance(u, dict):
        u = u.get("Global") or next((v for v in u.values() if v), None)
    return u if isinstance(u, str) and u.startswith("https://") else None


def version_key(v):
    return [int(x) for x in re.findall(r"\d+", v or "")]


def main():
    model = (sys.argv[1] if len(sys.argv) > 1 else "UX3407QA").upper()
    found = []
    for osid in os_ids(model):
        try:
            data = get(f"{API}/GetPDDrivers?website=global&model={model}&osid={osid}&pdhashedid=")
        except Exception as e:  # noqa: BLE001
            print(f"GetPDDrivers osid={osid} failed: {e}", file=sys.stderr)
            continue
        for d in walk(data):
            if WANT.search(str(d.get("Title", ""))) and url_of(d):
                sha = str(d.get("sha256") or d.get("SHA256") or d.get("Sha256") or "")
                found.append((version_key(d.get("Version")), url_of(d), sha.lower(), str(d.get("Version", ""))))
        if found:
            break
    if not found:
        print("No Qualcomm Board Support Package found in the Asus API response.", file=sys.stderr)
        return 1
    _, url, sha, ver = max(found)
    print(f"{url}\t{sha}\t{ver}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
