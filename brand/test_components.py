"""Cross-client component constraints. Run with python3 -m unittest brand.test_components."""
import json
import unittest

from brand import design


class ComponentTests(unittest.TestCase):
    def setUp(self):
        self.spec = json.loads((design.brand / "design.json").read_text())

    def test_generated_clients_match(self):
        design.generate(check=True)

    def test_sidebar_widths_and_player_clearance(self):
        m = design.component_metrics(self.spec)
        sizes = ("railWidth", "sidebarWidth", "sidebarMediumWidth", "sidebarWideWidth")
        self.assertEqual([m[k] for k in sizes], [80, 187, 221, 240])
        self.assertGreaterEqual(m["railWidth"] - 2 * m["railInset"], m["desktopTarget"])
        # The icon rail leaves 448 units for tasks at the minimum Mac width.
        self.assertEqual(560 - m["railWidth"] - 2 * 16, 448)
        # Switching from icons to labels should still leave room for the
        # one-line player. The labelled pane has a 20-unit gutter per side.
        pane = m["sidebarThreshold"] - m["sidebarWidth"] - 2 * 20
        self.assertGreaterEqual(pane, m["playerCompactWidth"])
        self.assertLess(pane, m["playerWrapWidth"])

    def test_invalid_layouts_are_rejected(self):
        for family, key, value in [
            ("backdrop", "barCanvasPercent", 100),
            ("backdrop", "headerCanvasPercent", 100),
            ("sidebar", "sidebarCanvasPercent", 100),
            ("sidebar", "sidebarSurfacePercent", 100),
            ("sidebar", "railInset", 40),
            ("sidebar", "sidebarMediumWidth", 170),
            ("sidebar", "sidebarItemGap", -1),
            ("timer", "playerCompactWidth", 540),
            ("group", "rowOuter", 12),  # Already defined in shared metrics.
        ]:
            with self.subTest(key=key):
                group = self.spec["components"][family]
                self.spec["components"][family] = {**group, key: value}
                with self.assertRaises(ValueError):
                    design.component_metrics(self.spec)
                self.spec["components"][family] = group

    def test_duration_choices_by_intent(self):
        choices = self.spec["focus"]
        self.assertEqual(choices["presets"], [15, 25, 45, 60])
        self.assertEqual(choices["focusPresets"], [5, 15, 25, 45])
        self.assertEqual(choices["breakPresets"], [0, 5, 10])

    def test_bar_canvas_layer(self):
        self.assertEqual(self.spec["components"]["backdrop"]["headerCanvasPercent"], 50)
        self.assertEqual(self.spec["components"]["backdrop"]["barCanvasPercent"], 25)
        self.assertEqual(self.spec["palette"]["canvas"], ["#FFFFFF", "#000000"])

    def test_inset_task_lines(self):
        self.assertEqual(self.spec["palette"]["taskSeparator"], ["#EFEFF0", "#19191B"])
        self.assertEqual(self.spec["palette"]["divider"], ["#DADCE0", "#303034"])
        self.assertEqual(self.spec["metrics"]["rowGap"], 2)
        self.assertEqual(design.component_metrics(self.spec)["groupInset"], 16)

    def test_sidebar_matches_resting_phone_dock(self):
        m = design.component_metrics(self.spec)
        palette = self.spec["palette"]
        fill = m["sidebarSurfacePercent"] / 100
        self.assertEqual(fill, 0.6)
        for mode, target in enumerate(((250, 250, 250), (17, 17, 18))):
            surface = bytes.fromhex(palette["surface"][mode][1:])
            canvas = bytes.fromhex(palette["canvas"][mode][1:])
            # Neutral material samples from macOS; opaque mode uses the canvas alone.
            for opacity in (m["sidebarCanvasPercent"] / 100, 1):
                native = (246, 56)[mode]
                for s, c, expected in zip(surface, canvas, target):
                    background = c * opacity + native * (1 - opacity)
                    self.assertAlmostEqual(round(s * fill + background * (1 - fill)), expected, delta=2)

    def test_desktop_toolbar_type(self):
        sizes = self.spec["metrics"]
        self.assertEqual((sizes["desktopHeadingSize"], sizes["metadata"]), (24, 14))
        self.assertLess(sizes["desktopHeadingSize"], sizes["pageTitle"])

    def test_immersive_timer_positions(self):
        focus = self.spec["focus"]
        self.assertEqual(focus["immersiveShiftSeconds"], 60)
        path = focus["immersivePositions"]
        self.assertEqual(path[0], 4)
        self.assertCountEqual(path, range(9))
        for a, b in zip(path, path[1:] + path[:1]):
            self.assertNotEqual(a // 3, b // 3)
        for role in ("immersiveTopic", "immersiveDigits"):
            light, dark = self.spec["palette"][role]
            self.assertEqual(light, dark)
            self.assertGreaterEqual((design.luminance(light) + .05) / .05, 4.5)
