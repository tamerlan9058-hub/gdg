"""Side-by-side of a Unity and a Roblox screenshot, plus average colors of matching regions.

Usage: python compare.py unity.png roblox.jpg out.png
Regions (fractions of the frame): sky at the zenith, sky at the horizon, ground near the bottom corners
(away from the character in the middle).
"""
import sys
from PIL import Image, ImageDraw

REGIONS = {
    "небо вверху": (0.05, 0.02, 0.95, 0.10),
    "небо у горизонта": (0.30, 0.22, 0.70, 0.27),
    "земля слева внизу": (0.02, 0.80, 0.25, 0.98),
    "земля справа внизу": (0.75, 0.80, 0.98, 0.98),
    "даль у горизонта": (0.55, 0.36, 0.95, 0.42),
}


def mean(img, box):
    w, h = img.size
    crop = img.crop((int(box[0] * w), int(box[1] * h), int(box[2] * w), int(box[3] * h))).convert("RGB")
    px = list(crop.getdata())
    n = len(px)
    return tuple(round(sum(p[i] for p in px) / n) for i in range(3))


u = Image.open(sys.argv[1]).convert("RGB")
r = Image.open(sys.argv[2]).convert("RGB")
H = 540
u2 = u.resize((round(u.width * H / u.height), H))
r2 = r.resize((round(r.width * H / r.height), H))
out = Image.new("RGB", (u2.width + r2.width + 10, H + 40), (20, 20, 20))
out.paste(u2, (0, 40))
out.paste(r2, (u2.width + 10, 40))
d = ImageDraw.Draw(out)
d.text((10, 10), "Unity", fill=(255, 255, 255))
d.text((u2.width + 20, 10), "Roblox", fill=(255, 255, 255))
out.save(sys.argv[3])
for name, box in REGIONS.items():
    print(f"{name}: Unity {mean(u, box)}  Roblox {mean(r, box)}")
print("OUT:", sys.argv[3])
