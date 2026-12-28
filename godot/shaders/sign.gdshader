shader_type spatial;
render_mode unshaded, cull_disabled;
// Neon signs: text comes from the baked mask atlas (tools/bake_signs.gd); per-instance custom data:
// x = atlas cell (0..23 horizontal 4x6, 24..33 vertical stacked 10x1), y = style (0 tube, 1 backlit box),
// z = 0 steady or a flicker seed, w = 1 for double-sided blade signs (unmirrored text on the back).
// Layout must match tools/bake_signs.gd.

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
	// 10 vertical stacked-letter cells 128x512 in one row starting at y=768: 10 cols
	float col = clamp(float(idx - 24), 0.0, 9.0);
	return vec2(col * 0.0625, 0.6) + uv * vec2(0.0625, 0.4);
}

void fragment() {
	int idx = clamp(int(v_custom.x + 0.5), 0, 33);
	float style = v_custom.y;
	float seed = v_custom.z;
	float blade = v_custom.w;
	vec2 uv = UV;
	// blade signs are single quads drawn from both sides: flip the back face so the letters read correctly
	if (blade > 0.5 && !FRONT_FACING) {
		uv.x = 1.0 - uv.x;
	}
	vec2 cuv = sign_cell_uv(idx, uv);
	float m = texture(atlas, cuv).a;
	vec3 col = COLOR.rgb;
	// push the palette toward its dominant hue so tone-mapping and bloom stay coloured
	float col_max = max(col.r, max(col.g, max(col.b, 0.001)));
	vec3 hue = pow(col / col_max, vec3(3.0));
	if (min(hue.r, min(hue.g, hue.b)) > 0.7) {
		hue = vec3(1.0, 0.70, 0.32); // warm-white palette slot -> amber so it still has a coloured halo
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
	float d_edge = min(min(uv.x, 1.0 - uv.x) * v_size.x, min(uv.y, 1.0 - uv.y) * v_size.y);

	vec3 out_col;
	if (style < 0.5) {
		// tube lettering on a dark board with a thin neon border
		vec3 board = vec3(0.010, 0.012, 0.017) + hue * 0.008;
		// erode the glyph mask a little: only a thin centre of each stroke stays near-white
		vec2 px = vec2(1.0 / 2048.0, 1.0 / 1280.0) * 5.0;
		float mi = m;
		mi = min(mi, texture(atlas, cuv + vec2(px.x, 0.0)).a);
		mi = min(mi, texture(atlas, cuv - vec2(px.x, 0.0)).a);
		mi = min(mi, texture(atlas, cuv + vec2(0.0, px.y)).a);
		mi = min(mi, texture(atlas, cuv - vec2(0.0, px.y)).a);
		float edge = smoothstep(0.03, 0.42, m);
		float core = smoothstep(0.64, 0.97, mi);
		vec3 tube = hue * edge * 1.05;
		tube = mix(tube, vec3(1.0, 0.97, 0.93) * 0.98, core * 0.80);
		float aa = max(fwidth(d_edge), 0.0015);
		float bd = abs(d_edge - 0.065);
		float border = 1.0 - smoothstep(0.017, 0.023 + aa, bd);
		float bcore = smoothstep(0.84, 0.99, border);
		vec3 border_col = hue * 0.95;
		border_col = mix(border_col, vec3(1.0, 0.96, 0.90) * 0.98, bcore * 0.12);
		out_col = board + (tube + border_col * border) * boost * flick;
	} else {
		// backlit box: translucent face lit unevenly from inside (soft tube hotspots, one side a
		// little brighter), noticeable corner/edge falloff into a dark frame, dark lettering.
		float pid = fract(v_custom.x * 0.137 + col.r * 3.7 + col.g * 5.1 + col.b * 2.3);
		vec2 c1 = vec2(0.30 + 0.15 * sin(pid * 19.0), 0.42 + 0.10 * cos(pid * 11.0));
		vec2 c2 = vec2(0.72 - 0.13 * cos(pid * 15.0 + 1.0), 0.58 - 0.09 * sin(pid * 23.0));
		vec2 d1 = (uv - c1) * vec2(1.0, 2.1);
		vec2 d2 = (uv - c2) * vec2(1.0, 2.3);
		float inner = 0.24 + 0.62 * exp(-dot(d1, d1) * 5.5) + 0.42 * exp(-dot(d2, d2) * 6.5);
		inner *= 0.84 + 0.16 * sin(uv.x * 9.0 + pid * 31.0) * sin(uv.y * 5.0 + pid * 17.0);
		float ex = smoothstep(0.03, 0.30, min(uv.x, 1.0 - uv.x));
		float ey = smoothstep(0.08, 0.48, min(uv.y, 1.0 - uv.y));
		float edge_shade = 0.10 + 0.90 * ex * ey;
		vec2 q = uv - 0.5;
		float corner = 1.0 - 0.62 * smoothstep(0.26, 0.70, length(q * vec2(1.0, 0.55)));
		vec3 panel = hue * boost * (0.10 + 0.58 * inner) * edge_shade * corner;
		vec3 ink = vec3(0.018, 0.016, 0.022) + hue * 0.018;
		float frame = 1.0 - smoothstep(0.035, 0.060, d_edge);
		float ink_m = smoothstep(0.14, 0.50, m); // keep letters dark after mipmaps blur the mask
		vec3 face = mix(panel * flick, ink, ink_m);
		out_col = mix(face, vec3(0.024, 0.022, 0.028), frame);
	}
	ALBEDO = out_col;
}
