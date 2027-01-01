# Flooded Town Chase (Godot 4.7.2 + Blender 5.2)

A 2.5D nocturnal flooded-town boat chase rebuilt in **Godot 4.7.2** with custom **Blender 5.2** assets, dynamic shadow-casting boat lights, shimmering window reflections, slanted rain, ripples, procedural storm audio, and twin white trailing V-wakes — faithfully preserving the exact Classic Quarter maze map and BFS pursuit AI of the original Pygame prototype (`town.py` and `chase.py`).

## Features

- **Day / Night Lighting Mode:** Toggle between crisp sunlit **Day** canals (reflective sky-tinted glass, bright coastal water, subtle daylight showers, darkened storm-cloud squalls) and moody **Night** canals (glowing windows, shimmering reflections, dramatic boat shadows) from the Launch Menu, Pause Menu, or anytime with `L`. Selection persists in `user://highscores.cfg`.
- **Rescue Beacons & Extraction Loop:** Collect glowing amber-cyan Rescue Beacons scattered across narrow alleys and dead ends to build up to a `x5` score combo, refill throttle boost, and unlock the emerald **Extraction Dock** to clear each stage.
- **Throttle Boost & Decoy Flares:** Hold `Space` to surge past hunters and push through whirlpool drag (with wider wakes and brighter lantern flare). Drop a burning **Decoy Flare** (`Shift` / `E`) to lure nearby hunters off your trail and briefly stun them on inspection.
- **3 Difficulty Presets:** Choose **Calm Tide**, **Storm Surge** (default, with mid-stage reinforcement), or **Abyssal Night** (dual hunters, twin floodgates, scarce light), with per-difficulty persistent high scores saved in `user://highscores.cfg`.
- **3 Distinct Hunter Roles:**
  - **Chaser** (Crimson): Direct shortest-path BFS pursuer.
  - **Interceptor** (Electric Violet): Projects ahead along your heading to cut off canal exits.
  - **Stalker** (Ice Cyan): Patrols active objectives and lunges with intensified headlights when it has line of sight or closes within 5 steps.
- **Dynamic Telegraphed Hazards:** Rotating canal events keep every run tense while preserving 100% map connectivity: **Floodgate** timber barricades (temporarily blocking loop tiles), swirling **Whirlpool** drag zones, and storm **Squalls** with ramped rain, rolling thunder, and lightning flashes.
- **3 Flooded Districts + District Tour:** Preview and play **Classic Quarter** (exact `town.py` parity), **Old Harbor Canals**, **Sunken Market Maze**, or rotate through all three automatically in **District Tour** mode.
- **Close-Call ("Graze") Bonus:** Threading narrowly past a hunter without getting caught awards bonus points, boost fuel, and a whoosh SFX.

## Controls

| Key | Action |
| --- | --- |
| `WASD` / Arrow Keys | Steer the golden player skiff through the canals (buffered turns & lane centering) |
| `Space` | Throttle Boost (faster speed, wider wake, drains fuel; also launches from Menu) |
| `Shift` / `E` | Deploy Decoy Flare (lures & stuns nearby hunters) |
| `L` | Toggle **Day / Night** lighting mode (persisted between sessions) |
| `P` | Pause / Resume |
| `R` | Instant restart |
| `M` | Return to Launch Menu (from Pause or Caught screen) |
| `Tab` | Toggle hazard-aware BFS flood-wave, amber blocked tiles & role-colored pursuit overlay |
| `Enter` | Launch skiff from Menu |
| `Esc` | Quit |

## Running & Editing in Godot 4.7.2

- **Play directly:**
  ```powershell
  godot --path "d:\WorkSpace\python workspace\Resume\flooded_town_godot"
  ```
- **Open in the Godot Editor:**
  ```powershell
  godot --editor --path "d:\WorkSpace\python workspace\Resume\flooded_town_godot"
  ```
- **Headless resource import check:**
  ```powershell
  godot --path "d:\WorkSpace\python workspace\Resume\flooded_town_godot" --headless --import --quit
  ```
- **Verify exact BFS parity with `chase.py` / `town.py`:**
  ```powershell
  godot --path "d:\WorkSpace\python workspace\Resume\flooded_town_godot" --headless -- --verify-bfs-only
  ```
