extends Resource
## All distances in world metres, all times in seconds. Visual scene sizing is independent.

@export var id: StringName

@export_group("Encounter")
@export_range(1.0, 10000.0, 1.0) var max_health := 150.0
@export_range(1.0, 32.0, 0.1) var aggro_radius := 9.5
@export_range(0.5, 16.0, 0.1) var aggro_height := 5.0
@export_range(0.1, 8.0, 0.05) var first_attack_delay := 0.9
@export_range(0.1, 8.0, 0.05) var idle_between_attacks := 0.55
@export_range(0.1, 5.0, 0.05) var recovery_seconds := 1.15
@export_range(0.1, 4.0, 0.05) var body_melee_radius := 1.15
@export_flags_3d_physics var terrain_mask := 1
@export var snap_base_to_floor := true
@export_range(0.1, 6.0, 0.1) var base_probe_up := 1.4
@export_range(0.1, 10.0, 0.1) var base_probe_down := 3.0
@export_range(0.0, 1.0, 0.01) var floor_min_normal_y := 0.57

@export_group("Spore Sacs")
@export_range(0.1, 6.0, 0.05) var lob_windup := 0.85
@export_range(1, 6, 1) var sacs_per_lob := 2
@export_range(1, 16, 1) var max_active_sacs := 6
@export_range(0.1, 12.0, 0.05) var sac_hatch_delay := 4.0
@export_range(1.0, 500.0, 1.0) var sac_health := 25.0
@export_range(0.3, 5.0, 0.05) var sac_flight_seconds := 1.1
@export_range(0.1, 8.0, 0.05) var sac_arc_height := 2.05
@export_range(0.1, 4.0, 0.05) var sac_scatter := 1.35
@export_range(0.1, 2.0, 0.05) var sac_melee_radius := 0.42
@export_range(0.0, 1.0, 0.01) var quake_weight := 0.5

@export_group("Spore Barrage")
@export_range(0.1, 6.0, 0.05) var fan_windup := 0.85
@export_range(1, 12, 1) var fan_aimed_shots := 5
@export_range(1.0, 60.0, 1.0) var fan_aimed_width_degrees := 56.0
@export_range(0, 20, 1) var fan_outer_shots := 8
@export_range(1, 52, 1) var max_active_shots := 16
@export_range(0.5, 30.0, 0.1) var shot_speed := 7.2
@export_range(0.1, 5.0, 0.05) var shot_lifetime := 2.35
@export_range(0.05, 0.8, 0.01) var shot_radius := 0.22
@export_range(0.0, 200.0, 1.0) var shot_damage := 14.0
@export_range(0.0, 2.0, 0.05) var shot_player_cooldown := 0.25
@export_range(0.1, 1.2, 0.01) var target_radius := 0.34
@export_range(0.3, 3.0, 0.05) var target_height := 1.65
