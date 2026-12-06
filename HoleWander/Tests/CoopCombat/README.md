# Co-op combat ENet regression

From the repository root on Windows:

```powershell
pwsh -File HoleWander/Tests/CoopCombat/run_enet_test.ps1
```

Pass `-Godot <console-executable>` if Godot is installed elsewhere, or `-Port <udp-port>` if the default localhost port (28735) is in use. The launcher prints its temporary directory with separate host/guest logs. Both processes must exit with code 0 and report `PASS`; parse and script errors fail the run.

The test uses the real CoopLab scene, a real ENet host and guest, and the production two-player plate start. Shared files coordinate checks only; no combat or world state travels through them. The test sets only local body positions and facing to stage the interactions, then waits for ordinary pose/assignment replication. Damage is injected only on the host through the same `damage_player` entry point as enemies.

Coverage: guest attack and host dodge stamina costs on both peers, no standing-teammate damage, brief dodge immunity, facing and cooldown with a two-hit partial-health rescue, no wipe when one player goes down while split across layers, and wipe/reset verification with an actual terrain edit as a witness. The original peer IDs and ENet peer remain in the room, the hatch and terrain are restored, and both players can start a second run. The quake mushroom and boar appear in both peers' snapshots each round; in the second round a host attack changes the mushroom's health on both peers.
