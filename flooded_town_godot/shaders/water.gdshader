shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 deep_color : source_color = vec4(0.094, 0.188, 0.302, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.176, 0.318, 0.471, 1.0);
uniform vec4 caustic_color : source_color = vec4(0.290, 0.451, 0.612, 1.0);
uniform float wave_speed = 0.22;
uniform float band_angle_deg = -40.0;
uniform float caustic_intensity = 0.62;
uniform sampler2D noise_tex : hint_default_white, repeat_enable, filter_linear_mipmap;
uniform float use_noise_tex : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D building_ao_tex : hint_default_white, repeat_disable, filter_linear;
uniform float use_building_ao : hint_range(0.0, 1.0) = 0.0;
uniform vec2 map_world_size = vec2(48.0, 26.0);

varying vec3 v_world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		v += amp * value_noise(p);
		p = p * 2.03 + vec2(17.1, 31.7);
		amp *= 0.5;
	}
	return v;
}

vec2 rotate_2d(vec2 p, float angle_rad) {
	float s = sin(angle_rad);
	float c = cos(angle_rad);
	return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float t = TIME * wave_speed;
	float rad = radians(band_angle_deg);

	// Diagonal coordinate frame (~40 deg) to match the reference caustic wave bands.
	vec2 diag = rotate_2d(v_world_pos.xz, rad);
	vec2 diag_alt = rotate_2d(v_world_pos.xz, rad - 0.14);

	float warp = fbm(v_world_pos.xz * 0.22 + vec2(t * 0.35, -t * 0.22));
	float primary_band = sin(diag.x * 1.02 + warp * 2.9 - t * 2.1);
	float secondary_band = sin(diag_alt.x * 0.72 - warp * 2.0 + t * 1.35 + 1.4);
	float soft_waves = smoothstep(-0.42, 0.85, primary_band * 0.62 + secondary_band * 0.38);

	// Subtle broken caustic shimmer along the diagonal wave crests.
	float proc_noise = fbm(diag * vec2(0.32, 0.14) + vec2(-t * 0.48, t * 0.24));
	float tex_noise = texture(noise_tex, v_world_pos.xz * 0.070 + vec2(-t * 0.05, t * 0.04)).r;
	float n_val = mix(proc_noise, tex_noise, use_noise_tex);

	float band_mask = soft_waves * smoothstep(0.24, 0.84, n_val);

	// Fine cross-ripple sparkle so water feels alive under boat lights.
	float micro = value_noise(v_world_pos.xz * 1.8 + vec2(t * 0.7, -t * 0.55));
	float micro2 = value_noise(v_world_pos.xz * 2.7 - vec2(t * 0.5, t * 0.62));
	float ripple_height = (soft_waves * 0.55 + n_val * 0.3 + (micro + micro2) * 0.15);

	vec3 water_col = mix(deep_color.rgb, shallow_color.rgb, soft_waves * 0.68 + warp * 0.22);
	water_col += caustic_color.rgb * band_mask * caustic_intensity;

	// Darken water edges immediately adjacent to buildings for grounded flood AO.
	float edge_ao = 1.0;
	if (use_building_ao > 0.01) {
		vec2 map_uv = clamp(v_world_pos.xz / map_world_size, vec2(0.0), vec2(1.0));
		float raw_ao = texture(building_ao_tex, map_uv).r;
		edge_ao = mix(1.0, mix(0.56, 1.0, smoothstep(0.04, 0.86, raw_ao)), use_building_ao);
	}
	water_col *= edge_ao;

	// Derive subtle surface normal perturbation from wave gradients.
	float dx = dFdx(ripple_height) * 5.2;
	float dy = dFdy(ripple_height) * 5.2;
	NORMAL = normalize(NORMAL + vec3(-dx, 0.0, -dy) * 0.35);

	ALBEDO = water_col;
	ROUGHNESS = mix(0.32, 0.18, soft_waves);
	SPECULAR = 0.68;
	METALLIC = 0.06;
}
