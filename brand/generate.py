"""Regenerate checked-in branding. No Python dependencies in native builds."""
from io import BytesIO
import json
from pathlib import Path
import re
from xml.etree import ElementTree
from xml.sax.saxutils import escape

from PIL import Image
from resvg_py import svg_to_bytes
from design import generate

brand = Path(__file__).resolve().parent
root = brand.parent
android = root / "clients/android/app/src/main/res"
apple = root / "clients/apple"
windows = root / "clients/windows"
assets = root / "assets"
config = json.loads((brand / "brand.json").read_text())
name = config["name"]
colors = config["colors"]
if not re.fullmatch(r"[A-Za-z][A-Za-z0-9 ]{0,29}", name):
    raise ValueError("Use a short English display name with letters, digits and spaces.")
if not all(re.fullmatch("#[0-9a-fA-F]{6}", c) for c in colors.values()):
    raise ValueError("Use #RRGGBB colors.")
paths = [(p.attrib["id"], p.attrib["d"]) for p in ElementTree.parse(brand / "mark.svg").getroot()]
inks = {"ring": "paper", "core": "highlight"}


def write(file, text):
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes((text.strip() + "\n").encode())


def mark(mono=False):
    return "\n".join(
        f'<path fill="{("#FFFFFF" if mono else colors[inks[k]])}" d="{d}"/>' for k, d in paths
    )


def icon(radius):
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 100 100">
<linearGradient id="tile" x2="0.7" y2="1">
  <stop stop-color="{colors['primary']}"/>
  <stop offset="1" stop-color="{colors['deep']}"/>
</linearGradient>
<rect width="100" height="100" rx="{radius}" fill="url(#tile)"/>
{mark()}
</svg>"""


def raster(svg, size):
    side = max(size, 1024)
    data = svg_to_bytes(svg_string=svg, width=side, height=side, skip_system_fonts=True)
    return Image.open(BytesIO(data)).resize((size, size), Image.Resampling.LANCZOS)


def public_assets():
    # One shared, pre-rendered illustration keeps the UI free of vector renderers.
    horizon = root / "clients/shared/drawable-nodpi/horizon.png"
    horizon.parent.mkdir(parents=True, exist_ok=True)
    image = svg_to_bytes(svg_path=str(brand / "horizon.svg"), width=1440, height=648)
    Image.open(BytesIO(image)).convert("RGB").resize((960, 432), Image.Resampling.LANCZOS).save(horizon)
    write(assets / "icon.svg", icon(23))
    raster(icon(23), 512).save(assets / "icon.png")
    raster(icon(0), 512).convert("RGB").save(assets / "play-store.png")
    tagline_size = min(30, 995 // max(1, len(config["tagline"])))
    write(assets / "banner.svg", f"""
<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="320" viewBox="0 0 1200 320" role="img">
  <title>{name} — {escape(config["tagline"])}</title>
  <linearGradient id="sky" x2="1" y2=".2">
    <stop stop-color="{colors['deep']}"/>
    <stop offset="1" stop-color="{colors['primary']}"/>
  </linearGradient>
  <rect width="1200" height="320" rx="28" fill="url(#sky)"/>
  <g fill="none" stroke="{colors['highlight']}" transform="translate(1090 232)">
    <g opacity=".12" stroke-width="2">
      <circle r="106"/><circle r="158"/><circle r="216"/><circle r="278"/><circle r="344"/>
    </g>
    <circle r="158" stroke-width="8" stroke-dasharray="2 14.01" opacity=".32"/>
    <path d="M-216 0 A216 216 0 0 1 0 -216" stroke-width="4" stroke-linecap="round" opacity=".7"/>
    <circle cx="-153" cy="-153" r="10" fill="{colors['highlight']}"/>
  </g>
  <g transform="translate(50 60) scale(2)">{mark()}</g>
  <g font-family="system-ui, sans-serif">
    <text x="266" y="169" font-weight="700" font-size="{min(88, 750 // len(name))}" letter-spacing="-3"
          fill="{colors['paper']}">{name}</text>
    <text x="270" y="218" font-size="{tagline_size}" fill="{colors['highlight']}">{escape(config["tagline"])}</text>
  </g>
</svg>""")
    readme = root / "README.md"
    heading = f'# ![{name} — {config["tagline"]}](assets/banner.svg)'
    write(readme, re.sub(r"^# .+", lambda _: heading, readme.read_text(), count=1))


def android_assets():
    resources = "\n".join(f'    <color name="{k}">{v}</color>' for k, v in colors.items())
    write(android / "values/brand.xml", f"""
<resources>
    <string name="app_name">{name}</string>
{resources}
</resources>""")
    write(android.parent.parent / "debug/res/values/preview.xml", f"""
<resources>
    <string name="app_name">{name} Preview</string>
</resources>""")
    for filename, dp, mono in (("launcher_mark", 108, False), ("launcher_mono", 108, True),
                               ("status_mark", 20, True)):
        # Inset the 76-unit mark to keep it within the 66dp adaptive icon safe zone.
        inset = 16 if dp == 108 else -8
        shapes = "\n".join(
            f'        <path android:fillColor="{("#FFFFFF" if mono else "@color/" + inks[k])}" '
            f'android:pathData="{d}"/>' for k, d in paths
        )
        write(android / f"drawable/{filename}.xml", f"""
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{dp}dp" android:height="{dp}dp"
    android:viewportWidth="{100 + 2 * inset}" android:viewportHeight="{100 + 2 * inset}">
    <group android:translateX="{inset}" android:translateY="{inset}">
{shapes}
    </group>
