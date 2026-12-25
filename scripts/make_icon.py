"""Verify the committed PAXDOC app icon; never regenerate/overwrite it.

The icon artwork is committed in the asset catalog (1024x1024 PNG, RGB,
no alpha, full-bleed square; Apple applies the rounded-corner mask).
CI runs this script before building, so it only validates compliance.
"""
from PIL import Image
import json, os, sys

d = "Scanova/Assets.xcassets/AppIcon.appiconset"
contents = json.load(open(os.path.join(d, "Contents.json")))
for entry in contents["images"]:
    path = os.path.join(d, entry["filename"])
    if not os.path.exists(path):
        sys.exit(f"missing icon file: {path}")
    img = Image.open(path)
    if img.mode != "RGB":
        sys.exit(f"icon must have no alpha (RGB): {path} is {img.mode}")
    size = entry["size"].split("x")[0]
    scale = int(entry["scale"].rstrip("x"))
    expected = int(float(size) * scale)
    if img.size != (expected, expected):
        sys.exit(f"icon size mismatch: {path} is {img.size}, expected {expected}x{expected}")
print("app icon verified (committed artwork, Apple sizes, no alpha)")
