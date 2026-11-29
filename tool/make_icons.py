#!/usr/bin/env python3
"""Render the OwnNotes SVG for the launchers, splash screens and store artwork.

    python -m pip install Pillow resvg-py
    python tool/make_icons.py
"""

import io
import json
from pathlib import Path
import xml.etree.ElementTree as ET

from PIL import Image, ImageDraw, ImageFont
from resvg_py import svg_to_bytes

ROOT = Path(__file__).resolve().parents[1]
MOBILE = ROOT / "apps/mobile"
BRAND = MOBILE / "assets/brand"
ANDROID = MOBILE / "android/app/src/main/res"
SVG = "http://www.w3.org/2000/svg"
ET.register_namespace("", SVG)


def raster(svg: ET.Element, size: int = 1024) -> Image.Image:
    png = svg_to_bytes(svg_string=ET.tostring(svg, encoding="unicode"), width=size)
    with Image.open(io.BytesIO(png)) as image:
        return image.convert("RGBA")


def save_png(art: Image.Image, path: Path, size: int, *, opaque: bool = False):
    icon = art.resize((size, size), Image.Resampling.LANCZOS)
    if opaque:
        icon = icon.convert("RGB")
    icon.save(path, optimize=True)


def apple_catalog(directory: Path, art: Image.Image, *, opaque: bool, small: Image.Image):
    for entry in json.loads((directory / "Contents.json").read_text())["images"]:
        points = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].removesuffix("x"))
        size = round(points * scale)
        save_png(small if size <= 24 else art, directory / entry["filename"], size, opaque=opaque)


def android_vectors(mark: ET.Element, ink: str):
    paths = {p.attrib["id"]: p.attrib for p in mark}
    colored = [f'        <path android:fillColor="{p["fill"]}" android:pathData="{p["d"]}" />'
               for p in paths.values()]
    # Themed icons are one tint. Cut the ribbon and writing out of its alpha mask.
    silhouette = " ".join(paths[key]["d"] for key in ("binding", "bookmark", "writing"))
    mono = [f'        <path android:fillColor="#FFFFFF" android:fillType="evenOdd" android:pathData="{silhouette}" />']
    for name, layers in (("ownnotes_mark", colored), ("ownnotes_monochrome", mono)):
        xml = [
            '<?xml version="1.0" encoding="utf-8"?>',
            '<vector xmlns:android="http://schemas.android.com/apk/res/android"',
            '    android:width="108dp" android:height="108dp"',
            '    android:viewportWidth="128" android:viewportHeight="128">',
            '    <group android:pivotX="64" android:pivotY="64" android:scaleX="0.76" android:scaleY="0.76">',
            *layers, '    </group>', '</vector>', '',
        ]
        (ANDROID / f"drawable/{name}.xml").write_text("\n".join(xml), encoding="utf-8", newline="\n")
    (ANDROID / "values/ownnotes_brand.xml").write_text(
        f'<resources>\n    <color name="ownnotes_ink">{ink}</color>\n</resources>\n',
        encoding="utf-8", newline="\n",
    )


def feature_graphic(mark: Image.Image, ink: str):
    banner = Image.new("RGB", (1024, 500), ink)
    icon = mark.resize((330, 330), Image.Resampling.LANCZOS)
    banner.paste(icon, (85, 85), icon)
    font = ImageFont.truetype(str(MOBILE / "assets/fonts/NotoSansMono-Subset.ttf"), 96)
    font.set_variation_by_axes([650])
    ImageDraw.Draw(banner).text((418, 250), "OwnNotes", fill="#FAF7FF", anchor="lm", font=font)
    banner.save(ROOT / "docs/store/feature-graphic.png", optimize=True)


def main():
    svg = ET.parse(BRAND / "ownnotes.svg").getroot()
    tile = svg.find(f"{{{SVG}}}rect")
    mark = svg.find(f"{{{SVG}}}g")
    ink = tile.attrib["fill"]
    rounded = raster(svg)
    # A larger mark leaves the binding and ribbon distinguishable at 16–24 px.
    mark.set("transform", "translate(-8 -8) scale(1.125)")
    rounded_small = raster(svg)
    tile.set("rx", "0")
    square_small = raster(svg)
    del mark.attrib["transform"]
    square = raster(svg)
    svg.remove(tile)
    foreground = raster(svg)

    ios = MOBILE / "ios/Runner/Assets.xcassets"
    apple_catalog(ios / "AppIcon.appiconset", square, opaque=True, small=square_small)
    for scale, suffix in ((1, ""), (2, "@2x"), (3, "@3x")):
        save_png(foreground, ios / f"LaunchImage.imageset/LaunchImage{suffix}.png", 112 * scale)

    mac = Image.new("RGBA", (1024, 1024))
    mac.alpha_composite(rounded.resize((880, 880), Image.Resampling.LANCZOS), (72, 72))
    apple_catalog(MOBILE / "macos/Runner/Assets.xcassets/AppIcon.appiconset", mac,
                  opaque=False, small=rounded_small)

    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        save_png(rounded, ANDROID / f"mipmap-{density}/ic_launcher.png", size)
    android_vectors(mark, ink)

    sizes = [(n, n) for n in (16, 20, 24, 32, 40, 48, 64, 128, 256)]
    tiny = [rounded_small.resize(size, Image.Resampling.LANCZOS) for size in sizes if size[0] <= 24]
    rounded.save(MOBILE / "windows/runner/resources/app_icon.ico", sizes=sizes, append_images=tiny)
    save_png(square, BRAND / "play-store-icon.png", 512, opaque=True)
    save_png(rounded, BRAND / "desktop-icon.png", 512)
    feature_graphic(foreground, ink)


if __name__ == "__main__":
    main()
