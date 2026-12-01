# Nordmarka → Godot 4 (testport)

Testport av Battlefield Nordmarka til Godot 4.7.2 for å måle ytelse før et eventuelt plattformvalg.
Ligger i `godot/` på branchen `godot-port` i Battlefield-Nordmarka; eksportøren leser spillets kode fra repoets `src/`.

## Innhold
- `exporter/export.mjs` kjører spillets egne generatorer i Node (genWorld, buildLeopard, buildT72, buildTrees) og skriver `project/data/`:
  høydekart (2048², 2 m, f32), materialkart (innsjø/vei/myr/alpint, RGBA8), 341 171 trær, 3 784 hus, 649 veier, Leopard og T-72 som glTF (tårn og kanon som egne noder).
- `project/` er Godot-prosjektet: terreng som vertex-forskjøvne biter med 3 LOD-nivåer, trær som MultiMesh i 128 m-ruter med 4 LOD-nivåer,
  hus som bokser med saltak (MultiMesh) og kollisjon, kjørbar Leopard (CharacterBody3D på HeightMapShape3D), en T-72 utstilt foran startpunktet.
- `tools/webbench.mjs` kjører web-benchmarken i et eget Chrome-vindu og skriver resultatet.

## Kjøre
```bash
~/.local/opt/node-v26.14.0-linux-x64/bin/node godot/exporter/export.mjs        # bare når spillets data/kode har endret seg
~/.local/opt/Godot_v4.7.2-stable_linux.x86_64 --path godot/project              # spill (Forward+/Vulkan)
~/.local/opt/Godot_v4.7.2-stable_linux.x86_64 --path godot/project --rendering-method gl_compatibility
~/.local/opt/Godot_v4.7.2-stable_linux.x86_64 -e --path godot/project           # åpne i editoren
```
Styring: WASD kjører, klikk for å fange musen og se rundt (Esc slipper), hjul zoomer, B starter benchmark, F1 skjuler HUD.
Drone (fritt kamera): F slår av og på. WASD flyr, Space/C opp/ned, Shift ×4, musehjulet stiller farten (2–400 m/s), R flytter tanksen hit.

Benchmark: `-- --bench` på kommandolinjen (avslutter selv), eller `?bench` i URL-en på web. 40 s kamerasløyfe 6 m over bakken
i en 500 m sirkel rundt Frognerseteren (skog, hus, åpne felt), de første 4 s telles ikke.

Web: `godot --headless --path godot/project --export-release Web ../build/web/index.html`, så `python3 -m http.server 8060` i `build/web`
og åpne http://127.0.0.1:8060/. Eksporten er uten tråder, så den trenger ingen spesielle COOP/COEP-headere.

