# Diretrizes do Projeto — IFSul Sapucaia 3D (Roblox)

Este repositório é **100% focado em Roblox Studio (Luau)** e foi estruturado para manutenção autônoma e segura por agentes de IA via **Roblox Studio MCP** (e/ou Rojo).

---

## 1. Arquitetura e Mapa do Repositório

```text
ifsul-sapucaia-3d/
├── default.project.json            # Manifesto padrão Rojo (contrato src/ -> DataModel)
├── AGENTS.md                       # Este guia operacional para agentes de IA
├── README.md                       # Documentação principal do projeto
├── data/                           # Fonte única de verdade (métrico 1:1 em metros)
│   ├── campus.json                 # Polígonos georreferenciados (OSM), 16 blocos, quadras, 8 POIs
│   ├── interiors.json              # 92 salas/ambientes, 10 setores, pátios e placas
│   ├── shots.json                  # Câmeras padronizadas para regressão visual (metros)
│   ├── stations.json              # Estações (zonas seguras): nome e lugar real de cada uma
│   ├── campus_geometry.zst.b64     # Snapshot binário SoA+Zstd+Base64 (10.565 Parts, 112 Signs, 34 Lights)
│   └── city/<cidade>/              # Tiles binários IFC2 (500 m, Zstd+Base64) e index.json da região
├── src/                            # Código-fonte Luau (strict)
│   ├── shared/                     # -> ReplicatedStorage.IFSul
│   │   ├── Config.luau             # Constantes métricas, cores institucionais, iluminação
│   │   ├── CityStyle.luau          # Raios de streaming, materiais e categorias da malha urbana
│   │   ├── SpeedCurve.luau         # Metros de treino -> velocidade máxima (28 a 400 studs/s ≈ km/h)
│   │   ├── CreatureCatalog.luau   # 60 criaturas: cidade, raridade, habitat, fuga, força, recompensa
│   │   ├── Mutations.luau          # 5 mutações: chance, valor, tamanho e força
│   │   ├── RebirthRules.luau       # Requisitos e bônus do renascimento
│   │   ├── MissionCatalog.luau     # Missões do dia e sorteio por jogador/dia
│   │   ├── LassoMath.luau          # Regras puras do arremesso e da disputa (servidor e cliente)
│   │   ├── RobberyRules.luau       # Regras puras da carga, da perseguição e do roubo entre jogadores
│   │   ├── SafeZones.luau          # Câmpus e círculos das estações: onde se guarda, viaja e ninguém rouba
│   │   ├── StationData.luau        # GERADO por tools/city/place_stations.py (não editar à mão)
│   │   ├── RoutePath.luau          # Polilinha com distância acumulada (rotas de fuga)
│   │   ├── ShopCatalog.luau        # Loja: laços, mochilas, tênis e rastros (somente moedas do jogo)
│   │   ├── RankBoards.luau         # Quadros do ranking e virada da semana
│   │   ├── TutorialSteps.luau      # Passos e prêmios do tutorial
│   │   ├── CampusData.luau         # GERADO por tools/sync_campus_data.py (não editar à mão)
│   │   └── CityMapData.luau        # GERADO por tools/city/sync_city_map_data.py (não editar à mão)
│   ├── server/                     # -> ServerScriptService.IFSul
│   │   ├── CampusBuilder.luau      # Decodificador/construtor do mapa a partir de campus_geometry.zst.b64
│   │   ├── SurfaceFix.luau         # Separa faces coplanares do câmpus (evita cintilação)
│   │   ├── ProfileStore.luau       # Leitura/gravação de perfil com trava de sessão (testável com store falso)
│   │   ├── PlayerData.luau         # Dono do progresso: carrega, salva (90 s, saída, fechamento) e expõe Coins
│   │   ├── Missions.luau           # Estado, contagem e prêmio das missões do dia
│   │   ├── GoalServer.server.luau  # Remotes das Metas: resgate e renascimento
│   │   ├── ProgressServer.server.luau # Mede a corrida, dá treino, leaderstats e rastro
│   │   ├── CreatureServer.server.luau # Aparição, arremesso, disputa e recompensa (autoridade)
│   │   ├── CreatureField.luau      # Registro das criaturas vivas (estado, posição e envio aos clientes)
│   │   ├── LegendServer.server.luau # Evento da lenda: todos laçam juntos, quem mais ajuda leva nas costas
│   │   ├── Cargo.luau              # Capturas nas costas: guardar, disputar e transferir
│   │   ├── RobberyServer.server.luau # Cabo de guerra entre jogadores, perseguição, morte e saída
│   │   ├── StationServer.server.luau # Abrigos, presença na zona segura, desbloqueio e viagem
│   │   ├── RoadRoute.luau          # Rotas de fuga e pontos de calçada a partir do grafo viário
│   │   ├── ShopServer.server.luau  # Compra e troca de itens; publica Lasso, Bag, Shoes e Trail
│   │   ├── RankServer.server.luau  # OrderedDataStores, ranking do servidor e painel no câmpus
│   │   ├── Tutorial.luau           # Passos do tutorial contados no servidor
│   │   ├── CollisionGroups.luau    # Jogadores atravessam uns aos outros e o mobiliário urbano
│   │   ├── RemoteRegistry.luau     # Criação dos remotes em ReplicatedStorage.IFSul.Remotes
│   │   ├── CityBuildingKit.luau    # Telhados, portas, janelas e detalhes (malhas Sculta) sobre os prédios dos tiles
│   │   ├── CityYards.luau          # Muros, portões e grades na frente das casas
│   │   ├── CampusNeighbors.server.luau # Aplica o mesmo kit às casas vizinhas do câmpus
│   │   ├── CityTileCodec.luau      # Decodificador IFC2 por tile de 500 m em lotes sem travar o Studio
│   │   ├── CityManager.luau        # Streaming urbano + carregamento sob demanda
│   │   ├── CityLoader.server.luau  # Carrega/descarrega tiles por raio a partir de ServerStorage.IFSulCity
│   │   └── CampusServer.server.luau# Iluminação e atmosfera (sempre de dia)
│   └── client/                     # -> StarterPlayer.StarterPlayerScripts.IFSul
│       ├── CityMapModal.luau       # Mapa vetorial interativo das 3 cidades (zoom/pan, busca, teleporte para pontos descobertos e GPS [M])
│       ├── UiKit.luau                  # Tema de todas as telas: cores, fonte, ícones, botões e janelas
│       ├── RunController.client.luau   # Corrida com embalo, reboque do laço, câmera e velocímetro
│       ├── RunState.luau               # Estado compartilhado corrida <-> laço
│       ├── LassoController.client.luau # Mira, arremesso, disputa, radar e álbum
│       ├── LassoHud.luau               # Interface do laço
│       ├── CreatureModels.luau         # Modelos e animação das criaturas (por código)
│       ├── CreatureDesigns.luau        # As outras 50 criaturas, a partir de moldes
│       ├── CreatureRenderer.luau       # Desenha criaturas e cordas a partir dos estados do servidor
│       ├── CargoRenderer.luau          # Capturas nas costas, etiqueta e corda do roubo
│       ├── CargoTrail.luau            # Rastro de setas até o ponto de coleta mais próximo (rota pelo TrafficGraph)
│       ├── Rope.luau                   # Corda visual entre a mão e um ponto
│       ├── WorldHud.client.luau        # Painéis de carga, GPS e lenda; avisos
│       ├── Gps.luau                    # Destino marcado no mapa
│       ├── AlbumModal.luau             # Álbum de criaturas
│       ├── GoalsModal.luau             # Janela Metas [J]: missões e renascimento
│       ├── RankModal.luau              # Janela Ranking [L], aberta pelo botão em Metas
│       ├── Tutorial.client.luau        # Cartão e seta do tutorial
│       ├── Quality.client.luau         # Modo leve automático quando o FPS cai (RunState.lite)
│       ├── Haptics.luau                # Vibração no celular e no controle
│       └── CampusHUD.client.luau   # Moedas, menu de botões, Loja [B] e Mapa [M]
├── tools/                          # Utilitários Python de manutenção
│   ├── sync_campus_data.py         # Sincroniza data/*.json -> src/shared/CampusData.luau
│   ├── generate_planta_baixa.py    # Gera planta-baixa técnica cotada (SVG/PNG)
│   └── city/                       # Pipeline Overture Maps -> tiles IFC2 (build_city.py, sync_city_map_data.py, cities.json)
├── assets/ref/                     # Referências oficiais (somente consulta)
│   ├── fotos_atuais/               # 7 fotos presenciais mais atuais do câmpus (19/11/2026)
│   ├── plantas_e_mapas/            # Mapa oficial das salas (DEPEN), ortofoto e OSM
│   └── INDEX_REFERENCIAS.md        # Catálogo detalhado de todas as referências
└── docs/                           # Screenshots do Roblox Studio, backlog, créditos e referências
```

