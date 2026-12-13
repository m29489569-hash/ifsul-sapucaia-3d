# Sculta — modelagem 3D por script (ferramenta auxiliar)

[Sculta](https://github.com/wrong-nebula/sculta) é um motor de modelagem 3D headless (Rust/WASM, GPL-3.0). É **mais uma opção**: não substitui `CampusBuilder`, o pipeline de `tools/city/` nem os assets existentes.

Versão fixada: `sculta-3d@0.4.6`. O projeto muda rápido; antes de atualizar, releia o README e rode `npx -y sculta-3d spec`.

## Quando usar

- Props hard-surface: mobiliário urbano, placas, grades, caixas, barris, portas, peças modulares e variações.
- Peças que Parts simples não resolvem bem (chanfros, furos, tubos curvos).
- Malhas simples de colisão e prévias PNG antes de importar.

## Quando não usar

- Personagens, hordas R15, rigging e animação.
- Modelagem orgânica (árvores detalhadas, terreno) e texturas pintadas.
- Salas do câmpus e ruas geradas a partir de `data/` (pipelines próprios). Os prédios da cidade mantêm o corpo do tile; o Sculta só faz as peças (ver abaixo).
- Veículos do tráfego (contrato próprio em `src/server/TrafficTemplates.luau`).
- Scripts Luau.

## Instalar e rodar

Requer Node.js 18+ (nada a instalar; `npx` baixa o pacote). Python 3 para o `build.py`.

```powershell
python tools/sculta/build.py
```

```powershell
python tools/sculta/build.py parada_onibus
```

```powershell
npx -y sculta-3d@0.4.6 lint tools/sculta/scripts/parada_onibus.sculta
```

- `scripts/*.sculta`: fonte versionada.
- `out/`: GLB e PNG gerados (no `.gitignore`).
- MCP: servidor `sculta` em `.mcp.json` na raiz. O Claude Code pede aprovação na próxima sessão.

## Convenções

| Item | Regra |
| --- | --- |
| Unidade | **Metros** no script (mesma de `data/*.json`). Não usar `units()` nem converter para studs. |
| Escala no Studio | Importer com **Scale Unit = Meter** → 25/7 studs por metro (1 stud = 0,28 m). |
| Eixos | No script: Z para cima, **-Y = frente**, que vira **-Z** (LookVector) no Studio. O Importer gira o GLB 180°: `(x, y, z)` do script vira `(-x, z, y)` no modelo. |
| Origem | Centro da base, no chão. |
| Formato | `.glb`, exportado com `--scene`. |
| Partes | Uma parte nomeada por cor/material; cada uma vira um MeshPart. |
| Polígonos | Limite do Roblox: 20.000 triângulos por malha. Meta do projeto: até 2.000 por prop (mobile). Cilindros com `segs=12`. |
| Geometria | Watertight (`--strict`), sem espessura zero, `lint` sem avisos. |

## Importar pelo MCP do Roblox (sem mouse nem teclado)

```powershell
python tools/sculta/import_studio.py parada_onibus
```

Requisitos: um único place aberto em modo Edit e, em **Assistant Settings → MCP Permissions**, a pasta `tools/sculta/out` aprovada para upload, com os escopos `asset:read` e `asset:write`. O script envia o GLB à sua conta (Open Cloud), insere o modelo em `ServerStorage.ScultaModelos` e ajusta escala, giro, cor, origem e ancoragem.

Para ajustar um modelo que já está no place:

```powershell
python tools/sculta/import_studio.py parada_onibus --ajustar game.ServerStorage.ScultaModelos.parada_onibus
```

Testado de ponta a ponta em 13/12/2026. Pelo Open Cloud o modelo chega num ângulo qualquer (o script corrige) e como package (o script remove o `PackageLink`). Cada execução cria um asset novo na sua conta e substitui o modelo de mesmo nome em `ScultaModelos`.

A permissão de upload vale só para `tools/sculta/out`; para revogar, remova a pasta na mesma tela e salve.

## Importar manualmente no Roblox Studio

1. **File → Import** e escolha `tools/sculta/out/<nome>.glb`.
2. Em **File Geometry**, defina **Scale Unit = Meter** (o padrão é Studs e o modelo sai pequeno). Scale Factor = 1.
3. Deixe **Merge Meshes desligado** e **Anchored ligado**. World Forward = Front, World Up = Top (padrões).
4. Importe. O Studio envia as malhas como assets para a sua conta (há `rbxassetid` mesmo com **Upload to Roblox** desmarcado, que só evita adicioná-las ao inventário). O modelo aparece perto da câmera: posicione-o depois.
5. **Escala:** selecione o Model e rode na Command Bar; compare com o tamanho impresso pelo `build.py`.
   ```lua
   print(game.Selection:Get()[1]:GetExtentsSize())
   ```
6. **Orientação:** a base deve estar no chão e o teto em cima. Na parada, o lado aberto é a frente (-Z do modelo) e a placa fica no lado +X do Studio.
7. **Cor e material:** aplique no Studio (ver abaixo), sem depender dos materiais do GLB.
8. **Colisão:** peças vazadas (a `estrutura`) precisam de `Default` ou `PreciseConvexDecomposition`; `Box` fecha o vão do abrigo. Peças maciças podem usar `Box`. Confira caminhando por dentro em Play.
9. Guarde o modelo fora de `Workspace.IFSul_Campus` (essa pasta é reconstruída pelo `CampusBuilder`).

### Cores da parada de ônibus

Com o Model importado selecionado, na Command Bar:

```lua
local S={estrutura={Color3.fromRGB(51,56,61),Enum.Material.Metal},poste_placa={Color3.fromRGB(51,56,61),Enum.Material.Metal},cobertura={Color3.fromRGB(47,158,65),Enum.Material.SmoothPlastic},fundo={Color3.fromRGB(217,222,224),Enum.Material.SmoothPlastic},banco={Color3.fromRGB(140,92,51),Enum.Material.Wood},placa={Color3.fromRGB(20,82,179),Enum.Material.SmoothPlastic}} for _,p in game.Selection:Get()[1]:GetDescendants() do if p:IsA("MeshPart") then local i=p while i do local s=S[(i.Name:gsub("_Node$",""))] if s then p.Color=s[1] p.Material=s[2] break end i=i.Parent end end end
```

## Testado no Studio (13/12/2026)

Importação da parada com Scale Unit = Meter: tamanho 14,64 × 9,36 × 6,79 studs (igual ao previsto), origem no chão e frente em -Z. Os materiais do GLB **não chegam**: tudo entra cinza. No Studio em português, `Meter` aparece como "Medidor" e `Studs` como "Quadrícula"; o aviso sobre a razão 25:7 ao escolher a unidade é esperado. Colisão conferida por consulta espacial em modo Edit, não em Play.

## Modelo para uma peça nova

Salve em `scripts/<nome>.sculta`:

```text
# <Nome da peça>
# Unidade: metros. Z = cima, -Y = frente. Origem: centro da base.

# --- Parâmetros ---
largura = 1.0
profundidade = 0.6
altura = 0.8

corpo = box(largura, profundidade, altura, z0=0)
  | bevel(vertical, 0.03)
  | mat("corpo", color=(0.6, 0.4, 0.2))
tampa = box(largura + 0.04, profundidade + 0.04, 0.05, z0=altura)
  | mat("tampa", color=(0.2, 0.2, 0.2))
```

## Kit de construções da cidade

`src/server/CityBuildingKit.luau` troca, na decodificação de cada tile, as cunhas e caixas de porta/janela por estas malhas. O corpo do prédio (cor, material, colisão) continua sendo a Part do tile, e nenhum tile precisa ser regerado. Sem os modelos em `ServerStorage.ScultaModelos`, a cidade aparece só com Parts.

| Script | Uso |
| --- | --- |
| `casa_telhado_duas_aguas`, `casa_telhado_quatro_aguas` | telhado das casas |
| `casa_porta`, `casa_janela`, `casa_janela_veneziana`, `casa_chamine` | fachada e churrasqueira das casas |
| `comercio_porta_enrolar`, `comercio_toldo` | térreo de comércios e galpões |
| `telhado_caixa_dagua`, `predio_ar_condicionado` | prédios de laje |
| `muro_portao`, `muro_grade`, `casa_padrao_luz`, `casa_antena` | muros, portões, relógio de luz e parabólica |

`CityYards.luau` monta os muros depois de ler o tile (sem invadir via, calçada ou parede) e `CampusNeighbors.server.luau` aplica o mesmo kit às casas vizinhas do câmpus.

Para refazer o kit num place novo, rode `build.py` e depois `import_studio.py <nome>` para cada script da tabela, e **salve o place**: os modelos ficam nele, não no repositório.

O marcador `eixo` de cada script fixa o giro na importação (peças simétricas chegariam em ângulo indefinido); o `import_studio.py` o apaga.

## Licença

A GPL-3.0 cobre o código do Sculta, não o que se cria com ele: pela [FAQ da GPL](https://www.gnu.org/licenses/gpl-faq.html#GPLOutput), a saída de um programa não é coberta, salvo quando o programa copia partes de si para a saída. Modelos feitos de primitivas próprias podem ser usados no jogo. O repositório não inclui nem distribui o Sculta (o `npx` o baixa). Ressalva: `text3d` embute glifos do próprio programa e não foi analisado; para texto, use `SurfaceGui` no Studio. Isto não é parecer jurídico.

## Referências

- [Importer do Studio](https://create.roblox.com/docs/studio/importer)
- [Especificações de malha](https://create.roblox.com/docs/art/modeling/specifications)
- [Mudança de escala do Importer (25:7)](https://devforum.roblox.com/t/more-control-over-importer-custom-scale-factor-and-updated-unit-conversions/4644371)