- **Run automated gameplay systems verification suite:**
  ```powershell
  godot --path "d:\WorkSpace\python workspace\Resume\flooded_town_godot" --headless -- --verify-gameplay-systems
  ```
- **Capture scripted verification screenshots (non-headless):**
  ```powershell
  godot --path "d:\WorkSpace\python workspace\Resume\flooded_town_godot" -- --verify-screenshots="d:\path\to\shots"
  ```

## Regenerating Assets in Blender 5.2

All 3D `.glb` meshes and seamless 512×512 `.png` textures are procedurally generated from `blender_assets/generate_assets.py`. To rebuild them:

```powershell
& 'C:\Program Files\Blender Foundation\Blender 5.2\blender.exe' --background --python 'd:\WorkSpace\python workspace\Resume\blender_assets\generate_assets.py'
```

Generated models live in `flooded_town_godot/assets/models/`:
- `player_boat.glb`, `hunter_boat.glb`
- `building_roof_h.glb`, `building_roof_v.glb`, `building_roof_hip.glb`
- `chimney_cluster.glb`, `skylight.glb`, `tree_cluster.glb`

Generated textures live in `flooded_town_godot/assets/textures/`:
- `roof_shingles_albedo.png`, `roof_shingles_normal.png`
- `facade_stucco_albedo.png`, `water_noise.png`

## Relationship to the Original Prototype

The original files at the workspace root (`town.py` and `chase.py`) remain untouched as the ground-truth reference:

- **Exact 24×13 canal grid (Classic Quarter):** `TownMap` (`flooded_town_godot/scripts/town_map.gd`) mirrors `town.py` tile-for-tile (`TILE_SIZE = 2.0` m, `PLAYER_START = (10, 5)`, `HUNTER_START = (1, 5)`).
- **Exact BFS pursuit AI:** `TownMap.flood_bfs()` preserves `chase.py`'s exact neighbor expansion order `[(1, 0), (-1, 0), (0, 1), (0, -1)]`. Press `Tab` in-game to reveal the flood wave, role-colored hunter pursuit breadcrumbs, and amber floodgate blocks.
- **Upgraded feel & visuals:** Continuous buffered canal steering (`player_boat.gd`), role-driven multi-hunter pursuit (`hunter_boat.gd`), world-space twin white wake ribbons & bow ripples (`wake_trail.gd`), shadow-casting golden lantern & role-tinted headlights, procedural storm rain, thunder, engine boost hum, and nautical SFX (`ambient_audio.gd`), plus custom shaders for water caustics, window reflections, and slanted falling rain.

## Project Structure

```text
Resume/
├── chase.py                        # Original Pygame BFS prototype (untouched)
├── town.py                         # Original 24x13 ASCII town map (untouched)
├── README.md
├── blender_assets/
│   └── generate_assets.py          # Blender 5.2 asset & texture generator
└── flooded_town_godot/
    ├── project.godot
    ├── assets/
    │   ├── models/                 # Exported .glb meshes
    │   └── textures/               # Seamless 512x512 .png textures
    ├── scenes/
    │   └── main.tscn
    ├── shaders/
    │   ├── water.gdshader
    │   ├── reflection.gdshader
    │   └── rain_overlay.gdshader
    └── scripts/
        ├── game_config.gd          # Difficulty presets, scaling & highscores
        ├── town_map.gd             # 3 district grids, hazard blocking & BFS
        ├── town_builder.gd         # Rowhouses, roofs, windows, reflections, props
        ├── rain_ripples.gd         # Expanding water raindrop ripples
        ├── wake_trail.gd           # Twin white V-wake ribbons & bow ripples
        ├── decoy_flare.gd          # Floating flare canister, embers & lure logic
        ├── player_boat.gd          # Golden player skiff, boost & decoy flares
        ├── hunter_boat.gd          # Chaser, Interceptor & Stalker pursuit AI
        ├── objective_manager.gd    # Rescue Beacons, combos & Extraction Dock
        ├── hazard_manager.gd       # Floodgates, Whirlpools & Storm Squalls
        ├── ambient_audio.gd        # Procedural rain, threat, boost & SFX synth
        └── main.gd                 # Loop, HUD, menu, BFS overlay & CLI hooks
```
