"""Render the mobile trail layers and sample each SVG route at equal distances."""
import bisect
import io
import json
from itertools import accumulate, pairwise
from pathlib import Path
from xml.etree import ElementTree as ET

from PIL import Image
from resvg_py import svg_to_bytes
from svg.path import parse_path

ET.register_namespace("", "http://www.w3.org/2000/svg")
source = Path(__file__).resolve().parent / "trails"
shared = source.parents[1] / "clients/shared"
images = shared / "drawable-nodpi"


def render(root, name, sky=None):
    _, _, w, h = map(int, root.get("viewBox").split())
    root.attrib.update(width=str(w * 3), height=str(h * 3))
    png = svg_to_bytes(svg_string=ET.tostring(root, encoding="unicode"))
    image = Image.open(io.BytesIO(png)).convert("RGBA")
    if sky:
        # Blend into the flexible, solid header above the illustration.
        fade = Image.new("L", (1, image.height))
        for y in range(120):
            fade.putpixel((0, y), round(255 * (1 - y / 120)))
        image.paste(sky, (0, 0, *image.size), fade.resize(image.size))
        image = image.convert("RGB")
    image.save(images / f"trail_{name}.png", optimize=True)


def sample(d):
    path = parse_path(d)
    points = [path.point(i / 2048) for i in range(2049)]
    lengths = list(accumulate((abs(b - a) for a, b in pairwise(points)), initial=0))
    result = []
    for i in range(129):
        distance = lengths[-1] * i / 128
        j = max(1, bisect.bisect_left(lengths, distance))
        t = (distance - lengths[j - 1]) / (lengths[j] - lengths[j - 1])
        pt = points[j - 1] + (points[j] - points[j - 1]) * t
        result.append([round(pt.real, 2), round(pt.imag - 180, 2)])
    return result


routes = {}
ridge_colors = {
    "blossom": ("#df9bac", "#794660", "#48283d"),
    "summit": ("#92b574", "#436750", "#19382c"),
    "aurora": ("#536e99", "#203a5a", "#09172c"),
}
for scene, sky in (("blossom", "#FFEDE5"), ("summit", "#F4F1DC"), ("aurora", "#0B112B")):
    render(ET.parse(source / f"{scene}_header.svg").getroot(), f"{scene}_header")
    ridge = ET.parse(source / "ridge.svg").getroot()
    for hill, color in zip(ridge, ridge_colors[scene], strict=True):
        hill.set("fill", color)
    render(ridge, f"{scene}_ridge")
    svg = ET.parse(source / f"{scene}.svg").getroot()
    route = svg.find("*[@id='route']")
    routes[scene] = sample(route.get("d"))
    svg.remove(route)
    svg.set("viewBox", "0 180 390 460")
    render(svg, scene, sky)
    for pose, hide in {
        "focus": {"sleep", "smile", "shut"},
        "rest": {"eyes", "smile", "book"},
        "done": {"read", "book"},
    }.items():
        sprite = "reader" if scene == "summit" else "hiker"
        pip = ET.parse(source / f"{sprite}.svg").getroot()
        for item in pip.iter():
            if item.get("id") in hide:
                item.set("display", "none")
            if scene == "aurora":
                for prop in ("fill", "stroke"):
                    if item.get(prop) == "#ef5967":
                        item.set(prop, "#fe9148")
        render(pip, f"{scene}_{pose}")

(shared / "raw/trails.json").write_text(json.dumps(routes, separators=(",", ":")) + "\n")