</vector>""")


def apple_assets():
    write(apple / "Brand.xcconfig", f"PLANNER_NAME = {name}")
    catalog = apple / "App/Brand.xcassets"

    def contents(directory, **fields):
        write(directory / "Contents.json", json.dumps(
            dict(info={"author": "xcode", "version": 1}, **fields), indent=2))

    contents(catalog)
    icons = catalog / "AppIcon.appiconset"
    entries = [{"filename": "ios.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
    for size in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            entries.append(dict(filename=f"mac-{size * scale}.png", idiom="mac",
                                size=f"{size}x{size}", scale=f"{scale}x"))
    contents(icons, images=entries)
    raster(icon(0), 1024).convert("RGB").save(icons / "ios.png")
    mac = Image.new("RGBA", (1024, 1024))
    mac.alpha_composite(raster(icon(23), 824), (100, 100))
    for pixels in (16, 32, 64, 128, 256, 512, 1024):
        mac.resize((pixels, pixels), Image.Resampling.LANCZOS).save(icons / f"mac-{pixels}.png")
    for key in ("primary", "highlight", "paper"):
        components = {c: "0x" + colors[key][i:i+2] for c, i in zip(("red", "green", "blue"), (1, 3, 5))}
        contents(catalog / f"Brand{key.title()}.colorset", colors=[{
            "idiom": "universal", "color": {"color-space": "srgb", "components": {**components, "alpha": "1.000"}}
        }])
    symbols = apple / "Symbols.xcassets"
    contents(symbols)
    symbol = symbols / "BrandMark.imageset"
    contents(symbol, properties={"template-rendering-intent": "template"},
             images=[dict(idiom="universal", filename=f"mark-{s}.png", scale=f"{s}x") for s in (1, 2, 3)])
    for scale in (1, 2, 3):
        svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="8 8 84 84">{mark(True)}</svg>'
        raster(svg, 18 * scale).save(symbol / f"mark-{scale}.png")


def meadow():
    # Android draws the vector directly. Rasterize the same paths once for SwiftUI/WPF.
    paths = ElementTree.parse(android / "drawable/meadow.xml").getroot()
    ns = "{http://schemas.android.com/apk/res/android}"
    svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 254 158" fill="none" stroke-linecap="round" stroke-linejoin="round">'
    for path in paths:
        attrs = {"d": "pathData", "fill": "fillColor", "stroke": "strokeColor", "stroke-width": "strokeWidth"}
        svg += "<path" + "".join(f' {k}="{path.get(ns + v)}"' for k, v in attrs.items() if ns + v in path.attrib) + "/>"
    png = svg_to_bytes(svg_string=svg + "</svg>", width=762, height=474)
    (root / "clients/shared/meadow.png").write_bytes(png)


def installers():
    # Finder supplies the localized names and real draggable icons. Keep
    # the direction cue between them at both standard and Retina density.
    arrow = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 546 270">
  <rect width="546" height="270" fill="{colors['paper']}"/>
  <path d="M242 106 H304 M289 91 L304 106 L289 121" fill="none"
        stroke="{colors['primary']}" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>
</svg>"""
    for scale, suffix in ((1, ""), (2, "@2x")):
        data = svg_to_bytes(svg_string=arrow, width=546 * scale, height=270 * scale)
        (apple / f"Install{suffix}.png").write_bytes(data)

    # Inno Setup scales these two slots from 164 × 314 and 55 × 55.
    for filename, size, side, top in (("Setup", (328, 628), 148, 112), ("SetupSmall", (110, 110), 88, 11)):
        image = Image.new("RGBA", size, colors["paper"] if filename == "Setup" else "white")
        image.alpha_composite(raster(icon(23), side), ((size[0] - side) // 2, top))
        if filename == "Setup":
            scene = Image.open(root / "clients/shared/meadow.png").convert("RGBA")
            scene.thumbnail((328, 220), Image.Resampling.LANCZOS)
            image.alpha_composite(scene, (0, 362))
        image.convert("RGB").save(windows / f"{filename}.png")


def windows_assets():
    write(windows / "Brand.props", f"""
<Project>
  <PropertyGroup>
    <Product>{name}</Product>
    <AssemblyTitle>{name}</AssemblyTitle>
    <AssemblyName>{name.replace(" ", "")}.Desktop</AssemblyName>
  </PropertyGroup>
</Project>""")
    write(windows / "Brand.cs", f"""
// Generated by brand/generate.py
namespace Planner;

static class Brand
{{
    public const string Name = "{name}";
    public const string Primary = "{colors['primary']}";
    public const string Highlight = "{colors['highlight']}";
    public const string Paper = "{colors['paper']}";
}}""")
    raster(icon(23), 1024).save(windows / "App.ico", sizes=[(s, s) for s in (16, 20, 24, 32, 40, 48, 64, 128, 256)])


generate()
public_assets()
android_assets()
meadow()
apple_assets()
windows_assets()
installers()
