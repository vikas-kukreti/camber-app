"""Generate native design tokens without adding a runtime file or build dependency."""
import argparse
import json
from pathlib import Path

brand = Path(__file__).resolve().parent
clients = brand.parent / "clients"


def luminance(hex_color):
    def linear(value):
        v = value / 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4

    r, g, b = map(linear, bytes.fromhex(hex_color[1:]))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def validate(colors, palette, focus):
    def contrast(text, background):
        low, high = sorted(map(luminance, (text, background)))
        return (high + 0.05) / (low + 0.05)

    def check(text, background, minimum=4.5):
        if contrast(text, background) < minimum:
            raise ValueError(f"Insufficient contrast: {text} on {background}")

    for mode, accent in enumerate(palette["focusSignal"]):
        for role in ("immersiveTopic", "immersiveDigits"):
            check(palette[role][mode], "#000000")
        check("#FFFFFF", palette["actionFill"][mode])
        # The sidebar icon and label sit on a 13% accent overlay.
        surface = palette["surface"][mode]
        tinted = bytes(round(a * .13 + b * .87) for a, b in
                       zip(bytes.fromhex(accent[1:]), bytes.fromhex(surface[1:])))
        check(accent, "#" + tinted.hex())
        for role in ("canvas", "surface"):
            backdrop = palette[role][mode]
            calendar = palette["calendarMuted"][mode]
            check(calendar, backdrop)
            if contrast(calendar, backdrop) >= contrast(palette["muted"][mode], backdrop):
                raise ValueError("Calendar labels must have lower contrast than other secondary text")
        for background in ("canvas", "surface", "taskField"):
            for role in ("ink", "muted", "taskDetail", "danger"):
                check(palette[role][mode], palette[background][mode])
            check(accent, palette[background][mode])
        check(accent, palette["selection"][mode])
        featured = palette["featuredField"][mode]
        if mode == 1 and featured != colors["primary"]:
            raise ValueError("Dark Up next must match the forest green app icon")
        canvas = palette["canvas"][mode]
        if contrast(featured, canvas) > 1.15:
            raise ValueError("Keep the Up next fill close to the canvas")
        # Decorative only. Tasks remain distinct by spacing and controls.
        if not 1.08 <= contrast(palette["taskSeparator"][mode], canvas) <= 1.22:
            raise ValueError("Task separators must stay faint against the canvas")
        for role in ("featuredInk", "featuredDetail", "featuredSignal"):
            check(palette[role][mode], featured)
        check(palette["featuredPlayInk"][mode], palette["featuredSignal"][mode])
        check(palette["taskPlayInk"][mode], palette["taskPlay"][mode])
        check(palette["ink"][mode], palette["selection"][mode])
        check(palette["muted"][mode], palette["selection"][mode])
        for phase in ("focus", "pause", "break"):
            field = palette[phase + "Field"][mode]
            # The keyboard focus ring uses one accent through phase changes.
            check(accent, field, minimum=3)
            for backdrop in ("surface", "canvas"):
                check(palette[phase + "Signal"][mode], palette[backdrop][mode])
            check(palette[phase + "Signal"][mode], field)
            check(palette["muted"][mode], field)
            check(palette["taskDetail"][mode], field)
    check("#FFFFFF", colors["primary"])
    check(colors["primary"], colors["highlight"])
    for key in ("presets", "focusPresets"):
        options = focus[key]
        if focus["defaultMinutes"] not in options:
            raise ValueError(f"{key} must include the default Pomodoro duration")
        if options != sorted(set(options)) or not 1 <= min(options) <= max(options) <= 1440:
            raise ValueError(f"{key} must be distinct, sorted and within 1–1440 minutes")
    if focus["breakPresets"] != [0, 5, 10]:
        raise ValueError("The engine supports Off, 5 and 10 minutes for breaks")
    positions = focus["immersivePositions"]
    if sorted(positions) != list(range(9)) or positions[0] != 4:
        raise ValueError("Immersive mode must start in the center and visit all nine positions")
    if focus["immersiveShiftSeconds"] <= 0:
        raise ValueError("Immersive mode must have a positive movement interval")


