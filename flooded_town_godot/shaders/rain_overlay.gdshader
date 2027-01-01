shader_type canvas_item;
render_mode blend_mix;

uniform vec4 rain_color : source_color = vec4(0.76, 0.85, 0.96, 1.0);
uniform float slant_deg : hint_range(-35.0, 35.0) = 12.0;
uniform float density : hint_range(0.5, 2.0) = 1.0;
uniform float global_opacity : hint_range(0.0, 1.0) = 0.42;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.32;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float rain_layer(vec2 uv, float cols, float speed, float streak_len, float thickness, float seed_offset) {
	// Shift UV vertically by speed, then split into slender columns.
	vec2 p = vec2(uv.x * cols, uv.y * 6.5 - TIME * speed);
	float col_id = floor(p.x) + seed_offset;
	float rnd = hash12(vec2(col_id, 13.7));
	float row_shift = hash12(vec2(col_id, 71.3));
	p.y += row_shift * 9.0;

	float row_id = floor(p.y);
	float active_rnd = hash12(vec2(col_id, row_id + seed_offset * 3.1));
	if (active_rnd < 0.72) {
		return 0.0;
	}

	float local_x = fract(p.x) - (0.18 + 0.64 * hash12(vec2(col_id, row_id * 1.7)));
	float local_y = fract(p.y);

	float x_mask = 1.0 - smoothstep(thickness * 0.25, thickness, abs(local_x));
	float y_head = smoothstep(0.0, 0.10, local_y);
	float y_tail = 1.0 - smoothstep(streak_len * 0.45, streak_len, local_y);
	// Brighter at the leading bottom tip of each falling streak.
	float y_grad = mix(0.25, 1.0, clamp(1.0 - local_y / max(streak_len, 0.001), 0.0, 1.0));
	float vary = 0.55 + 0.45 * rnd;
	return x_mask * y_head * y_tail * y_grad * vary;
}

void fragment() {
	vec2 aspect_uv = vec2(UV.x * 1.846, UV.y);

	// Slant ~12 deg from vertical so rain falls slightly from upper-right to lower-left.
	float ang = radians(slant_deg);
	float cs = cos(ang);
	float sn = sin(ang);
	vec2 slanted = vec2(
		aspect_uv.x * cs + aspect_uv.y * sn,
		-aspect_uv.x * sn + aspect_uv.y * cs
	);

	float l_far = rain_layer(slanted, 62.0 * density, 5.2, 0.58, 0.085, 1.0) * 0.34;
	float l_mid = rain_layer(slanted + vec2(0.37, 0.19), 38.0 * density, 7.6, 0.68, 0.075, 17.0) * 0.56;
	float l_near = rain_layer(slanted + vec2(0.71, 0.43), 24.0 * density, 10.4, 0.80, 0.068, 41.0) * 0.88;

	float streaks = clamp(l_far + l_mid + l_near, 0.0, 1.0) * global_opacity;

	// Subtle dark atmospheric edge vignette framing the flooded town.
	vec2 centered = (UV - vec2(0.5)) * vec2(1.05, 1.12);
	float vig = smoothstep(0.42, 0.96, dot(centered, centered)) * vignette_strength;

	vec3 final_col = mix(vec3(0.015, 0.025, 0.048), rain_color.rgb, clamp(streaks / max(vig + streaks, 0.0001), 0.0, 1.0));
	float final_alpha = clamp(vig + streaks, 0.0, 1.0);
	COLOR = vec4(final_col, final_alpha);
}
