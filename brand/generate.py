"""Regenerate checked-in branding. No Python dependencies in native builds."""
from io import BytesIO
from copy import deepcopy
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
source = ElementTree.parse(brand / "mark.svg").getroot()
for element in source.iter():
    element.tag = element.tag.split("}")[-1]
layers = {g.attrib["id"]: g for g in source.findall("g")}
if layers["background"].find("rect").get("fill").upper() != colors["primary"].upper():
    raise ValueError("The app icon background in mark.svg must match the brand primary")
foreground = ("dial", "check")
paths = [p for key in foreground for p in layers[key].findall("path") if "filter" not in p.attrib]
palette = json.loads((brand / "design.json").read_text())["palette"]
light = deepcopy(layers)
light["background"].find("rect").set("fill", palette["featuredField"][0])
for key, role in (("dial", "featuredInk"), ("check", "featuredSignal")):
    for path in light[key].findall("path"):
        path.set("stroke", palette[role][0])


def write(file, text):
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_bytes((text.strip() + "\n").encode())


def symbol(ink):
    strokes = "\n".join(
        f'<path d="{p.get("d")}" stroke-width="{p.get("stroke-width")}" opacity="{p.get("opacity", "1")}"/>'
        for p in paths
    )
    return f'<g stroke="{ink}" stroke-linecap="round" stroke-linejoin="round" fill="none">{strokes}</g>'


def artwork(keys, inset=0, variant=layers):
    body = "".join(ElementTree.tostring(variant[key], encoding="unicode") for key in keys)
    side = 512 + 2 * inset
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="{-inset} {-inset} {side} {side}">
{body}</svg>"""


def icon(radius, variant=layers):
    return artwork(layers, variant=variant).replace('<rect width="512"', f'<rect rx="{radius * 5.12:g}" width="512"')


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
    write(assets / "icon-light.svg", icon(23, light))
    raster(icon(23), 512).save(assets / "icon.png")
    raster(icon(0), 512).convert("RGB").save(assets / "play-store.png")
    write(root / "site.webmanifest", json.dumps({
        "name": name,
        "icons": [
            {"src": "assets/icon.png", "sizes": "512x512", "type": "image/png"},
            {"src": "assets/play-store.png", "sizes": "512x512", "type": "image/png", "purpose": "maskable"},
        ],
    }, indent=2))
    preview = assets / "preview.svg"
    write(preview, re.sub(r'<!-- mark -->.*?<!-- /mark -->',
                          f'<!-- mark -->{symbol(colors["primary"])}<!-- /mark -->',
                          preview.read_text(), flags=re.S))
    tagline_size = min(30, 995 // max(1, len(config["tagline"])))
    write(assets / "banner.svg", f"""
<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="320" viewBox="0 0 1200 320" role="img">
  <title>{name} — {escape(config["tagline"])}</title>
  <rect width="1200" height="320" rx="28" fill="{colors['primary']}"/>
  <g fill="none" stroke="{colors['highlight']}" transform="translate(1090 232)">
    <g opacity=".12" stroke-width="2">
      <circle r="106"/><circle r="158"/><circle r="216"/><circle r="278"/><circle r="344"/>
    </g>
    <circle r="158" stroke-width="8" stroke-dasharray="2 14.01" opacity=".32"/>
    <path d="M-216 0 A216 216 0 0 1 0 -216" stroke-width="4" stroke-linecap="round" opacity=".7"/>
    <circle cx="-153" cy="-153" r="10" fill="{colors['highlight']}"/>
  </g>
  <g transform="translate(50 60) scale(.390625)">{artwork(foreground)}</g>
  <g font-family="system-ui, sans-serif">
    <text x="266" y="169" font-weight="400" font-size="{min(88, 750 // len(name))}"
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
    # 108dp at xxxhdpi. Let the launcher move and mask the two layers independently.
    # A 688-unit viewport keeps even the antialiased edge within 32dp of center.
    inset = 88
    for directory, variant in (("drawable-xxxhdpi", layers), ("drawable-notnight-xxxhdpi", light)):
        density = android / directory
        density.mkdir(exist_ok=True)
        raster(artwork(["background"], variant=variant), 432).convert("RGB").save(density / "launcher_background.png")
        raster(artwork(foreground, inset, variant), 432).save(density / "launcher_mark.png")
    for filename, dp, padding in (("launcher_mono", 108, inset), ("status_mark", 20, -38)):
        shapes = "\n".join(
            f'        <path android:strokeColor="#FFFFFF" android:strokeLineCap="round" '
            f'android:strokeLineJoin="round" android:strokeWidth="{p.get("stroke-width")}" '
            f'android:strokeAlpha="{p.get("opacity", "1")}" android:pathData="{p.get("d")}"/>'
            for p in paths
        )
        write(android / f"drawable/{filename}.xml", f"""
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="{dp}dp" android:height="{dp}dp"
    android:viewportWidth="{512 + 2 * padding}" android:viewportHeight="{512 + 2 * padding}">
    <group android:translateX="{padding}" android:translateY="{padding}">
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
    # Xcode compiles the same Icon Composer package for iOS and macOS, including
    # flattened fallbacks for older systems. Keep the system mask off both layers.
    package = apple / "App/AppIcon.icon"
    (package / "Assets").mkdir(parents=True, exist_ok=True)
    groups = []
    for key in foreground:
        raster(artwork([key]), 1024).save(package / "Assets" / f"{key}.png")
        raster(artwork([key], variant=light), 1024).save(package / "Assets" / f"{key}-light.png")
        groups.append({
            "name": key.title(),
            "layers": [{"image-name-specializations": [
                {"value": f"{key}-light.png"},
                {"appearance": "dark", "value": f"{key}.png"},
            ], "name": key, "glass": False}],
            "shadow": {"kind": "neutral", "opacity": 0},
            "translucency": {"enabled": False, "value": 0.5},
        })

    def solid(variant):
        background = variant["background"].find("rect").attrib["fill"]
        return "srgb:" + ",".join(f"{v / 255:.5f}" for v in bytes.fromhex(background[1:])) + ",1.0"

    write(package / "icon.json", json.dumps({
        "fill-specializations": [
            {"value": {"solid": solid(light)}},
            {"appearance": "dark", "value": {"solid": solid(layers)}},
            {"appearance": "tinted", "value": "automatic"},
        ],
        "groups": groups,
        "supported-platforms": {"squares": "shared"},
    }, indent=2))
    for key in ("primary", "highlight", "paper"):
        components = {c: "0x" + colors[key][i:i+2] for c, i in zip(("red", "green", "blue"), (1, 3, 5))}
        contents(catalog / f"Brand{key.title()}.colorset", colors=[{
            "idiom": "universal", "color": {"color-space": "srgb", "components": {**components, "alpha": "1.000"}}
        }])
    symbols = apple / "Symbols.xcassets"
    contents(symbols)
    mark_set = symbols / "BrandMark.imageset"
    contents(mark_set, properties={"template-rendering-intent": "template"},
             images=[dict(idiom="universal", filename=f"mark-{s}.png", scale=f"{s}x") for s in (1, 2, 3)])
    for scale in (1, 2, 3):
        svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="38 38 436 436">{symbol("#fff")}</svg>'
        raster(svg, 18 * scale).save(mark_set / f"mark-{scale}.png")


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
