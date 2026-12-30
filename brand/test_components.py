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
        self.assertEqual([m[k] for k in sizes], [106, 187, 221, 240])
        # Switching from icons to labels should still leave room for the
        # one-line player. The labelled pane has a 20-unit gutter per side.
        pane = m["sidebarThreshold"] - m["sidebarWidth"] - 2 * 20
        self.assertGreaterEqual(pane, m["playerCompactWidth"])
        self.assertLess(pane, m["playerWrapWidth"])

    def test_invalid_layouts_are_rejected(self):
        for family, key, value in [
            ("backdrop", "barCanvasPercent", 100),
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
        self.assertEqual(self.spec["components"]["backdrop"]["barCanvasPercent"], 50)
        self.assertEqual(self.spec["palette"]["canvas"], ["#FFFFFF", "#000000"])
