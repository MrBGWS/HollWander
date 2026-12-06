# Prototype character visual

`character_visual.tscn` is the visual-only scene. Instance it at identity under the player's `Silhouette`. The scene uses Godot's +Y up / -Z forward, with local Y=0 at the soles and crown height 1.52 m. It does not own collision, cameras, animation, melee, or projectile gameplay.

| Slot | Local pivot (m) | Default |
| --- | --- | --- |
| `Head` | `(0, 0.94, 0)` | Helmet shell, forward visor and eyes |
| `Body` | `(0, 0, 0)` | Torso, arms and boots; replacement soles belong at Y=0 |
| `HeadOverlay` | `(0, 1.4, 0)` | Crown; independent of `Head` |
| `BodyOverlay` | `(0, 0.685, -0.22)` | Front plate; independent of `Body` |
| `SpecialOverlay` | `(0, 0.68, 0.22)` | Rear pack |
| `Projectile` | `(0, 0.78, -0.38)` | Empty launch/preview anchor; no projectile is shown on the player |

## Edit or replace a part

- Open the part's `.tscn` from the character scene or FileSystem. Its primitive meshes, transforms and materials are editable in the Inspector.
- To change a default, open or duplicate `character_visual.tscn`, delete `Default` under the target slot, then instance a replacement PackedScene there with its local transform at identity. Keep the named slot node. Remove or hide overlay defaults if an outfit does not use them.
- For a future Blender replacement, use the slot pivot as the export origin. In Blender, use 1 unit = 1 meter, +Z up and +Y toward the intended front; standard glTF +Y-up export maps that front to Godot -Z. Export each part as an embedded `.glb`, place it in the project, let Godot import it as a scene, then instance it under the desired slot. Verify the origin, forward axis and soles after importing. Do not add camera or collision export nodes.
- `projectile_visual.tscn` is separately instantiable at identity under a gameplay projectile or, for preview only, under `Projectile`. It contains no signal listener, hitbox, or motion logic.

## Current source and verification

The Godot primitive scenes are the editable fallback. There is no Blender source or GLB in this delivery: the GUI bridge was disconnected, and this session could start/read the isolated Blender worker but its authoring calls were rejected by tool auto-review.

From this Godot project's directory:

```text
godot --headless --fixed-fps 1000 --quit-after 250 res://Tests/Prototype/verify_character_visual.tscn
```

Passed on Godot 4.7.2: both PackedScenes instantiate; six named slots exist with independent content or the expected empty anchor; an overlay swap succeeds without disturbing the body; no collision or camera nodes; the visor points toward -Z; and the full measured bounds are approximately X `[-0.476, 0.476]`, Y `[0, 1.52]`, Z `[-0.299, 0.315]` m. The centered projectile is separate. This is a scene/geometry check, not a rendered preview.
