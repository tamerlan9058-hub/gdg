"""Convert a Unity PlanetShape JSON dump (JsonUtility) into a Luau table body for PlanetSpec.shape.

Usage: python shape_to_luau.py planet3_shape.json > shape.luau
PascalCase keys become camelCase (the names src/shared/PlanetRelief reads), colors become Color3.
"""
import json
import sys

d = json.load(open(sys.argv[1], encoding="utf-8"))


def camel(k):
    return k[0].lower() + k[1:]


def num(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    r = repr(float(v))
    return r[:-2] if r.endswith(".0") else r


lines = []
for k, v in d.items():
    if isinstance(v, dict) and set(v) >= {"r", "g", "b"}:
        lines.append(f"\t{camel(k)} = Color3.new({num(v['r'])}, {num(v['g'])}, {num(v['b'])}),")
    elif isinstance(v, (int, float, bool)):
        lines.append(f"\t{camel(k)} = {num(v)},")
    else:
        lines.append(f"\t-- {camel(k)}: {json.dumps(v)}")
print("\n".join(lines))
