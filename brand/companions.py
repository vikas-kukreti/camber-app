"""Render the layered desk scenes, mobile trails and compact desktop header."""
import json
from copy import deepcopy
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

# Shell, outline, visor, page lines, bookmark, sprout and lamp.
desks = {
    "blossom": [
        ("#FFF8F2", "#54273A", "#FFD4CC", "#925266", "#C53355", "#CB4771", "#EF8392"),
        ("#341D30", "#FFDFD8", "#69354C", "#E9A2AF", "#FF97A6", "#F78DB0", "#FFAD91"),
    ],
    "summit": [
        ("#FFFCE9", "#19382C", "#E1F09E", "#536F58", "#C54E24", "#438255", "#E47733"),
        ("#142C26", "#F4F1DC", "#385948", "#99B495", "#FFAE68", "#B5D983", "#FFC36B"),
    ],
    "aurora": [
        ("#F3F7FF", "#152442", "#B6E9E2", "#485D85", "#B04B16", "#12867F", "#E88E32"),
        ("#0B112B", "#FFF8E5", "#1D4260", "#87ADC9", "#FFBF62", "#76EADA", "#FFCF84"),
    ],
}


def themed(svg, colors):
    shell, ink, visor, muted, accent, sprout, lamp = colors
    replacements = {"#FFFFFF": shell, "#202124": ink, "#ECF2FF": visor,
                    "#53565B": muted, "#DADCE0": muted, "#2368D7": accent}
    art = deepcopy(svg)
    for group, color in (("desk", sprout), ("reading", sprout), ("rays", lamp)):
        layer = art.find(f"*[@id='{group}']")
        if layer is None:
            continue
        for element in layer.iter():
            for prop in ("fill", "stroke"):
                if element.get(prop) == "#2368D7":
                    element.set(prop, lamp if group == "desk" and element.get("stroke") == "#2368D7" else color)
    for element in art.iter():
        for prop in ("fill", "stroke"):
            if element.get(prop) in replacements:
                element.set(prop, replacements[element.get(prop)])
    return svg_to_bytes(svg_string=ET.tostring(art, encoding="unicode"))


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
    else:
        for scene, variants in desks.items():
            for suffix, colors in zip(("", "_dark"), variants, strict=True):
                (output / f"trail_{scene}_pip_{name}{suffix}.png").write_bytes(themed(svg, colors))
    for suffix in ("", "_dark"):
        if suffix:
            for element in svg.iter():
                for key in ("fill", "stroke"):
                    color = element.get(key)
                    if color and color != "none":
                        element.set(key, night[color])
        data = svg_to_bytes(svg_string=ET.tostring(svg, encoding="unicode"))
        (output / f"companion_{name}{suffix}.png").write_bytes(data)
