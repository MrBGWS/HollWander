# Prototype ecology

`forest_terrain.gd` extends `VoxelTerrain` directly, with a finite Transvoxel SDF like SmoothLab. It does not depend on the SmoothLab scene, layout, or shader. Before adding it to the tree, set `world_seed` and `depth_layer` (`1`: upper forest; `2`: sparse lower test room). Use unit axes and set the room translation before adding. A sibling `VoxelViewer` at room-local `(16, -8, 16)` with view distance `56` is sufficient for the two-room layout. The host supplies enclosure, spawn/transfer logic and networking.

- `EDIT_BOUNDS` is the SmoothLab edit AABB (`x/z [0,32)`, `y [-32,16)`). Native storage has a padded collar so collision reaches the enclosing walls, including corners. There is no generated shaft.
- `data_is_ready()` checks editable data only. Wait for `is_area_meshed(EDIT_BOUNDS)` and a real spawn ray before enabling player motion.
- `surface_height(x,z)` uses world coordinates and gives approximate **original** world Y. It ignores trees and later edits. The central work area and the three preassigned encounter sites are near local Y 0.
- `describe_surface(hit,normal)` takes world coordinates; returns `soil`, `rock`, `wood`, `ore` or `bedrock` as a `StringName`. The terrain and mushrooms both use collision layer 1. A mushroom is a child `StaticBody3D`, so a collider identity check should also accept that child.
- `edit_brush(center,radius,tool,place)` takes world coordinates, tool `0` hand / `1` axe / `2` pick, radius `0 < r <= 6`. Host only. Empty dictionary means no effective edit. At the normal 1.65 radius, aim using a physical hit biased inward by 0.38 for digging, outward by 0.48 for filling.
- `apply_edit(delta)` replays a successful edit with the same seed/depth/translation. Deltas are plain data (`center`, `radius`, `tool`, `place`, `terrain`, `trees`, `drops`); positions are `[x,y,z]`, and a drop has `kind`, `count`, and `position`. The host owns drop spawning (`soil`, `wood`, `mycelium_ore`). Replay never spawns loot. Send successful deltas in order, once; replay queues deltas arriving before data loads.

Original solid ground runs roughly 20 units down to the rock band (`-20` to `-23.5` locally). The rendered rock face and HUD use the same `-19` cutoff to accommodate mesher interpolation. Rock and ore require a pick. Four sparse dark bedrock inclusions retain only their few original solid samples even against a pick; they do not form a barrier or require finding a designated exit. Refill can restore original strata geometry, but does not restore mined ore yield. Mushrooms take two upper-layer axe hits or four hand hits, and detach immediately when nearby digging removes local foot support. Detach animation is cosmetic; collision removal and wood yield do not depend on physics simulation.

Cuts cull only disconnected SDF components fully enclosed in a local observation buffer. Components touching the observation boundary or containing a tool-protected mineral are preserved. This safely handles small isolated fragments without treating distant terrain attachments or large islands as detached. This is intentionally not a global connectivity solver.

Optional `config` (`forest_config.gd`) is an Inspector-editable resource assigned before the terrain enters the tree. It provides relief scale, tree counts, upper/lower cover/soil/rock/cap palettes, ore and bedrock tints. Use identical resource values on host and client; room spacing, edit bounds, mineral count and rock depth are fixed.

## Verification

From the Godot project directory:

```powershell
& $Godot --headless --fixed-fps 1000 --path . res://Tests/Prototype/ecology_probe.tscn --quit-after 2300
& $Godot --rendering-method gl_compatibility --path . res://Tests/Prototype/ecology_probe.tscn --quit-after 780
```

The probe uses physical rays for floor/corner coverage, ore and wood target identification, the rock stop and a real pick-through opening. It compares replayed SDF samples and resource state against the host after a JSON round trip. The second command opens a rendered window and compiles the palette. In the host arena, aim at a trunk to chop it, dig next to a different stem to uproot it, or dig straight down from the clearing and switch to the pick when the hit reports rock.
