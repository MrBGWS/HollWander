# Prototype regression

## Fast F5 startup check

From the Godot project root, use the voxel-enabled Godot console binary:

```powershell
godot --headless --fixed-fps 1000 --quit-after 250 --scene res://Tests/Prototype/main_scene_smoke.tscn
```

Require `[main scene] PASS`, exit code 0, and no script errors. This loads the configured default scene, checks the streaming route, inherited lobby/player containers, Survival and UI, and verifies that the runtime-loaded Boss was installed. It does not host a match or verify graphics.

## Two-peer playthrough

From the Godot project root on Windows:

```powershell
.\Tests\Prototype\run_enet_test.ps1
```

Use `-Godot` to select a voxel-enabled Godot console executable and `-Port` to select a free localhost UDP port (default `28745`). The launcher starts two independent Godot processes. Both must print their own PASS marker and exit zero without script errors. It prints the temporary directory containing per-peer logs and synchronization markers. Marker files only coordinate the two test drivers; all world/actions/snapshots travel through production ENet.

By default, the test instantiates the finite fixture `res://Prefab/Prototype/prototype.tscn`. Pass `-F5` to test the scene selected by the project's actual `application/run/main_scene` setting and require its streamed route to be active. Pass `-Streaming` instead to explicitly select `res://Prefab/Prototype/prototype_streaming.tscn` independently of that setting. Add `-HatchCombatHarvest` to stop after the real hatch fall, tree harvests, axe craft, and original quake mushroom and boar loot; omit it for the full regression.

```powershell
.\Tests\Prototype\run_enet_test.ps1 -F5
.\Tests\Prototype\run_enet_test.ps1 -Streaming
.\Tests\Prototype\run_enet_test.ps1 -Streaming -HatchCombatHarvest
```

The full test compares the two peers’ seeded worlds and raw resident SDF witnesses, exercises the two-player room plate and physical drop, fells terrain-owned mushrooms, defeats the original quake mushroom and boar, crafts an axe, runs the campfire/pot/meal chain and checks the exact food bonuses, defeats the Boss and claims its two ore stacks, then verifies locked rock and both crafted picks. The streaming route also has both peers leave camp until the native support blocks and all three visuals (campfire, pot, and the real pork drop) are gone, then return to the same ledger entries, pick up the pork, and cook with the reloaded stations. The guest opens a seed-selected shaft and lands below while the host stays above. The host then opens a separate, seed-selected shaft and lands below too. The wipe check requires the original connection, a rebuilt seeded world with both shafts restored, empty inventories and world props, and no leftover food buff.

To save time, automation positions only the local player body for travel, staging and melee, and sets melee facing; it does not reposition either body during the observed room and shaft falls. It uses `request_action` (the same path as E and the recipe/combat keys) and the prototype surface-edit request with native physics ray hits. No inventory grants, direct foe damage, or loot injection occur. For the final reset check only, the test uses the authoritative `damage_player` entry point on players to trigger the wipe, rather than waiting for another fight.
