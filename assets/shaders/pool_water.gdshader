shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec4 shallow_color : source_color = vec4(0.18, 0.56, 0.43, 0.84);
uniform vec4 deep_color : source_color = vec4(0.06, 0.25, 0.20, 0.94);
uniform float wave_speed = 0.6;
uniform float wave_scale = 18.0;
uniform float ripple_strength = 0.03;

float wave_pattern(vec2 p, float t) {
	float w1 = sin(p.x * 1.3 + t * 1.1) * cos(p.y * 1.7 - t * 0.9);
	float w2 = sin((p.x + p.y) * 2.1 - t * 1.4) * 0.5;
	float w3 = cos((p.x - p.y) * 3.0 + t * 0.8) * 0.25;
	return (w1 + w2 + w3) / 1.75;
}

void vertex() {
	float t = TIME * wave_speed;
	float h = wave_pattern(VERTEX.xz * 0.35, t) * ripple_strength;
	VERTEX.y += h;
}

void fragment() {
	float t = TIME * wave_speed;
	vec2 uv_scaled = UV * wave_scale;
	float w = wave_pattern(uv_scaled, t);
	float w_dx = wave_pattern(uv_scaled + vec2(0.05, 0.0), t);
	float w_dy = wave_pattern(uv_scaled + vec2(0.0, 0.05), t);

	vec3 n = normalize(vec3((w - w_dx) * 3.5, 1.0, (w - w_dy) * 3.5));
	NORMAL = (VIEW_MATRIX * vec4(n, 0.0)).xyz;

	float mix_factor = clamp(w * 0.5 + 0.5, 0.0, 1.0);
	vec4 col = mix(deep_color, shallow_color, mix_factor);

	ALBEDO = col.rgb;
	ALPHA = col.a;
	ROUGHNESS = 0.14;
	METALLIC = 0.08;
	SPECULAR = 0.65;
}
