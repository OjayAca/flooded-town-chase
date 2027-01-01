shader_type spatial;
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, shadows_disabled;

uniform vec4 tint_color : source_color = vec4(1.0, 0.812, 0.42, 1.0);
uniform float intensity : hint_range(0.0, 2.0) = 0.62;
uniform float ripple_speed = 2.4;
uniform float ripple_strength : hint_range(0.0, 0.2) = 0.065;

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float phase = v_world_pos.x * 2.17 + v_world_pos.z * 0.73;
	float y = UV.y;

	// Gentle horizontal shimmer wave that grows slightly stronger further from the wall.
	float wave = sin(y * 16.0 - TIME * ripple_speed + phase) * 0.65
		+ sin(y * 29.0 + TIME * (ripple_speed * 0.73) - phase * 1.3) * 0.35;
	float shifted_x = UV.x + wave * ripple_strength * (0.25 + 0.75 * y);

	// Soft vertical pillar centered on shifted_x, slightly wider near bottom.
	float half_w = mix(0.32, 0.44, y);
	float horiz_fade = 1.0 - smoothstep(half_w * 0.38, half_w, abs(shifted_x - 0.5));

	// Fade smoothly downward into the dark canal water.
	float vert_fade = pow(clamp(1.0 - y, 0.0, 1.0), 1.45);
	float top_clip = smoothstep(0.0, 0.06, y);

	// Subtle horizontal dark wave breaks across the reflection streak.
	float break_mask = 0.72 + 0.28 * sin(y * 22.0 - TIME * (ripple_speed * 1.15) + phase * 0.6);
	float flicker = 0.90 + 0.10 * sin(TIME * 3.1 + phase * 2.3);

	float alpha = horiz_fade * vert_fade * top_clip * break_mask * flicker * intensity;
	ALBEDO = tint_color.rgb * alpha;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