## Terrain3D (standard fra 2026-12-01)
Terrenget er nå en [Terrain3D](https://github.com/TokisanGames/Terrain3D) 1.1.0-scene: `project/terrain3d.tscn` med data i `project/terrain_data/`
(4 regioner à 1024², 2 m mellom punktene). Åpne scenen i editoren for å skulpturere og male. `project/tools/build_terrain3d.gd` bygger den på nytt
fra eksportert høydekart (overskriver redigeringer!): `godot --headless --path godot/project -s res://tools/build_terrain3d.gd`.
Den gamle, håndlagde terrengløsningen brukes med `-- --oldterrain` eller `?oldterrain`.
Merk: trær og hus plasseres fortsatt etter det eksporterte høydekartet, så de følger ikke med hvis du flytter mye jord i editoren.
Web-eksporten bruker nå GDExtension-varianten av templatene (nødvendig for Terrain3D).

## Trær og hus i terrengscenen
`project/tools/add_world.gd` legger skogen inn i Terrain3D-instanseren (mesh-asset 0 gran, 1 furu, 2 bjørk; LOD-scener i `project/world/tree_*.tscn`)
og husene som noden `Houses` i `terrain3d.tscn` (ett `world/house.gd`-hus per bygning: bredde, dybde, vegghøyde, takhøyde og farge i inspektøren).
Terrengredigering beholdes, men kjøres skriptet på nytt erstattes alle trær og hus med de eksporterte.
Trærne følger bakken når du skulpturerer; for husene finnes knappen «Snap houses to terrain» på `Houses`-noden.

## Realistiske trær (Sketchfab, CC-BY 4.0: må krediteres)
`project/tools/realistic_trees.gd` setter realistiske modeller inn som nærmeste LOD (0–110 m) i Terrain3D-assetene; spillets egne trær tar over lenger unna.
Gran (asset 0), bjørk (2) og tre furuer fra et sett (1, 3, 4; furuforekomstene fordeles mellom dem). Modellene ligger i `project/world/sketchfab/`.
- "Spruce" av evolveduk: https://sketchfab.com/3d-models/spruce-a50a5df3164246a5af97992cec33a143
- "Birch tree" av evolveduk: https://sketchfab.com/3d-models/birch-tree-aa842dffd9654d33b8b91170ce83c172
- "Scots Pine Trees Set" av Maksim Batyrev (c3posw01): https://sketchfab.com/3d-models/scots-pine-trees-set-422b961ff3d14e7baa7e9077572b2247

## Landemerker
`exporter/export.mjs` skriver også `data/props.glb` (spillets buildProps uten husene: hoppbakker, arena, Tryvannstårnet, kapell, Frognerseteren,
heis, Holmenkollbanen, master, lykter, skilt, steiner) og `data/colliders.json`. `project/tools/add_landmarks.gd` legger dem inn som noden
`Landmarks` i `terrain3d.tscn`, med kollisjon. Skjermbilde fra et bestemt sted: `-- --shot=fil.png --cam=x,z,høyde,yaw,pitch` (grader).

## Trevarianter fra Blender (2026-12-01, erstatter oppsettet over)
`tools/blender/build_trees.py` (Blender 5.3, headless) lager varianter av de tre Sketchfab-modellene og skriver dem til `project/world/trees/`:
4 graner, 6 furuer (seks av trærne i settet) og 4 nakne vinterbjørker. Greiner fjernes, roteres rundt stammen og forlenges, treet vris, bøyes og
får egen bredde og fargetone (vertexfarger). Bjørkenes løvkort får en generert kvisttekstur (`birch_twig.png`), og snøen på greinene er en shader
(`snow_bark.gdshader`, `snow` = 0 i `mat_birch_bark_11_0_mat.tres` slår den av). Hver variant har LOD0–2 i én glb, og alle bakes fra tre retninger
til `impostor_atlas.png`.
`project/tools/blender_trees.gd` setter dem inn som Terrain3D-asset 0–13 (LOD-grenser 80/180/340 m), beholder trærne som står i instanseren
(også malte og slettede) og fordeler dem på variantene. Noden `FarTrees` (`world/trees/far_trees.gd`) tegner alle trær lenger unna enn 310 m som
tre kryssede kort i én MultiMesh per 256 m-rute; den bygges når scenen lastes (ca. 0,2 s). Trykk «Rebuild» på noden etter å ha malt trær i editoren.
Alt på nytt: lukk editoren og kjør `./rebuild_trees.sh`. Varianter og LOD-oppskrifter står øverst i `build_trees.py`.
Benchmark 1600x900: Vulkan 249 fps (før 110), OpenGL 294 fps (før 129), 14 M trekanter per bilde (før 32 M).
Backup fra før endringen ligger lokalt i `godot-port/backups/` (ikke i git). De gamle `world/tree_*_real_*.tscn` og `tools/realistic_trees.gd` brukes ikke lenger.

## Terrengteksturer og veier
`project/tools/terrain_textures.gd` lager snø- og fjellteksturene på nytt (1024², flere støyskalaer) og slår på Terrain3Ds detiling
(tilfeldig rotasjon og forskyvning per flis), dobbel skalering for snøen (større mønster på avstand) og makrovariasjon (to store fargetoner).
Veier: `project/tools/road_mesh.gd` lager veiene som egne bånd-mesher langs veilinjene i `data/roads.json` (noden `Roads`, shader
`world/roads/road.gdshader`). Hver rute tegnes to ganger med alfablanding: først skulderen (pakket snø som toner mykt ut i terrengsnøen
1,8 m utenfor veikanten), så selve veibanen oppå. Hovedveier er bar vinterasfalt uten striper, boligveier og innkjørsler er pakket snø med
ett par svake hjulspor. Der en vei ender i en annen (T-kryss) vider den seg ut i en traktmunning og tar den andre veiens dekke de siste
meterne; der en vei fortsetter som en annen, glir bredde og dekke over ~14 m. Blindveier toner ut.
Skriptet legger også en veiseng i terrenget: høydene under hver vei settes til veiens egen, glattede lengdeprofil (flat på tvers) og
jevnes ut mot bakken 5 m utenfor, så terrenget aldri stikker opp gjennom veien. Det overskriver altså skulpturering tett på veiene.
Merk: `Terrain3DData.get_height()` interpolerer ikke mellom terrengpunktene (gir høyden i nedre hjørne av 2 m-ruten); både skriptet og
`main.gd` (`height_at`) blander derfor de fire hjørnene selv. Parkeringsplasser er lys pakket snø (tekstur 3). Kjør skriptet på nytt etter
skulpturering nær veier. (`roads.gd`, som malte asfalt i terrenget, er erstattet.) Alle terrengteksturer må ha samme størrelse (Terrain3D lager én tekstur-array), ellers vises sjakkbrett.
