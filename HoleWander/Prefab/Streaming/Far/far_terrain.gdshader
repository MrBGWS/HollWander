shader_type spatial;

uniform vec2 center_xz;
uniform float near_radius = 48.0;
uniform float outer_radius = 128.0;
uniform float overlap_drop = 0.0;

void vertex() {
	float radius = distance(UV, center_xz);
	VERTEX.y -= overlap_drop * (1.0 - smoothstep(near_radius + 12.0, near_radius + 28.0, radius));
}
uniform vec4 ground_color : source_color = vec4(0.34, 0.39, 0.23, 1.0);

// Screen-space 4x4 Bayer thresholds. Discarding selected samples preserves
// opaque depth writes and avoids transparent sorting between terrain tiles.
float fade_threshold(vec2 pixel) {
	vec2 low = mod(floor(pixel), 2.0);
	vec2 high = mod(floor(pixel * 0.5), 2.0);
	float low_index = 2.0 * abs(low.x - low.y) + low.y;
	float high_index = 2.0 * abs(high.x - high.y) + high.y;
	return (4.0 * low_index + high_index + 0.5) / 16.0;
}

void fragment() {
	// UV stores origin-relative X/Z, not normalized texture coordinates.
	float radius = distance(UV, center_xz);
	float inner_fade = smoothstep(near_radius, near_radius + 12.0, radius);
	float outer_fade = 1.0 - smoothstep(outer_radius - 16.0, outer_radius, radius);
	if (inner_fade * outer_fade < fade_threshold(FRAGCOORD.xy)) {
		discard;
	}
	ALBEDO = ground_color.rgb;
	ROUGHNESS = 1.0;
}
