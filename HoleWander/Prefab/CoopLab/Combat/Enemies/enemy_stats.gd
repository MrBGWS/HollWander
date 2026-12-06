extends Resource
## One shared inspector schema; each actor has its own .tres tuning asset.

enum Kind { QUAKE_MUSHROOM, BOAR }

@export var id: StringName
@export var kind: Kind
@export var display_name := ""
@export var appearance: PackedScene
@export var spawn_offset := Vector3.ZERO
@export_range(1.0, 200.0, 1.0, "or_greater") var max_hp := 32.0
@export_range(0.1, 1.5, 0.05) var body_radius := 0.44
@export_range(0.2, 3.0, 0.1) var body_height := 1.45
@export_range(1.0, 15.0, 0.1) var aggro_range := 5.2
@export_range(1.0, 15.0, 0.1) var leash_range := 6.0
@export_range(0.1, 5.0, 0.1) var move_speed := 2.0

@export_group("Quake Mushroom")
@export_range(0.15, 2.0, 0.05) var quake_windup := 0.38
@export_range(0.5, 5.0, 0.05) var quake_radius := 2.4
@export_range(1.0, 10.0, 0.1) var jump_speed := 5.8
@export_range(1.0, 50.0, 1.0, "or_greater") var quake_damage := 14.0
@export_range(0.15, 3.0, 0.05) var quake_recovery := 0.75

@export_group("Boar · Gore")
@export_range(0.2, 4.0, 0.05) var gore_reach := 1.5
@export_range(0.15, 2.0, 0.05) var gore_windup := 0.28
@export_range(1.0, 50.0, 1.0, "or_greater") var gore_damage := 8.0
@export_range(0.15, 3.0, 0.05) var gore_recovery := 0.55

@export_group("Boar · Charge")
@export_range(0.2, 2.0, 0.05) var charge_windup := 0.7
@export_range(0.5, 12.0, 0.1) var charge_distance := 6.0
@export_range(1.0, 16.0, 0.1) var charge_speed := 8.5
@export_range(0.3, 3.0, 0.05) var charge_width := 1.8
@export_range(1.0, 50.0, 1.0, "or_greater") var charge_damage := 16.0
@export_range(0.15, 3.0, 0.05) var charge_recovery := 0.85