def component_metrics(spec):
    metrics = spec["metrics"].copy()
    reserved = set(spec["palette"] | spec["labels"] | spec["motion"] | spec["focus"])
    for component, values in spec["components"].items():
        for key, value in values.items():
            if key in metrics or key in reserved:
                raise ValueError(f"Duplicate design token: {component}.{key}")
            if type(value) is not int or value <= 0:
                raise ValueError(f"Expected a positive integer for {component}.{key}")
            metrics[key] = value
    for group in (("railWidth", "sidebarWidth", "sidebarMediumWidth", "sidebarWideWidth"),
                  ("sidebarThreshold", "sidebarMedium", "sidebarWide")):
        if any(metrics[a] >= metrics[b] for a, b in zip(group, group[1:])):
            raise ValueError(f"Expected increasing sizes: {group}")
    if metrics["railWidth"] - 2 * metrics["railInset"] < metrics["desktopTarget"]:
        raise ValueError("Compact navigation must leave room for a full control target")
    if metrics["playerCompactWidth"] >= metrics["playerWrapWidth"]:
        raise ValueError("The compact player must fit below the standard player width")
    if metrics["desktopTarget"] < 44 or metrics["mobileTarget"] < 48:
        raise ValueError("Minimum target sizes are 44 on desktop and 48 on phones")
    if max(metrics["headerCanvasPercent"], metrics["barCanvasPercent"]) >= 100:
        raise ValueError("The live backdrop must keep scrolling colors visible")
    if max(metrics["sidebarCanvasPercent"], metrics["sidebarSurfacePercent"]) >= 100:
        raise ValueError("The sidebar must let the native material show through")
    return metrics


def generate(check=False):
    colors = json.loads((brand / "brand.json").read_text())["colors"]
    spec = json.loads((brand / "design.json").read_text())
    palette = {k: [colors.get(c, c) for c in pair] for k, pair in spec["palette"].items()}
    validate(colors, palette, spec["focus"])
    swift = ["import SwiftUI", "", "enum Design {"]
    kotlin = ["package app.focuscore.planner", "", "object Design {"]
    cs = ["namespace Planner;", "", "static class Design", "{"]

    def rgb(hex_color):
        r, g, b = bytes.fromhex(hex_color[1:])
        return f"Color(red: {r}/255, green: {g}/255, blue: {b}/255)"

    for key, (light, dark) in palette.items():
        title = key[0].upper() + key[1:]
        swift += [f"    static func {key}(_ scheme: ColorScheme) -> Color {{",
                  f"        scheme == .dark ? {rgb(dark)} : {rgb(light)}", "    }"]
        kotlin.append(f"    fun {key}(dark: Boolean) = if (dark) 0xff{dark[1:]}.toInt() else 0xff{light[1:]}.toInt()")
        cs.append(f'    public static string {title}(bool dark) => dark ? "{dark}" : "{light}";')
    metrics = component_metrics(spec)
    for key, value in (metrics | spec["motion"] | spec["labels"] | spec["focus"]).items():
        title = key[0].upper() + key[1:]
        literal = json.dumps(value, ensure_ascii=False)
        size = ": CGFloat" if key in metrics else ""
        swift.append(f"    static let {key}{size} = {literal}")
        if isinstance(value, list):
            kotlin.append(f"    val {key} = listOf({literal[1:-1]})")
            cs.append(f"    public static readonly int[] {title} = {literal};")
        else:
            kind = "string" if isinstance(value, str) else "int"
            kotlin.append(f"    const val {key} = " + literal.replace("$", r"\$"))
            cs.append(f"    public const {kind} {title} = {literal};")
    for path, lines in [
        ("apple/App/Design.swift", swift),
        ("android/app/src/main/java/app/focuscore/planner/Design.kt", kotlin),
        ("windows/Design.cs", cs),
    ]:
        file = clients / path
        text = "\n".join(["// Generated by brand/design.py", *lines, "}", ""])
        if check:
            if file.read_text() != text:
                raise SystemExit(f"Stale {path}. Run python3 brand/design.py")
        else:
            file.write_text(text)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    generate(parser.parse_args().check)
