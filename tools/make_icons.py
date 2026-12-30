#!/usr/bin/env python3
"""Writes the Lucide icons (as SVG, tinted by the app) into Fshare/Assets.xcassets, with the logo, the wallpaper and the app icon.

    python3 tools/make_icons.py [path to a lucide-react package]

The icons come from lucide-react (default: ../guru-web/node_modules/lucide-react). The app icon needs Pillow (pip3 install pillow).
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LUCIDE = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT.parent / "guru-web/node_modules/lucide-react"
OUT = ROOT / "Fshare/Assets.xcassets"
ICONS = ["arrow-down", "camera", "download", "ellipsis", "file-text", "folder", "folder-plus", "image", "log-out", "music", "paperclip", "pencil", "play", "plus", "search", "server", "trash-2", "users", "video", "x"]
INFO = {"info": {"author": "xcode", "version": 1}}


def write(folder: Path, contents: dict) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps(contents | INFO, indent=2) + "\n")


def lucide(name: str) -> str:
    source = (LUCIDE / f"dist/esm/icons/{name}.mjs").read_text()
    if alias := re.search(r"from ['\"]\./([\w-]+)\.mjs['\"]", source):
        return lucide(alias[1])
    shapes = re.findall(r'\[\s*"(\w+)",\s*\{(.*?)\}\s*\]', source, re.S)
    if not shapes:
        raise SystemExit(f"no shapes in {name}")
    body = "".join(
        f"<{tag} " + " ".join(f'{k}="{v}"' for k, v in re.findall(r'(\w+): "([^"]*)"', attrs) if k != "key") + "/>" for tag, attrs in shapes
    )
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2"'
            f' stroke-linecap="round" stroke-linejoin="round"><!-- Lucide "{name}" (https://lucide.dev, ISC License) -->{body}</svg>\n')


write(OUT, {})
for icon in ICONS:
    folder = OUT / f"{icon}.imageset"
    write(folder, {"images": [{"filename": f"{icon}.svg", "idiom": "universal"}],
                   "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}})
    (folder / f"{icon}.svg").write_text(lucide(icon))

# the web page's own drawings (../fshare-web/index.html): the wallpaper as a tile, the paper plane as the logo
page = (ROOT.parent / "fshare-web/index.html").read_text()
symbols = dict(re.findall(r'<symbol id="(\w+)" viewBox="0 0 24 24">(.*?)</symbol>', page))
star = re.search(r'<path id="star" (d="[^"]*")/>', page)[1]
doodles = re.search(r'<pattern id="doodles".*?>(.*?)</pattern>', page, re.S)[1].replace("currentColor", "#cfdff3")
doodles = re.sub(r'<use href="#star" x="([\d.]+)" y="([\d.]+)"(?: transform="([^"]*)")?/>', lambda m: f'<path {star} transform="{m[3] or ""} translate({m[1]} {m[2]})"/>', doodles)
doodles = re.sub(r'<use href="#(\w+)" width="(\d+)" height="\d+" transform="([^"]*)"/>', lambda m: f'<g transform="{m[3]} scale({int(m[2]) / 24})">{symbols[m[1]]}</g>', doodles)
SVG = '<svg xmlns="http://www.w3.org/2000/svg" fill="none" stroke-linecap="round" stroke-linejoin="round"'
pictures = {
    "doodles": f'{SVG} width="440" height="360" viewBox="0 0 440 360" stroke-width="1.5">{doodles}</svg>\n',
    "logo": f'{SVG} width="24" height="24" viewBox="0 0 24 24" stroke="#000" stroke-width="1.8">{symbols["plane"]}</svg>\n',
}
for name, svg in pictures.items():
    write(OUT / f"{name}.imageset", {"images": [{"filename": f"{name}.svg", "idiom": "universal"}],
                                     "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template" if name == "logo" else "original"}})
    (OUT / f"{name}.imageset/{name}.svg").write_text(svg)

# the app icon: the white plane on the blue of the page, drawn four times as big for smooth edges
from PIL import Image, ImageDraw  # noqa: E402

PLANE = [[(3, 10), (21, 3), (16, 21), (11, 14), (3, 10), (21, 3)], [(11, 14), (21, 3)]]
unit = 4096 / 24 * 0.56
icon = Image.new("RGB", (4096, 4096), "#2364e8")
pen = ImageDraw.Draw(icon)
for line in PLANE:
    points = [(2048 + (x - 12) * unit, 2048 + (y - 12) * unit) for x, y in line]
    pen.line(points, fill="white", width=round(1.8 * unit), joint="curve")
    for x, y in points:
        r = 0.9 * unit
        pen.ellipse([x - r, y - r, x + r, y + r], fill="white")
(OUT / "AppIcon.appiconset").mkdir(parents=True, exist_ok=True)
icon.resize((1024, 1024), Image.LANCZOS).save(OUT / "AppIcon.appiconset/icon.png")

write(OUT / "AppIcon.appiconset", {"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]})
print(f"wrote {len(ICONS)} icons and the app icon")
