# StreamingNet ENet regression

From the project root (where `project.godot` lives):

```powershell
./Tests/StreamingNet/run_enet_test.ps1 -Godot 'C:\path\to\Godot_console.exe'
```

Use the project’s Godot build with native voxel support. The launcher starts two headless Godot processes on localhost UDP (default port `28735`, override with `-Port`), requires clean exits and a PASS from both, and retains per-role logs in the printed temporary directory.

Using an [isolated Coop scene](<../Streaming/Fixtures/streaming_coop.tscn>) that runs the production streaming adapter, the regression checks that the two players activate the real room hatch and fall onto the native upper terrain. It then stages them at X=-110/+110 and verifies exchanged world poses, each local native block, both locations resident on the host, and the host's location unloaded on the guest. The host digs through the production edit API while the guest is out of interest. On re-entry the guest must read every changed raw SDF value from its own native terrain exactly as committed on the host. The host’s sample file is an assertion oracle only; no replica data is applied from it. The test deliberately relocates local bodies between distant sites but does not set assignments, remote poses, viewers, or edit journals.

Pass `-Fungus` to add the streamed fungus regression without skipping any baseline checks. Both peers compare independently generated deterministic specs, alternate real camera-ray hits against two resident stem colliders, and each collects one three-wood drop through the production E handler (`try_collect_wood`). Both move out of interest, verify an untouched control tree and native block unload, then return and verify the control respawns but neither harvested tree nor its drop does. Retrying E on both peers must leave both wood totals unchanged. The host's spec file is a comparison oracle only; all harvest and inventory changes travel through the production room.

Finally, both peers approach a cold landing site. Host-only setup brushes leave an intact deep plug; the shaft notice must make the lower landing ready on both peers before either descends below the depth trigger. Both stage onto the replicated plug. A real guest pick RPC is queued, then a nearby lower edit invalidates the guest's last ACK; the host must leave the plug intact until a fresh ACK arrives. The guest finishes the cut through the production edit API. Neither body is moved by the test after staging on the plug: both must fall under gravity, retain their body and camera, land on the native lower collider, and observe both grounded layer-2 poses over ENet.
