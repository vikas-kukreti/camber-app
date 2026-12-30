"""Check the generated app icons with python3 -m unittest brand.test_icons."""
import json
from pathlib import Path
import unittest
from xml.etree import ElementTree

from PIL import Image

root = Path(__file__).resolve().parents[1]
forest = (3, 24, 12)


class IconTests(unittest.TestCase):
    def test_android_has_one_pair_of_launcher_layers(self):
        res = root / "clients/android/app/src/main/res"
        for layer in ("launcher_background", "launcher_mark"):
            self.assertEqual(list(res.glob(f"drawable*/{layer}.*")), [res / f"drawable-xxxhdpi/{layer}.png"])
        with Image.open(res / "drawable-xxxhdpi/launcher_background.png") as field:
            self.assertEqual(field.getcolors(), [(field.width * field.height, forest)])

    def test_apple_shares_the_fill_and_foreground(self):
        package = root / "clients/apple/App/AppIcon.icon"
        icon = json.loads((package / "icon.json").read_text())
        fills = {f.get("appearance"): f["value"] for f in icon["fill-specializations"]}
        self.assertEqual(fills.pop("tinted"), "automatic")
        for appearance in (None, "dark"):
            components = fills[appearance]["solid"].removeprefix("srgb:").split(",")
            self.assertEqual(tuple(round(float(v) * 255) for v in components), (*forest, 255))
        layers = [layer for group in icon["groups"] for layer in group["layers"]]
        self.assertEqual([layer["image-name"] for layer in layers], ["dial.png", "check.png"])
        self.assertFalse(any("image-name-specializations" in layer for layer in layers))
        self.assertEqual({p.name for p in (package / "Assets").glob("*.png")}, {"dial.png", "check.png"})

    def test_web_uses_one_mark(self):
        assets = root / "assets"
        self.assertEqual(list(assets.glob("icon*.svg")), [assets / "icon.svg"])
        svg = ElementTree.parse(assets / "icon.svg")
        self.assertEqual(svg.find(".//{*}rect").get("fill"), "#03180C")
        page = (root / "index.html").read_text()
        self.assertEqual(page.count('rel="icon"'), 1)
        self.assertIn('href="assets/icon.svg"', page)
        self.assertIn('src="assets/icon.svg"', page)
        self.assertNotIn("<source", page.split("</header>")[0])
        for icon in json.loads((root / "site.webmanifest").read_text())["icons"]:
            with Image.open(root / icon["src"]) as image:
                self.assertEqual(image.getpixel((256, 32))[:3], forest)

    def test_windows_app_and_installer(self):
        windows = root / "clients/windows"
        with Image.open(windows / "App.ico") as app:
            self.assertEqual(app.ico.getimage((256, 256)).getpixel((128, 16)), (*forest, 255))
        for name, point in (("Setup.png", (164, 120)), ("SetupSmall.png", (55, 16))):
            with Image.open(windows / name) as image:
                self.assertEqual(image.getpixel(point), forest)
