class_name RecipeDefinition
extends Resource
## A host-authoritative crafting action. The id is also the action sent by the UI.

@export var id: StringName
@export var sort_order := 0
@export var ingredients: Dictionary[StringName, int] = {}
@export var output: StringName
@export_range(1, 99, 1) var output_count := 1
## Placement and station requirements are independent; e.g. a pot is placed beside a fire.
@export var place_in_world := false
@export var requires_campfire := false
@export var requires_working_pot := false
