class_name ItemDefinition
extends Resource
## Item identity and presentation shared by Survival's inventory and world drops.

@export var id: StringName
@export var display_name: String
@export var sort_order := 0
@export var drop_color := Color("d9ffb0")
@export var is_station := false
@export var station_scene: PackedScene
@export var unique_in_inventory := false

@export_group("Food")
@export var food_bonus_health := 0.0
@export var food_bonus_stamina := 0.0
@export var food_duration_seconds := 0.0
