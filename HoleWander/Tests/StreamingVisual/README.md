# StreamingLab OpenGL render probe

Run from the repository root in Windows PowerShell with a visible desktop:

```powershell
$godot = 'C:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe'
& $godot --path HoleWander --rendering-method gl_compatibility --rendering-driver opengl3 --resolution 1280x720 --scene res://Tests/StreamingVisual/streaming_visual_test.tscn
$LASTEXITCODE
```

Do not add `--headless` or `--fixed-fps`. A successful run prints `[streaming visual] PASS (0 failures)` and exits `0`; failed checks/timeouts exit `1`. Shader compilation errors, if any, will also be visible in the engine output. Six PNGs are overwritten in `user://streaming_visual_probe`; the absolute directory is printed (`%APPDATA%\Godot\app_userdata\HoleWander\streaming_visual_probe` by default).

The test instantiates the [isolated StreamingLab fixture](<../Streaming/Fixtures/streaming_lab.tscn>) with its default seed, materials, lighting and fog. It holds the player just to either side of the first positive native mesh-block boundary (x = 13.5 and 18.5 m for 16 m chunks) and waits for Lab spawn readiness, sampled near mesh/data readiness, and a drained far build queue. A perspective camera looks down 4° from 7.5 m above local ground, high enough to see past foreground hills without substituting an overhead view. HUD is hidden for measurement.

- `*_production.png`: Near and far with the production fog and camera far plane. Inspect these for handoff and horizon quality.
- `*_no_fog.png`: Both terrain types, fog off and camera far plane extended to 180 m, so the production radial cutoff is not masked by fog or camera clipping.
- `*_no_fog_near_only.png`: Same diagnostic view with far tiles hidden, to show where they contribute real coverage.

Pixel probes cover several angles, from near ground through the handoff and far terrain. Outside the 128 m ring they reject sightlines blocked by nearer terrain; a green pixel on such a sightline does not establish a cutoff leak. This is a sampling test of two settled views, not a guarantee of full screen coverage or a test of transient streaming during movement.

Verified on NVIDIA RTX 4070 SUPER / OpenGL 3.3 Compatibility: 20–21/21 near/handoff probes covered at 16–62 m; 21/21 at 82 and 96 m, versus 0–9/21 with far terrain hidden. Fog reduced average sky contrast at 109 m from 0.639 to 0.363 and 0.618 to 0.287 respectively. At 121 m the no-fog render showed partial coverage (11/21 and 8/21); clear sightlines at 134 and 148 m showed no ground (0/12 at each distance and pose). No obvious large holes in the inspected views. A few hard brightness bands remain behind the hills, and the faint stipple at the outer skyline is visible even with production fog. The broad, untextured foreground also makes depth difficult to read.
