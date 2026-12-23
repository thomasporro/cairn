#!/bin/zsh
# Pre-renders all App Icon colour variants (Default + Dark) as padded 512x512 HEICs
# in Resources/AppIcons/ using Icon Composer's ictool.
#
# Forest Jade stays the default compiled AppIcon.icon (so NSApp.applicationIconImage = nil
# uses the real .icon with every macOS system look). All 9 variants are still rendered here
# so Settings > Appearance shows real Liquid Glass previews and non-default colours look
# crisp in the Dock.
set -euo pipefail
here=${0:A:h}
repo=${here:h}
src_icon="$repo/Icon/AppIcon.icon"
out_dir="$repo/Resources/AppIcons"

ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$ictool" ]] || { echo "ictool not found. Install Xcode 26 or later."; exit 1; }
[[ -d "$src_icon" ]] || { echo "missing $src_icon"; exit 1; }

mkdir -p "$out_dir"

python3 - "$src_icon" "$out_dir" "$ictool" <<'EOF'
import json, os, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

src_icon, out_dir, ictool = sys.argv[1], sys.argv[2], sys.argv[3]

variants = [
    ("forest-jade",     "srgb:0.12000,0.44000,0.35000,1.00000"),
    ("cobalt-blue",     "srgb:0.15000,0.38000,0.88000,1.00000"),
    ("deep-indigo",     "srgb:0.26000,0.22000,0.68000,1.00000"),
    ("ocean-teal",      "srgb:0.08000,0.48000,0.62000,1.00000"),
    ("graphite-slate",  "srgb:0.22000,0.25000,0.30000,1.00000"),
    ("warm-terracotta", "srgb:0.78000,0.31000,0.20000,1.00000"),
    ("amber-ochre",     "srgb:0.82000,0.50000,0.12000,1.00000"),
    ("crimson-berry",   "srgb:0.68000,0.15000,0.28000,1.00000"),
    ("plum-violet",     "srgb:0.48000,0.20000,0.62000,1.00000"),
]

with open(os.path.join(src_icon, "icon.json")) as f:
    base_json = json.load(f)

def render_variant(item):
    slug, srgb = item
    tmp = tempfile.mkdtemp(prefix=f"cairn-icon-{slug}-")
    try:
        icon_copy = os.path.join(tmp, "AppIcon.icon")
        shutil.copytree(src_icon, icon_copy)
        # The first variant is the color in icon.json, which nightly builds use in a sky.
        data = json.loads(json.dumps(base_json).replace(variants[0][1], srgb))
        with open(os.path.join(icon_copy, "icon.json"), "w") as f:
            json.dump(data, f, indent=2)

        for rendition, suffix in (("Default", "light"), ("Dark", "dark")):
            raw_png = os.path.join(tmp, f"{slug}-{suffix}-raw.png")
            padded_png = os.path.join(tmp, f"{slug}-{suffix}-padded.png")
            out_heic = os.path.join(out_dir, f"icon-{slug}-{suffix}.heic")

            subprocess.run([
                ictool, icon_copy,
                "--export-image", "--output-file", raw_png,
                "--platform", "macOS", "--rendition", rendition,
                "--width", "412", "--height", "412", "--scale", "1"
            ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            subprocess.run([
                "sips", "--padToHeightWidth", "512", "512",
                raw_png, "--out", padded_png
            ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            subprocess.run([
                "sips", "-s", "format", "heic",
                padded_png, "--out", out_heic
            ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

with ThreadPoolExecutor(max_workers=6) as ex:
    list(ex.map(render_variant, variants))

print(f"wrote {len(variants) * 2} icon variants to {out_dir}")
EOF
