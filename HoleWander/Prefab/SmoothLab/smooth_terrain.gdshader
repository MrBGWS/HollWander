shader_type spatial;
render_mode diffuse_burley;

uniform vec4 grass_color : source_color = vec4(0.45, 0.53, 0.34, 1.0);
uniform vec4 soil_color : source_color = vec4(0.54, 0.38, 0.28, 1.0);
uniform vec4 rock_color : source_color = vec4(0.39, 0.39, 0.43, 1.0);
uniform float rock_surface_top = -5.0;
uniform vec3 terrain_origin;
uniform sampler2D reference_height : filter_linear, repeat_disable;

varying vec3 terrain_pos;

void vertex() {
	terrain_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - terrain_origin;
}

void fragment() {
	float y = terrain_pos.y;
	vec3 world_normal = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float original_y = (texture(reference_height, (terrain_pos.xz + vec2(0.5)) / 33.0).r - 0.5) * 8.0;
	float near_original_surface = 1.0 - smoothstep(0.28, 0.95, abs(y - original_y));
	float cover = smoothstep(0.42, 0.82, world_normal.y) * near_original_surface;
	float exposed_rock = 1.0 - smoothstep(rock_surface_top, rock_surface_top + 0.19, y);
	vec3 tint = mix(mix(soil_color.rgb, grass_color.rgb, cover), rock_color.rgb, exposed_rock);

	// Small continuous variation in terrain space, without chunk-boundary seams.
	vec3 p = terrain_pos;
	float flecks = sin(dot(p, vec3(7.91, 6.58, 5.17))) * sin(dot(p, vec3(4.32, -8.71, 6.43)));
	float mottling = sin(p.x * 0.8 + p.z * 1.43) * sin(p.z * 0.93 - p.x * 1.11 + p.y * 0.7);
	ALBEDO = tint * (1.0 + 0.075 * mottling + 0.045 * flecks);
	ROUGHNESS = 0.96;
}
