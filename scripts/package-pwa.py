#!/usr/bin/env python3
"""Build a standalone, reproducible PWA artifact from the mobile files only."""
from hashlib import sha256
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED
import json
import struct
import subprocess

root = Path(__file__).resolve().parents[1]
src = root / "pwa"
out = root / ".build" / "mobile"
out.mkdir(exist_ok=True, parents=True)
files = ["index.html", "app.js", "account-sync.js", "pro-entitlement.js", "pro-planner.js", "pro-analytics.js", "pro-templates.js", "pro-ui.js", "style.css", "day.json", "manifest.webmanifest",
         "icon192.png", "icon.png", "sw.js", "inter-latin-wght-normal.woff2",
         "inter-cyrillic-wght-normal.woff2", "Inter-OFL.txt"]
bundle = {name: (src / name).read_bytes() for name in files}
for name in ("app.js", "account-sync.js", "pro-entitlement.js", "pro-planner.js", "pro-analytics.js", "pro-templates.js", "pro-ui.js", "sw.js"):
    subprocess.run(["node", "--check", str(src / name)], check=True)
manifest = json.loads(bundle["manifest.webmanifest"])
for icon in manifest["icons"]:
    width, height = struct.unpack(">II", bundle[icon["src"]][16:24])
    if f"{width}x{height}" != icon["sizes"]:
        raise ValueError(icon["src"])
catalog = json.loads(bundle["day.json"])
for item in catalog["items"]:
    for key in ("id", "category", "resource"):
        for lang in ("ru", "en"):
            if not catalog["labels"][item[key]][lang]:
                raise ValueError(item[key])
digest = sha256(b"".join(sha256(data).digest() for data in bundle.values())).hexdigest()[:16]
marker = b'const build = "development"'
if bundle["sw.js"].count(marker) != 1:
    raise ValueError("Missing service worker build marker")
bundle["sw.js"] = bundle["sw.js"].replace(marker, f'const build = "{digest}"'.encode())
archive = out / "Focuselle-PWA.zip"
with ZipFile(archive, "w") as package:
    for name, data in bundle.items():
        info = ZipInfo(name)
        info.external_attr = 0o100644 << 16
        package.writestr(info, data, compress_type=ZIP_DEFLATED)
with ZipFile(archive) as package:
    if package.testzip() is not None:
        raise ValueError("Invalid archive")
    package.extractall(out / digest)
checksum = sha256(archive.read_bytes()).hexdigest()
archive.with_suffix(".zip.sha256").write_text(f"{checksum}  {archive.name}\n")
print(out / digest)
