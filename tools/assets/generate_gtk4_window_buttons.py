#!/usr/bin/env python3
"""Regenerate only the image-layer rules in the packaged GTK 4 stylesheet."""

import argparse
import base64
from pathlib import Path
import re


STYLESHEET = Path(__file__).resolve().parents[2] / "shared/gtk/gtk-4.0.css"
BUTTONS = {
    "close": ("#ff5f57", "#e0443e", ("0.565", "0.188")),
    "minimize": ("#febc2e", "#dea123", ("0.627", "0.209")),
    "maximize": ("#28c840", "#1aab29", ("0.565", "0.188")),
}
BACKDROP = "#9a9a9e", "#828286"
GLYPH_PATHS = {
    "close": "M3.92 3.92L10.08 10.08M10.08 3.92L3.92 10.08",
    "minimize": "M3.92 7H10.08",
    "maximize": "M3.22 3.22H8.66L3.22 8.66ZM10.78 10.78H5.34L10.78 5.34Z",
    "restore": "M6.77 6.77H1.33L6.77 1.33ZM7.23 7.23H12.67L7.23 12.67Z",
}


def svg_url(size: int, contents: str, scale: int) -> str:
    pixels = size * scale
    view_box = f' viewBox="0 0 {size} {size}"' if scale != 1 else ""
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{pixels}" height="{pixels}"{view_box}>{contents}</svg>'
    data = base64.b64encode(svg.encode("ascii")).decode("ascii")
    return f'url("data:image/svg+xml;base64,{data}")'


def image(size: int, contents: str) -> str:
    # GTK rasterizes SVG backgrounds at their intrinsic size. Keep the
    # resolutions in one CSS layer so the glyph can still be hidden by index.
    variants = ", ".join(svg_url(size, contents, scale) for scale in range(1, 5))
    return f"-gtk-scaled({variants})"


def glyph(kind):
    if kind in ("close", "minimize"):
        paint = 'fill="none" stroke="black" stroke-opacity=".627" stroke-width="2.24" stroke-linecap="round"'
    else:
        paint = 'fill="black" fill-opacity=".753"'
    return image(14, f'<path d="{GLYPH_PATHS[kind]}" {paint}/>')


def light(fill, stroke):
    return image(14, f'<circle cx="7" cy="7" r="6.625" fill="{fill}" stroke="{stroke}" stroke-width="0.75"/>')


def ring(stroke, opacity):
    strong, soft = opacity
    rings = (("8.5", strong, "1.2"), ("8.85", soft, "0.6"), ("8.15", soft, "0.6"))
    return image(28, "".join(
        f'<circle cx="14" cy="14" r="{radius}" fill="none" stroke="{stroke}" '
        f'stroke-opacity="{alpha}" stroke-width="{width}"/>'
        for radius, alpha, width in rings
    ))


def rules(backdrop):
    # Put each maximized-window restore rule after its matching maximize rule.
    # This preserves all selector order and specificity across the state matrix.
    selectors = [(button, button, "") for button in BUTTONS]
    selectors.append(("maximize", "restore", "window.maximized "))
    for hover in (False, True):
        state = (":backdrop" if backdrop else "") + (":hover" if hover else "")
        for button, glyph_kind, prefix in selectors:
            fill, stroke, opacity = BUTTONS[button]
            # GTK paints the first layer on top; the hover-only glyph setting
            # relies on its index. The ring keeps the accent even in backdrop.
            layers = [glyph(glyph_kind), light(*(BACKDROP if backdrop else (fill, stroke)))]
            if hover:
                layers.append(ring(stroke, opacity))
            urls = ",\n        ".join(layers)
            yield f"{prefix}windowcontrols button.{button}{state} > image {{\n    background-image: {urls};\n}}"


def refresh_stylesheet(css):
    for region, backdrop in (("foreground", False), ("backdrop", True)):
        begin = f"/* BEGIN GENERATED GTK 4 {region} layers */"
        end = f"/* END GENERATED GTK 4 {region} layers */"
        pattern = re.escape(begin) + r"\n.*?" + re.escape(end)
        if css.count(begin) != 1 or css.count(end) != 1 or not re.search(pattern, css, re.S):
            raise ValueError(f"Expected one generated GTK 4 {region} region")
        block = "\n".join((begin, *rules(backdrop), end))
        css = re.sub(pattern, lambda _: block, css, flags=re.S)
    return css


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify that the packaged CSS is up to date")
    args = parser.parse_args()
    current = STYLESHEET.read_text(encoding="utf-8")
    generated = refresh_stylesheet(current)
    if args.check:
        if current != generated:
            parser.exit(1, "GTK 4 CSS is stale; run python3 tools/assets/generate_gtk4_window_buttons.py\n")
    elif current != generated:
        STYLESHEET.write_text(generated, encoding="utf-8")


if __name__ == "__main__":
    main()
