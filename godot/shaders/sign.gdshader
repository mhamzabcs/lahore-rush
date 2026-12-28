shader_type spatial;
render_mode unshaded, cull_disabled;
// Neon signs: text comes from the baked mask atlas (tools/bake_signs.gd); per-instance custom data:
// x = atlas cell (0..23 horizontal 4x6, 24..31 vertical 8x1), y = style (0 tube, 1 backlit box),
// z = 0 steady or a flicker seed, w unused. Layout must match tools/bake_signs.gd.

uniform float boost = 2.8;
uniform sampler2D atlas : filter_linear_mipmap, repeat_disable;

varying vec4 v_custom;
varying vec2 v_size;

void vertex() {
	v_custom = INSTANCE_CUSTOM; // INSTANCE_CUSTOM is vertex-stage only
	v_size = vec2(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz));
}

vec2 sign_cell_uv(int idx, vec2 uv) {
	if (idx < 24) {
		// 24 horizontal cells 512x128 in a 2048x1280 atlas: 4 cols x 6 rows
		float col = float(idx % 4);
		float row = float(idx / 4);
		return vec2(col * 0.25, row * 0.1) + uv * vec2(0.25, 0.1);
	}
	// 8 vertical cells 128x512 in one row starting at y=768: 8 cols
	float col = clamp(float(idx - 24), 0.0, 7.0);
	return vec2(col * 0.0625, 0.6) + uv * vec2(0.0625, 0.4);
}

void fragment() {
	int idx = clamp(int(v_custom.x + 0.5), 0, 31);
	float style = v_custom.y;
	float seed = v_custom.z;
	vec2 cuv = sign_cell_uv(idx, UV);
	float m = texture(atlas, cuv).a;
	vec3 col = COLOR.rgb;
	// push the palette toward its dominant hue so tone-mapping and bloom stay coloured
	float col_max = max(col.r, max(col.g, max(col.b, 0.001)));
	vec3 hue = pow(col / col_max, vec3(4.0));
	if (min(hue.r, min(hue.g, hue.b)) > 0.7) {
		hue = vec3(1.0, 0.74, 0.36); // warm-white palette slot -> amber so it still has a coloured halo
	}

	float flick = 1.0;
	if (seed > 0.001) {
		// about 5% of signs: occasional dropouts plus a gentle tube hum
		float t = floor(TIME * 17.0 + seed * 13.0);
		float r = fract(sin(dot(vec2(t, seed * 97.0), vec2(12.9898, 78.233))) * 43758.5453);
		flick = mix(0.22, 1.0, smoothstep(0.08, 0.32, r));
		flick *= 0.86 + 0.14 * sin(TIME * (9.0 + seed * 15.0) + seed * 40.0);
	}

	// distance from the quad edge in metres, so borders/frames keep a constant tube thickness
	float d_edge = min(min(UV.x, 1.0 - UV.x) * v_size.x, min(UV.y, 1.0 - UV.y) * v_size.y);

	vec3 out_col;
	if (style < 0.5) {
		// tube lettering on a dark board with a thin neon border
		vec3 board = vec3(0.010, 0.012, 0.017) + hue * 0.006;
		// erode the glyph mask a little: only a thin centre of each stroke stays near-white
		vec2 px = vec2(1.0 / 2048.0, 1.0 / 1280.0) * 5.0;
		float mi = m;
		mi = min(mi, texture(atlas, cuv + vec2(px.x, 0.0)).a);
		mi = min(mi, texture(atlas, cuv - vec2(px.x, 0.0)).a);
		mi = min(mi, texture(atlas, cuv + vec2(0.0, px.y)).a);
		mi = min(mi, texture(atlas, cuv - vec2(0.0, px.y)).a);
		float edge = smoothstep(0.03, 0.42, m);
		float core = smoothstep(0.66, 0.97, mi);
		vec3 tube = hue * edge * 0.72;
		tube = mix(tube, vec3(1.0, 0.97, 0.92) * 0.95, core * 0.72);
		float aa = max(fwidth(d_edge), 0.0015);
		float bd = abs(d_edge - 0.065);
		float border = 1.0 - smoothstep(0.017, 0.023 + aa, bd);
		float bcore = smoothstep(0.84, 0.99, border);
		vec3 border_col = hue * 0.75;
		border_col = mix(border_col, vec3(1.0, 0.96, 0.90) * 0.95, bcore * 0.06);
		out_col = board + (tube + border_col * border) * boost * flick;
	} else {
		// backlit box: saturated coloured panel, dark letters, dark frame
		vec3 panel = hue * boost * 0.43;
		vec2 q = UV - 0.5;
		panel *= 1.0 - 0.12 * dot(q, q);
		vec3 ink = vec3(0.018, 0.016, 0.022) + hue * 0.015;
		float frame = 1.0 - smoothstep(0.035, 0.060, d_edge);
		float ink_m = smoothstep(0.14, 0.50, m); // keep letters dark after mipmaps blur the mask
		vec3 face = mix(panel * flick, ink, ink_m);
		out_col = mix(face, vec3(0.028, 0.026, 0.032), frame);
	}
	ALBEDO = out_col;
}
