#!/usr/bin/env python3
"""Render assets/icon/*.svg into the tvOS "App Icon & Top Shelf Image" brand assets.

Rewrites App/Resources/Assets.xcassets from scratch. Rasterizes with macOS `sips`,
which draws an SVG at its root width/height, so each render gets a resized copy.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets" / "icon"
CATALOG = ROOT / "App" / "Resources" / "Assets.xcassets"
BRAND = CATALOG / "App Icon & Top Shelf Image.brandassets"
INFO = {"author": "xcode", "version": 1}

# (asset folder, role, point size, scales). Layers are listed back to front.
STACKS = [
    ("App Icon - App Store", "primary-app-icon", (1280, 768), (1,)),
    ("App Icon", "primary-app-icon", (400, 240), (1, 2)),
]
LAYERS = [("Back", "icon-back.svg"), ("Front", "icon-front.svg")]
SHELVES = [
    ("Top Shelf Image Wide", "top-shelf-image-wide", (2320, 720), "top-shelf-wide.svg"),
    ("Top Shelf Image", "top-shelf-image", (1920, 720), "top-shelf.svg"),
]


def write_json(path: Path, data: dict) -> None:
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps(data, indent=2) + "\n")


def render(svg: str, size: tuple[int, int], out: Path, tmp: Path) -> None:
    text = (SRC / svg).read_text()
    sized, count = re.subn(
        r'<svg([^>]*?) width="[^"]*" height="[^"]*"',
        rf'<svg\1 width="{size[0]}" height="{size[1]}"',
        text,
        count=1,
    )
    if count != 1:
        sys.exit(f"{svg}: root <svg> needs width and height attributes")
    scratch = tmp / f"{out.stem}.svg"
    scratch.write_text(sized)
    subprocess.run(
        ["sips", "-s", "format", "png", str(scratch), "--out", str(out)],
        check=True,
        stdout=subprocess.DEVNULL,
    )


def imageset(folder: Path, base: str, size: tuple[int, int], scales, svg: str, tmp: Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for scale in scales:
        name = f"{base}@{scale}x.png" if scale > 1 else f"{base}.png"
        render(svg, (size[0] * scale, size[1] * scale), folder / name, tmp)
        images.append({"filename": name, "idiom": "tv", "scale": f"{scale}x"})
    write_json(folder, {"images": images, "info": INFO})


def main() -> None:
    shutil.rmtree(CATALOG, ignore_errors=True)
    write_json(CATALOG, {"info": INFO})
    assets = []
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        for name, role, size, scales in STACKS:
            stack = BRAND / f"{name}.imagestack"
            for layer, svg in LAYERS:
                folder = stack / f"{layer}.imagestacklayer"
                write_json(folder, {"info": INFO})
                base = f"{name} {layer}".lower().replace(" - ", "-").replace(" ", "-")
                imageset(folder / "Content.imageset", base, size, scales, svg, tmp)
            front_to_back = [{"filename": f"{layer}.imagestacklayer"} for layer, _ in reversed(LAYERS)]
            write_json(stack, {"info": INFO, "layers": front_to_back})
            assets.append({"filename": stack.name, "idiom": "tv", "role": role, "size": f"{size[0]}x{size[1]}"})
        for name, role, size, svg in SHELVES:
            folder = BRAND / f"{name}.imageset"
            imageset(folder, name.lower().replace(" ", "-"), size, (1, 2), svg, tmp)
            assets.append({"filename": folder.name, "idiom": "tv", "role": role, "size": f"{size[0]}x{size[1]}"})
    write_json(BRAND, {"assets": assets, "info": INFO})


if __name__ == "__main__":
    main()
