#!/usr/bin/env python3
"""Importa um GLB do Sculta no Studio aberto, usando só o MCP do Roblox (sem mouse/teclado).

Uso:
  python tools/sculta/import_studio.py parada_onibus
  python tools/sculta/import_studio.py parada_onibus --ajustar game.ServerStorage.ScultaModelos.parada_onibus

Sem --ajustar: envia out/<nome>.glb à sua conta (Open Cloud), insere e ajusta.
Com --ajustar: só ajusta escala, giro, cor e ancoragem de um modelo que já está no place.

Requer a pasta tools/sculta/out aprovada em Assistant Settings -> MCP Permissions e o Studio em modo Edit.
"""
import argparse
import glob
import json
import os
import re
import struct
import subprocess
import sys
import time
from pathlib import Path

OUT = Path(__file__).resolve().parent / "out"
STUD_M = 0.28
FOLDER = "ScultaModelos"


class StudioMCP:
    def __init__(self):
        found = glob.glob(os.path.expandvars(r"%LOCALAPPDATA%\Roblox\Versions\*\StudioMCP.exe"))
        if not found:
            sys.exit("StudioMCP.exe não encontrado (Roblox Studio instalado?)")
        self.proc = subprocess.Popen([max(found, key=os.path.getmtime)], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        self.last_id = 0
        self.rpc("initialize", {"protocolVersion": "2024-11-05", "capabilities": {},
                                "clientInfo": {"name": "sculta-import", "version": "1"}})
        self.send({"method": "notifications/initialized"})
        time.sleep(3)  # tempo para o Studio se anunciar ao servidor
        studios = json.loads(self.call("list_roblox_studios"))["studios"]
        if len(studios) != 1:
            sys.exit(f"Abra exatamente um place no Studio (encontrados: {len(studios)})")
        self.studio = studios[0]["id"]

    def send(self, message):
        self.proc.stdin.write((json.dumps({"jsonrpc": "2.0", **message}) + "\n").encode())
        self.proc.stdin.flush()

    def rpc(self, method, params):
        self.last_id += 1
        self.send({"id": self.last_id, "method": method, "params": params})
        while True:
            line = self.proc.stdout.readline()
            if not line:
                sys.exit("StudioMCP encerrou a conexão")
            reply = json.loads(line)
            if reply.get("id") == self.last_id:
                if "error" in reply:
                    sys.exit(f"Erro do MCP: {reply['error']}")
                return reply["result"]

    def call(self, tool, **arguments):
        if tool != "list_roblox_studios":
            arguments["studio_id"] = self.studio
        result = self.rpc("tools/call", {"name": tool, "arguments": arguments})
        text = "\n".join(c.get("text", "") for c in result.get("content", []))
        if result.get("isError"):
            sys.exit(f"{tool}: {text}")
        return text

    def lua(self, code):
        return self.call("execute_luau", datamodel_type="Edit", code=code)


def read_glb(path: Path) -> dict:
    """Centro (em studs, já no referencial do Studio) e cor sRGB de cada parte."""
    data = path.read_bytes()
    gltf = json.loads(data[20 : 20 + struct.unpack_from("<I", data, 12)[0]])
    if any(k in n for n in gltf["nodes"] for k in ("matrix", "translation", "rotation", "scale")):
        sys.exit("GLB com transformações nos nós: não suportado")
    parts, lo, hi = {}, [1e9] * 3, [-1e9] * 3
    for mesh in gltf["meshes"]:
        prim = mesh["primitives"][0]
        acc = gltf["accessors"][prim["attributes"]["POSITION"]]
        lo = [min(a, b) for a, b in zip(lo, acc["min"])]
        hi = [max(a, b) for a, b in zip(hi, acc["max"])]
        x, y, z = [(a + b) / 2 / STUD_M for a, b in zip(acc["min"], acc["max"])]
        linear = [1, 1, 1]
        if "material" in prim:
            linear = gltf["materials"][prim["material"]].get("pbrMetallicRoughness", {}).get("baseColorFactor", linear)
        srgb = [12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055 for c in linear[:3]]
        # mesmo giro de 180° que o Importer do Studio aplica
        parts[mesh["name"]] = {"pos": [-x, y, -z], "color": [round(c * 255) for c in srgb]}
    return {"parts": parts, "count": len(parts), "height": (hi[1] - lo[1]) / STUD_M}


FINISH = r"""
local H = game:GetService("HttpService")
local spec = H:JSONDecode([==[%s]==])
local model = %s
local function partName(p)
    local i = p
    while i and i ~= model do
        local n = i.Name:gsub("_Node$", "")
        if spec.parts[n] then return n end
        i = i.Parent
    end
    return nil
end
local parts = {}
for _, p in model:GetDescendants() do
    if p:IsA("BasePart") then
        local n = partName(p)
        if n then parts[n] = p end
    end
end
for n in spec.parts do
    if not parts[n] then error("parte ausente no modelo: " .. n) end
end
local _, size = model:GetBoundingBox()
model:ScaleTo(model:GetScale() * spec.height / size.Y)

local function centroid(list)
    local sum, count = Vector3.zero, 0
    for _, v in list do sum += v count += 1 end
    return sum / count
end
local actual, expected = {}, {}
for n, p in parts do
    actual[n] = p.Position
    expected[n] = Vector3.new(table.unpack(spec.parts[n].pos))
end
local ca, ce = centroid(actual), centroid(expected)
-- ângulo de giro (em Y) que melhor alinha as partes; a inserção pode vir em qualquer ângulo
local dot, cross = 0, 0
for n in parts do
    local a, e = actual[n] - ca, expected[n] - ce
    dot += e.X * a.X + e.Z * a.Z
    cross += e.X * a.Z - e.Z * a.X
end
local best = CFrame.Angles(0, math.atan2(cross, dot), 0)
local bestError = 0
for n in parts do bestError += (best * (actual[n] - ca) - (expected[n] - ce)).Magnitude end
if bestError / spec.count > 0.2 then error("o modelo não corresponde ao GLB (erro " .. bestError / spec.count .. " studs)") end
-- gira em torno do centroide e leva a origem do script para o centro do chão (0, 0, 0)
local move = CFrame.new(ce) * best * CFrame.new(-ca)
model:PivotTo(move * model:GetPivot())
model.WorldPivot = CFrame.identity

-- "eixo" é só o marcador que fixa o giro (peças simétricas); não vai para o jogo
local marker = parts.eixo
if marker then
    parts.eixo = nil
    marker:Destroy()
end
for n, p in parts do
    local c = spec.parts[n].color
    p.Name = n
    p.CanCollide = true
    p.Color = Color3.fromRGB(c[1], c[2], c[3])
    p.Anchored = true
end
local _, final = model:GetBoundingBox()
local folder = game.ServerStorage:FindFirstChild("%s") or Instance.new("Folder")
folder.Name = "%s"
folder.Parent = game.ServerStorage
for _, d in model:GetDescendants() do
    if d:IsA("PackageLink") then d:Destroy() end
end
-- a pasta é do script: uma nova importação substitui o modelo de mesmo nome
for _, old in folder:GetChildren() do
    if old ~= model and old.Name == model.Name then old:Destroy() end
end
model.Parent = folder
return ("%%s: %%.2f x %%.2f x %%.2f studs, giro corrigido, erro medio %%.3f"):format(
    model:GetFullName(), final.X, final.Y, final.Z, bestError / spec.count)
"""


def finish(mcp: StudioMCP, spec: dict, instance: str) -> None:
    print(mcp.lua(FINISH % (json.dumps(spec), instance, FOLDER, FOLDER)))


def body_json(text: str) -> dict:
    return json.JSONDecoder().raw_decode(text[text.index("{"):])[0]


def upload(mcp: StudioMCP, name: str, glb: Path) -> str:
    kind, creator = mcp.lua("return game.CreatorType.Name..' '..game.CreatorId").split()[-2:]
    owner = {"userId" if kind == "User" else "groupId": creator}
    reply = mcp.call(
        "open_cloud_invoke", method="POST", endpoint="/assets/v1/assets", scopes=["asset:read", "asset:write"],
        body=json.dumps({"request": {"assetType": "Model", "displayName": name,
                                     "description": "Gerado com Sculta", "creationContext": {"creator": owner}}}),
        files=[{"name": "fileContent", "path": str(glb), "contentType": "model/gltf-binary"}])
    operation = re.search(r"operations/([\w-]+)", reply)
    if not operation:
        sys.exit(f"Upload recusado: {reply}")
    for _ in range(30):
        time.sleep(3)
        reply = mcp.call("open_cloud_invoke", method="GET", scopes=["asset:read"],
                         endpoint=f"/assets/v1/operations/{operation.group(1)}")
        status = body_json(reply)
        if status.get("done"):
            if "response" not in status:
                sys.exit(f"Upload falhou: {reply}")
            return str(status["response"]["assetId"])
    sys.exit("Upload não terminou em 90 s")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("nome")
    parser.add_argument("--ajustar", metavar="INSTANCIA", help="só ajusta um modelo já presente no place")
    args = parser.parse_args()
    if not re.fullmatch(r"\w+", args.nome):
        sys.exit("Nome inválido")
    if args.ajustar and not re.fullmatch(r"game(\.\w+)+", args.ajustar):
        sys.exit("Use um caminho como game.ServerStorage.ScultaModelos.nome")
    glb = OUT / f"{args.nome}.glb"
    if not glb.exists():
        sys.exit(f"{glb} não existe: rode python tools/sculta/build.py {args.nome}")
    spec = read_glb(glb)
    mcp = StudioMCP()
    instance = args.ajustar
    if not instance:
        asset_id = upload(mcp, args.nome, glb)
        print(f"asset {asset_id}")
        mcp.call("insert_asset", assetId=asset_id, assetName=args.nome, assetType="Model",
                 parentPath="game.ServerStorage")
        instance = f"game.ServerStorage.{args.nome}"
    finish(mcp, spec, instance)
    mcp.proc.kill()


if __name__ == "__main__":
    main()
