#!/usr/bin/env python3
"""Gera GLB + prévia PNG de todos os scripts de tools/sculta/scripts.

Uso: python tools/sculta/build.py [nome ...]
"""
import json
import shutil
import struct
import subprocess
import sys
from pathlib import Path

PACKAGE = "sculta-3d@0.4.6"
STUD_M = 0.28
MAX_TRIANGLES = 20_000  # limite do Roblox por MeshPart

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "out"


def sculta(*args: str) -> None:
    npx = shutil.which("npx")
    if not npx:
        sys.exit("npx não encontrado: instale o Node.js 18+")
    subprocess.run([npx, "-y", PACKAGE, *args], check=True)


def report(glb: Path) -> bool:
    data = glb.read_bytes()
    size = struct.unpack_from("<I", data, 12)[0]
    gltf = json.loads(data[20 : 20 + size])
    lo, hi, ok = [float("inf")] * 3, [float("-inf")] * 3, True
    for mesh in gltf["meshes"]:
        triangles = 0
        for prim in mesh["primitives"]:
            pos = gltf["accessors"][prim["attributes"]["POSITION"]]
            index = prim.get("indices")
            triangles += (gltf["accessors"][index] if index is not None else pos)["count"] // 3
            lo = [min(a, b) for a, b in zip(lo, pos["min"])]
            hi = [max(a, b) for a, b in zip(hi, pos["max"])]
        over = triangles > MAX_TRIANGLES
        ok = ok and not over
        print(f"  {mesh.get('name', '?'):<16} {triangles:>6} triângulos{'  ACIMA DO LIMITE' if over else ''}")
    studs = [(b - a) / STUD_M for a, b in zip(lo, hi)]
    print(f"  tamanho esperado no Studio (X, Y, Z): {studs[0]:.2f} x {studs[1]:.2f} x {studs[2]:.2f} studs")
    return ok


def main() -> None:
    OUT.mkdir(exist_ok=True)
    names = sys.argv[1:]
    scripts = [ROOT / "scripts" / f"{n}.sculta" for n in names] or sorted((ROOT / "scripts").glob("*.sculta"))
    ok = True
    for script in scripts:
        glb = OUT / f"{script.stem}.glb"
        print(f"== {script.stem}", flush=True)
        sculta("eval", "--strict", "--scene", "--out", str(glb), "--render", str(OUT / f"{script.stem}.png"),
               "--size", "1024", str(script))
        ok = report(glb) and ok
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
