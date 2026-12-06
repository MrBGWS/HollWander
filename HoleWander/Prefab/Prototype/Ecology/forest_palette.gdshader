shader_type spatial;
render_mode diffuse_burley;

uniform vec3 terrain_origin;
uniform float rock_face_top = -19.0;
uniform vec4 cover_color : source_color;
uniform vec4 soil_color : source_color;
uniform vec4 rock_color : source_color;
uniform vec4 ore_color : source_color = vec4(0.29, 0.87, 0.76, 1.0);
uniform vec4 bedrock_color : source_color = vec4(0.20, 0.23, 0.32, 1.0);
uniform vec4 ore_beads[8];
uniform vec4 bedrock_beads[4];
uniform sampler2D reference_height : filter_linear, repeat_disable;

varying vec3 local_pos;

void vertex() {
	local_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - terrain_origin;
}

void fragment() {
	vec3 p = local_pos;
	vec3 normal_world = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float original_y = (texture(reference_height, (p.xz + vec2(0.5)) / 33.0).r - 0.5) * 8.0;
	float cover = smoothstep(0.40, 0.83, normal_world.y) * (1.0 - smoothstep(0.27, 0.78, abs(p.y - original_y)));
	float rock = 1.0 - smoothstep(rock_face_top, rock_face_top + 0.28, p.y);
	float ore_distance = 100.0;
	float bedrock_distance = 100.0;
	for (int i = 0; i < 8; i++) {
		vec4 bead = ore_beads[i];
		ore_distance = min(ore_distance, length((p - bead.xyz) * vec3(1.0, 1.15, 1.0)) - bead.w);
	}
	for (int i = 0; i < 4; i++) {
		vec4 bead = bedrock_beads[i];
		bedrock_distance = min(bedrock_distance, distance(p, bead.xyz) - bead.w);
	}
	float mottling = sin(p.x * 0.85 + p.z * 1.22) * sin(p.z * 1.04 - p.x * 1.4 + p.y * 0.71);
	float striation = sin(p.y * 8.9 + p.x * 1.8 + p.z * 1.2);
	float grains = sin(dot(p, vec3(16.7, 13.1, 17.3))) * cos(dot(p, vec3(11.2, -16.4, 10.3)));
	float strands = pow(abs(sin(p.x * 13.5 + p.z * 10.5 + p.y * 3.7 + 2.7 * sin(p.z * 2.9 + p.y))), 5.0);
	vec3 earth = mix(soil_color.rgb, cover_color.rgb, cover) * (1.0 + 0.13 * mottling + 0.06 * grains);
	vec3 stone = rock_color.rgb * (0.9 + 0.12 * mottling + 0.10 * striation + 0.09 * grains);
	stone = mix(stone, bedrock_color.rgb * (0.9 + 0.20 * striation), 1.0 - smoothstep(-0.08, 0.08, bedrock_distance));
	float ore_mask = 1.0 - smoothstep(-0.09, 0.09, ore_distance);
	ALBEDO = mix(mix(earth, stone, rock), ore_color.rgb * (0.40 + 0.60 * strands), ore_mask);
	EMISSION = ore_color.rgb * ore_mask * (0.08 + 0.26 * strands);
	ROUGHNESS = mix(0.92, 0.46, ore_mask);
}