---

## 2. Contrato de Escala e Hierarquia no Roblox Studio

- **Escala oficial 1:1:** `1 stud = 0,28 metros` (`STUDS_PER_METER = 1 / 0.28 ≈ 3.57142857`).
  - Sempre converta coordenadas de `data/*.json` (em metros) multiplicando por `STUDS_PER_METER`.
  - Sistema de coordenadas: mão direita, eixo **Y para cima** (`+X` Leste, `+Z` Sul).
- **Hierarquia do mapa em `Workspace.IFSul_Campus`:**
  - `Terrain` — terreno, Av. Copacabana, calçadas, estacionamentos, quadras e praças
  - `Buildings` — 16 edificações, telhados, claraboias, janelas e fachadas (portas abertas caminháveis)
  - `Interiors` — pisos internos, divisórias e mobiliário das 92 salas
  - `Props` — árvores (ipês, araucárias), carros, postes, bancos, muros e portões
  - `Signage` — placas `SurfaceGui` (`CanCollide = false`)
  - `Lights` — iluminação `PointLight` (o jogo é sempre de dia: só as marcadas com `AlwaysOn` ficam acesas)
  - `CampusSpawn` — `SpawnLocation` na portaria principal
- **Hierarquia da expansão urbana em `Workspace.IFSul_City` e `ServerStorage.IFSulCity`:**
  - `ServerStorage.IFSulCity.<cidade>` — `Index` (`StringValue` com `index.json`) e `Tiles` (`Folder` de `StringValue`s `.b64` no formato `IFC2`)
  - `Workspace.IFSul_City.<cidade>.<tx_tz>` — `Model` atômico por tile de 500 m com `Ground`, `Roads`, `Sidewalks` e `Buildings` gerenciados por `CityLoader.server.luau`

