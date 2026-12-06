extends Resource
## Shared logical material rules; native terrain stores only signed density samples.

@export var id: StringName
@export var display_name: String
@export var tint := Color.WHITE
@export var hand_diggable := false
@export var pick_diggable := false
## The brush may use this material to fill terrain.
@export var placeable := false
## Air can receive fill; unlike `placeable`, this does not make air a brush material.
@export var accepts_fill := false


func can_dig(pick: bool) -> bool:
	return pick_diggable if pick else hand_diggable
