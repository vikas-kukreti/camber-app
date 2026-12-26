"""Render transparent layers for native animation. Run when companions.svg changes."""
from pathlib import Path
from xml.etree import ElementTree as ET

from resvg_py import svg_to_bytes

brand = Path(__file__).resolve().parent
output = brand.parent / "clients/shared/drawable-nodpi"
ET.register_namespace("", "http://www.w3.org/2000/svg")
for name, groups in {
    "companion_plan": {"base", "kitten", "planning"},
    "companion_done": {"base", "kitten", "celebrating"},
    "companion_star": {"star"},
}.items():
    svg = ET.parse(brand / "companions.svg").getroot()
    for layer in list(svg):
        if layer.get("id") and layer.get("id") not in groups:
            svg.remove(layer)
    data = svg_to_bytes(svg_string=ET.tostring(svg, encoding="unicode"), width=960, height=600)
    (output / f"{name}.png").write_bytes(data)