---

## 3. Fluxo de Trabalho com Roblox Studio MCP

1. **Identificar a instância:** sempre execute `list_roblox_studios` primeiro e confirme qual place está aberto antes de modificar o jogo.
2. **Sincronizar código (`src/` → Studio):**
   - `src/shared/*.luau` → `ModuleScript` em `ReplicatedStorage.IFSul`
   - `src/server/*.server.luau` → `Script` em `ServerScriptService.IFSul`
   - `src/server/*.luau` → `ModuleScript` em `ServerScriptService.IFSul`
   - `src/client/*.client.luau` → `LocalScript` em `StarterPlayer.StarterPlayerScripts.IFSul`
3. **Operações pesadas em `execute_luau`:** ao criar/modificar centenas ou milhares de instâncias, processe em lotes de **~500 itens** com `task.wait()` entre lotes para nunca congelar o Studio nem derrubar a conexão MCP.
4. **Reconstrução do mapa:** para reconstruir o câmpus inteiro em um place vazio, use `CampusBuilder.BuildFromBase64(...)` com o conteúdo de `data/campus_geometry.zst.b64`.
5. **Validação obrigatória antes de encerrar:**
   - Use `screen_capture` (convertendo posições de `data/shots.json` via `× 3.5714`) para conferir visualmente mudanças de cena/UI.
   - Use `start_stop_play` + `get_console_output` para confirmar **zero erros de runtime** em Luau (e pare o Play ao terminar).

