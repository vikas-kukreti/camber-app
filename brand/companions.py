"""Render Pip's two desk scenes and the compact desktop header in both themes."""
import json
from pathlib import Path
from xml.etree import ElementTree as ET

from resvg_py import svg_to_bytes

brand = Path(__file__).resolve().parent
output = brand.parent / "clients/shared/drawable-nodpi"
ET.register_namespace("", "http://www.w3.org/2000/svg")
ET.register_namespace("xlink", "http://www.w3.org/1999/xlink")
palette = json.loads((brand / "design.json").read_text())["palette"]
night = {light: dark for light, dark in palette.values()}
night[palette["actionFill"][0]] = palette["focusSignal"][1]
for name, groups in {
    "desk": {"desk", "body"},
    "plan": {"reading"},
    "done": {"celebrating"},
    "open": {"open"},
    "closed": {"closed"},
    "rays": {"rays"},
    "check": {"check"},
    "header": {"body", "reading", "open"},
}.items():
    svg = ET.parse(brand / "companions.svg").getroot()
    for layer in list(svg):
        if layer.get("id") and layer.get("id") not in groups:
            svg.remove(layer)
        else:
            layer.attrib.pop("display", None)
    if name == "header":
        svg.attrib.update(viewBox="156 0 168 144", width="252", height="216")
    for suffix in ("", "_dark"):
        if suffix:
            for element in svg.iter():
                for key in ("fill", "stroke"):
                    color = element.get(key)
                    if color and color != "none":
                        element.set(key, night[color])
        data = svg_to_bytes(svg_string=ET.tostring(svg, encoding="unicode"))
        (output / f"companion_{name}{suffix}.png").write_bytes(data)
