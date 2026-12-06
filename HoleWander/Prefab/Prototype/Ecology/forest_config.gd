extends Resource
## Host and replicas must use the same biome resource; state edits never modify it.

@export_group("Layout")
@export_range(0.0, 2.0, 0.05) var relief_scale := 1.0
@export_range(0, 12) var upper_tree_count := 12
@export_range(0, 5) var lower_tree_count := 5

@export_group("Upper palette")
@export var upper_cover := Color("75815d")
@export var upper_soil := Color("805d50")
@export var upper_rock := Color("54505c")
@export var upper_cap_shadows := Color("c4495e")
@export var upper_cap_highlights := Color("f29a60")

@export_group("Lower palette")
@export var lower_cover := Color("555a71")
@export var lower_soil := Color("735b63")
@export var lower_rock := Color("514f68")
@export var lower_cap_shadows := Color("487d96")
@export var lower_cap_highlights := Color("8c76b9")

@export_group("Minerals")
@export var ore_tint := Color(0.29, 0.87, 0.76)
@export var bedrock_tint := Color(0.20, 0.23, 0.32)