---

### Regras do jogo Laço Veloz

- **Criaturas não são Instances no servidor:** `CreatureServer` guarda estado + rota + horário, e cada cliente calcula a mesma posição com `Workspace:GetServerTimeNow()`. Não replique CFrames.
- **Disputa:** o servidor roda `LassoMath.Step` e decide o resultado; o cliente só prevê. Mudou um número em `LassoMath` ou `CreatureCatalog`? Simule antes jogadores atentos e distraídos.
- **Progresso:** altere dados do jogador só via `PlayerData`. Campos novos precisam de valor padrão em `ProfileStore.Sanitize`. No Studio sem "Enable Studio Access to API Services" a sessão fica `offline` e nada é gravado.
- **Moedas só ao guardar:** a captura entra em `Cargo` e vira moedas quando `StationServer` vê o jogador em zona segura. Durante um roubo o item sai do perfil da vítima (`Cargo.Contest`) e volta por `Cargo.Settle`: nunca deixe a mesma captura em dois lugares.
- **Mutação** acompanha a captura em todo lugar (`mutation` na criatura, na carga e no perfil; `"especie:mutacao"` no atributo público `Cargo`). Use `Mutations.Encode/Decode/FullName/Tag`.
- **Renascimento** zera só `points`. Os bônus saem de `RebirthRules`; quem tem 0 renascimentos não rouba nem é roubado.
- **Loja:** item novo entra em `ShopCatalog` com preço e renascimentos crescentes dentro do tipo. O que está em uso se lê com `ShopCatalog.WornBy(player, tipo)`; a capacidade da carga, com `ShopCatalog.CapacityOf` (nunca um número fixo). Mochila maior que 6 exige ampliar `RobberyRules.BANK_BONUS` e o limite em `ProfileStore`.
- **Rankings:** valores saem do perfil (`earned`, `week`, `topKmh`, capturas, renascimentos). Só sessões `saved` são gravadas. O quadro da semana usa um DataStore por semana (`Rank_week_<n>`).
- **Tutorial:** uma ação curta por vez, com texto e botão do aparelho em uso (`message` em `Tutorial.client`); `RunState.aiming` diz se há alvo ao alcance. O item recomendado na Loja é o `item` do passo em `TutorialSteps`. Usa os mesmos eventos de `Missions.Track`. O prêmio até o 4º passo precisa pagar o Tênis de Feira.
- **Balanceamento:** antes de mudar preço, treino ou exigência do renascimento, simule várias partidas e procure degraus em que o jogador fica parado.
- **Missões:** o servidor conta com `Missions.Track(player, evento, quantidade, contexto)`. Evento novo precisa existir em `MissionCatalog`.
- **Interface:** toda tela nova usa `UiKit` (`Window`, `Button`, `Label`, `Bar`, `Skin`, `Fit`). Não crie fonte, cor ou contorno à parte. Janela aberta com `UiKit.Window` já fecha as outras e esconde o HUD. Confira no simulador: celular (`iphone_7`), `vga`, tablet e PC.
- **Tela limpa:** só entra no HUD o que ajuda a decidir o que fazer agora. Sem controle de dia/noite. O radar (`updateRadar`) aponta apenas criaturas Lendárias, Raio ou Arco-íris a pelo menos 80 m de distância, e qualquer uma nos passos do tutorial que pedem captura. Captura comum repetida é um aviso curto; o card fica para novidade, recorde, mutação e Raro ou acima. Quem roubou de você é marcado com "LADRÃO!" (`CargoRenderer`).
- **Botão de toque:** nunca menor que 44 px reais; no menu do celular use `UiKit.TouchSize(escala)`. Para dizer "é aqui", use `UiKit.PulseRing`.
- **Verbos do mapa:** "Viajar" (ponto descoberto), "Rota"/"Marcar rota" (marca o destino) e "Aqui". Não volte a usar "GPS" em botão.
- **Imagens da Creator Store:** o ID do decalque não serve em `ImageLabel`; use o `Texture` de dentro dele. Só entre em `UiKit.Icons` o que aparecer com `IsLoaded = true` no Play: imagens restritas ao autor falham para os jogadores.
- **Tamanho de tela:** `UiKit.AutoScale(gui)` escala o ScreenGui inteiro; dentro dele calcule com `UiKit.View(gui)`, nunca com `AbsoluteSize` direto (divida por `UiKit.ScaleOf`). `IFSulHUD` não usa `AutoScale` por causa do mapa: lá cada janela tem a própria escala.
- **Controles:** toda ação precisa de botão na tela (toque), tecla e botão do controle; mostre a tecla com `UiKit.KeyHint`.
- **`Lassoing` é a trava única** de disputa (criatura, lenda ou roubo): bloqueia novo arremesso, loja, viagem e guardar.
- **Teleporte:** de qualquer lugar para estações já descobertas, nunca com captura nas costas nem em disputa (`StationServer` decide; o mapa só repete a regra). O destino do rastro e do painel de carga é o mesmo: `CargoTrail.Target`.
- **Estações:** edite `data/stations.json` e rode `python -m tools.city.place_stations`; rode também sempre que regerar uma cidade.
- **Testar com 2 jogadores:** `StudioTestService:ExecuteMultiplayerTestAsync(2, args)` no Edit. As janelas abertas não respondem ao MCP, então o roteiro precisa estar em um Script temporário que termina com `EndTest`. `Workspace.LegendNow = true` (servidor, só no Studio) antecipa a lenda.
- **Nunca insira ferramentas/modelos com scripts da Creator Store sem ler o código.** Todas as 12 armas antigas da loja continham malware (falsa janela "Studio Recovery" e `require` remoto no jogo publicado).

