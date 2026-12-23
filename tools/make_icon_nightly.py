#!/usr/bin/env python3
"""Puts a night sky behind the icon, for nightly builds. Changes the given AppIcon.icon in place.

Usage: tools/make_icon_nightly.py <AppIcon.icon>     tools/release.sh --nightly runs it on its own copy

make_icon.sh and make_icon_variants.sh then draw the sky above each of the icon colors.
"""
import json, pathlib, random, sys

icon = pathlib.Path(sys.argv[1])
data = json.loads((icon / "icon.json").read_text())
color = data.pop("fill")["automatic-gradient"]
sky = {
    "linear-gradient": ["srgb:0.03000,0.04500,0.14000,1.00000", color],
    "orientation": {"start": {"x": 0.5, "y": 0.35}, "stop": {"x": 0.5, "y": 1.15}},
}
# Left alone, the dark look makes the background black and draws the sky inside the stones.
white = {"solid": "extended-gray:1.00000,1.00000"}
data["fill-specializations"] = [{"value": sky}, {"appearance": "dark", "value": sky}]

# Few and large, so that they survive at Dock size. A fixed seed gives the same sky in every build.
stars = random.Random(7)
placed = []
while len(placed) < 26:
    x, y = stars.uniform(90, 934), stars.uniform(80, 600)
    on_the_cairn = abs(x - 512) < 130 + max(0, y - 170) * 0.45 and y > 130
    if not on_the_cairn and all((x - a) ** 2 + (y - b) ** 2 > 85 ** 2 for a, b in placed):
        placed.append((x, y))
dots = "\n".join(
    f'  <circle cx="{x:.0f}" cy="{y:.0f}" r="{12 if i % 5 == 0 else stars.uniform(4.5, 8):.1f}" '
    f'fill="#FFFFFF" fill-opacity="{1 if i % 5 == 0 else stars.uniform(0.55, 0.9):.2f}"/>'
    for i, (x, y) in enumerate(placed))
(icon / "Assets/stars.svg").write_text(
    f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">\n{dots}\n</svg>\n')
data["groups"].append({
    "layers": [{"glass": False, "image-name": "stars.svg", "name": "stars"}],
    "shadow": {"kind": "none", "opacity": 0}, "translucency": {"enabled": False, "value": 0.5},
})
for group in data["groups"]:
    for layer in group["layers"]:
        layer["fill-specializations"] = [{"appearance": "dark", "value": white}]
(icon / "icon.json").write_text(json.dumps(data, indent=2))
