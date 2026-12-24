<div align="center">

# 🏛️ IFSul — Câmpus Sapucaia do Sul 3D (Roblox)

**Gêmeo Digital e Exploração Interativa 3D em Escala Métrica 1:1 no Roblox Studio**  
*Instituto Federal de Educação, Ciência e Tecnologia Sul-rio-grandense (RS)*

[![Roblox Studio](https://img.shields.io/badge/Platform-Roblox_Studio-00A2FF?logo=roblox&logoColor=white)](https://create.roblox.com/)
[![Luau](https://img.shields.io/badge/Language-Luau_Strict-2F9E41)](https://luau.org/)
[![OpenStreetMap](https://img.shields.io/badge/Geodata-OpenStreetMap_1%3A1-7EBC6F?logo=openstreetmap&logoColor=white)](https://www.openstreetmap.org/way/333342533)
[![License: MIT](https://img.shields.io/badge/License-MIT_%2F_CC0-blue.svg)](LICENSE)

</div>

---

![Vista Aérea do Câmpus no Roblox Studio](docs/screenshots/01_aerial_campus.jpg)

## 📖 Visão Geral

**IFSul — Câmpus Sapucaia do Sul 3D** é uma reconstrução tridimensional interativa e georreferenciada do câmpus localizado na **Av. Copacabana, 100 — Bairro Piratini, Sapucaia do Sul/RS**, construída para **Roblox Studio** em **escala métrica real 1:1** (`1 stud = 0,28 m`).

O projeto reproduz os **38.600 m²** do terreno (~16.000 m² construídos) a partir do **OpenStreetMap (`way/333342533`)**, **ortofoto aérea** e **Mapa Oficial das Salas (DEPEN Sapucaia)**, com:

- 🏛️ **16 edificações reais** em escala 1:1 (portas de `2,1 m = 7,5 studs`, pé-direito de `4,8 m = 17,14 studs`), logo 3D institucional, caixa d'água, ginásio coberto, quadras esportivas, lago dos patos, estacionamentos e Av. Copacabana.
- 🚪 **92 salas e ambientes internos mobiliados** e navegáveis a pé por todos os setores (`Setores 100–500`, `Bloco 800`, `Biblioteca`, `Sede Social` e `Educação Física`).
- 🧭 **HUD Institucional em Luau:** detecção em tempo real da sala onde o jogador está, **Buscador de Salas e POIs (`[G]`)**, **Mapa Interativo das 3 Cidades (`[M]`)** com teleporte para pontos descobertos e GPS (Sapucaia do Sul, São Leopoldo e Portão) e alternância **Dia / Noite (`[N]`)**.
- 🤠 **Laço Veloz (jogo principal):** corra para ficar cada vez mais rápido (de 28 a 400 km/h), siga o radar e lace **60 criaturas**: 12 aparecem nas três cidades e cada cidade tem mais 16 só dela. Na disputa, a criatura foge arrastando você, e é preciso equilibrar a tensão da corda e desviar do trânsito. Capturas rendem moedas, laços melhores, páginas do álbum e treino mais rápido, com progresso salvo entre sessões.
- 🚉 **Estações e zonas seguras:** 18 estações em lugares reais das 3 cidades, além do câmpus. Nelas as capturas são guardadas e viram moedas. Sem criatura nas costas, o mapa teleporta de qualquer lugar para as já descobertas; para o resto, marca o destino no GPS.
- 🟩 **Rastro de coleta:** com uma criatura nas costas, setas verdes no chão seguem as ruas até o ponto de coleta mais próximo.
- 🪢 **Roubo:** a captura vai nas costas, visível a todos, e outro jogador pode laçá-la em um cabo de guerra até você chegar a uma zona segura. A vítima mantém o registro no álbum e recebe 30% do valor. Quem ainda não renasceu está protegido.
- 🔥 **Evento da lenda:** a cada 10 a 15 minutos uma criatura gigante desperta perto de uma estação de qualquer uma das três cidades e o servidor inteiro pode laçá-la junto.
- ✨ **Mutações:** qualquer criatura pode aparecer como Filhote, Gigante, Ouro, Raio ou Arco-íris, valendo de 1,5 a 15 vezes mais.
- 🔁 **Renascimento:** com velocidade e espécies suficientes, volte aos 28 km/h em troca de bônus permanentes de treino, moedas e chance de mutação.
- 🎯 **Missões do dia:** três por dia, com prêmio extra por completar todas e por dias seguidos.
- 🛒 **Loja:** laços, mochilas (de 3 a 6 capturas por vez), tênis que aceleram o treino e rastros coloridos, tudo só com moedas ganhas no jogo.
- 🏆 **Rankings:** moedas da semana, velocidade, capturas e renascimentos, do mundo todo ou só do servidor, na janela e no painel do câmpus.
- 🎓 **Tutorial e celular:** cinco passos com prêmio para quem começa, corrida automática, vibração e modo leve automático em aparelhos mais fracos.
- 🤖 **Arquitetura preparada para agentes de IA:** manifesto padrão `default.project.json` (compatível com Rojo), dados desacoplados em `data/*.json`, script de sincronização automática `tools/sync_campus_data.py` e manual operacional completo em [`AGENTS.md`](AGENTS.md).

---

## 📸 Galeria (Roblox Studio)

| Entrada Principal e Fachada do Auditório | Pátio Interno e Vegetação (Ipês e Araucárias) |
| :---: | :---: |
| ![Fachada Principal](docs/screenshots/02_main_entrance.jpg) | ![Pátio Interno](docs/screenshots/03_courtyard_view.jpg) |

---

## 🎮 Controles no Roblox

| Tecla / Entrada | Ação |
| :--- | :--- |
| `W` `A` `S` `D` / `Espaço` | Correr (acelera sozinho até a sua velocidade máxima) e pular mais alto quanto mais rápido |
| Clique esquerdo / `R2` / botão **LAÇAR** | Segurar e soltar no verde para arremessar; na disputa, segurar para puxar e soltar para aliviar |
| `A` `D` na disputa | Desviar dos carros |
| `Shift` / `L2` (segurar) | Andar devagar dentro dos prédios |
| `C` / direcional para cima | Abrir o **Álbum de criaturas** |
| `J` / direcional para baixo | Abrir as **Metas** (missões do dia e renascimento) |
| `B` / direcional para a direita | Abrir a **Loja** |
| `L` / `X` do controle | Abrir o **Ranking** |
| `R` / `L1` / botão **AUTO** | Ligar ou desligar a corrida automática (vai para onde a câmera olha) |
| `G` / tocar no painel do IFSul | Abrir **Buscador de Salas & POIs** (busca por número, nome ou apelido + ida direta, só dentro do câmpus) |
| `M` / direcional para a esquerda | Abrir **Mapa das 3 Cidades** (Sapucaia do Sul, São Leopoldo e Portão com busca, teleporte para pontos descobertos e GPS) |
| `N` / `Y` / botão da lua | Alternar ciclo **Dia / Noite** (ativa iluminação dos postes e interiores) |
| `Esc` / `B` do controle | Fechar a janela aberta |

---

## 📂 Estrutura do Repositório

```text
ifsul-sapucaia-3d/
├── default.project.json            # Mapeamento src/ -> Serviços do Roblox (compatível com Rojo)
├── AGENTS.md                       # Guia técnico e fluxo MCP para manutenção por agentes de IA
├── data/
│   ├── campus.json                 # Polígonos georreferenciados (OSM), 16 blocos, quadras e 8 POIs
│   ├── interiors.json              # Catálogo espacial das 92 salas, 10 setores e sinalização
│   ├── shots.json                  # Câmeras padronizadas para verificação visual
│   ├── campus_geometry.zst.b64     # Snapshot binário Zstd+Base64 (10.565 Parts, 112 Signs, 34 Lights)
│   └── city/<cidade>/              # Tiles binários IFC2 (500 m) e index.json da malha urbana externa
├── src/
│   ├── shared/                     # ReplicatedStorage.IFSul
│   │   ├── Config.luau             # Escala métrica, paleta IFSul e presets de iluminação
│   │   ├── CityStyle.luau          # Constantes de streaming e materiais da expansão urbana
│   │   ├── CampusData.luau         # Catálogo tipado (gerado por tools/sync_campus_data.py)
│   │   └── CityMapData.luau        # Geometria e destaques das 3 cidades (gerado por tools/city/sync_city_map_data.py)
│   ├── server/                     # ServerScriptService.IFSul
│   │   ├── CampusBuilder.luau      # Construtor do mapa a partir do snapshot binário Zstd
│   │   ├── CityTileCodec.luau      # Decodificador de tiles urbanos IFC2 em lotes
│   │   ├── CityManager.luau        # Streaming urbano + carregamento sob demanda e pouso seguro
│   │   ├── CityLoader.server.luau  # Carregamento por raio dos tiles em Workspace.IFSul_City
│   │   └── CampusServer.server.luau# Controle de Dia/Noite e buscador de salas
│   └── client/                     # StarterPlayerScripts.IFSul
│       ├── CityMapModal.luau       # Mapa vetorial interativo das 3 cidades (zoom/pan, busca, viagem e GPS [M])
│       └── CampusHUD.client.luau   # HUD, detector de sala atual, buscador [G] e mapa [M]
├── tools/
│   ├── sync_campus_data.py         # Gera src/shared/CampusData.luau a partir de data/*.json
│   ├── generate_planta_baixa.py    # Gera planta-baixa técnica cotada em SVG/PNG
│   └── city/                       # Pipeline Overture Maps -> tiles IFC2 (build_city.py, sync_city_map_data.py)
├── assets/ref/                     # Plantas oficiais (DEPEN), ortofoto e OSM (referência)
└── docs/                           # Screenshots do Roblox Studio, backlog, créditos e referências
```

---

## 🚀 Como Trabalhar no Projeto

### Via Roblox Studio MCP (com Agente de IA)
1. Abra o **Roblox Studio** com o servidor MCP `Roblox_Studio` ativo.
2. O agente usa [`AGENTS.md`](AGENTS.md) para sincronizar `src/` com o Studio, reconstruir o mapa via `CampusBuilder` (se necessário) e validar alterações com `screen_capture` e `start_stop_play`.

### Via Rojo (opcional)
```bash
rojo serve default.project.json
```
Conecte o plugin **Rojo** no Roblox Studio para sincronizar automaticamente `src/shared`, `src/server` e `src/client`.

### Atualizando Dados do Câmpus
Sempre que editar `data/campus.json` ou `data/interiors.json`, regere o módulo Luau tipado:
```bash
python tools/sync_campus_data.py
```

### Gerando Malha Viária e Edifícios das Cidades
Para gerar tiles binários (`IFC2`) de ruas e fachadas em escala 1:1 para **Sapucaia do Sul**, **São Leopoldo** e **Portão** a partir do Overture Maps:
```bash
python -m tools.city.build_city --city sapucaia --summary
python -m tools.city.build_city --city sao_leopoldo --skip-grass-cities sapucaia --summary
python -m tools.city.build_city --city portao --skip-grass-cities sapucaia,sao_leopoldo --summary
```

---

## 📄 Licença

Código-fonte sob licença **[MIT](LICENSE)**. Dados geoespaciais e referências seguem suas respectivas licenças abertas detalhadas em [`docs/CREDITS.md`](docs/CREDITS.md) e [`docs/REFERENCES.md`](docs/REFERENCES.md).
