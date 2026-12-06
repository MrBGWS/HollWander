shader_type spatial;

uniform vec4 soil_tint : source_color;
uniform vec4 foundation_tint : source_color;
uniform float foundation_top_world_y;
varying float world_y;

void vertex() {
	world_y = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
}

void fragment() {
	ALBEDO = world_y <= foundation_top_world_y ? foundation_tint.rgb : soil_tint.rgb;
	ROUGHNESS = 0.95;
}
