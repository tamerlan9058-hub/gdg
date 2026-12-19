"""Перекладывает грани неба из Unity (sky_cube.cs) в грани Sky Roblox.

Usage: python sky_faces.py <mode>   (day | space)
Читает shots/sky/<mode>_<px|nx|py|ny|pz|nz>.png, пишет shots/sky/rbx_<mode>_<Bk|Dn|Ft|Lf|Rt|Up>.png.

Раскладку Roblox проверили тестовыми гранями (2026-12-18): Ft смотрит в -Z, Bk в +Z, Lf в +X, Rt в -X,
все боковые стоят верхом к +Y; у Up верх картинки к +X, у Dn — к -X. Снимки Unity сделаны в осях
стартовой рамки (right = +X, up = +Y, back = +Z), поэтому боковые грани ложатся как есть, а верх и низ
нужно повернуть: у py верх к -Z, у ny — к +Z.
"""
import os
import sys

from PIL import Image

SKY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "shots", "sky")
mode = sys.argv[1]

FACES = {
    "Ft": ("nz", None),
    "Bk": ("pz", None),
    "Lf": ("px", None),
    "Rt": ("nx", None),
    "Up": ("py", Image.Transpose.ROTATE_270),  # 90° по часовой
    "Dn": ("ny", Image.Transpose.ROTATE_90),   # 90° против часовой
}

for face, (src, turn) in FACES.items():
    img = Image.open(os.path.join(SKY, f"{mode}_{src}.png")).convert("RGB")
    if turn is not None:
        img = img.transpose(turn)
    out = os.path.join(SKY, f"rbx_{mode}_{face}.png")
    img.save(out, optimize=True)
    print(face, "<-", src, os.path.getsize(out))