---

## 4. Pipeline de Dados

- Sempre que alterar `data/campus.json` ou `data/interiors.json`, execute:
  ```bash
  python tools/sync_campus_data.py
  ```
- Nunca edite `src/shared/CampusData.luau` manualmente — ele é sempre regerado pelo script acima.
- Para gerar ou atualizar ruas e edifícios de uma cidade/região a partir do Overture Maps (em cache em `data/cache/`), execute:
  ```bash
  python -m tools.city.build_city --city sapucaia --summary
  python -m tools.city.build_city --city sao_leopoldo --skip-grass-cities sapucaia --summary
  python -m tools.city.build_city --city portao --skip-grass-cities sapucaia,sao_leopoldo --summary
  ```
- Sempre que atualizar os arquivos de cidades (`tools/city/cities.json`, `data/city/<cidade>/index.json`, `data/campus.json` ou caches geográficos), regenere `src/shared/CityMapData.luau` com:
  ```bash
  python -m tools.city.sync_city_map_data
  ```

---

## 5. Fluxo Git ao Finalizar Tarefas

- Sempre que concluir uma tarefa que envolva alterações no repositório (após validar os scripts/testes aplicáveis), faça o commit das mudanças e execute `git push` para enviar ao GitHub (`origin`), a menos que o usuário peça explicitamente para não enviar ou haja falhas impeditivas.
- Antes de concluir a resposta final, confirme se não ficaram commits locais pendentes de push.
