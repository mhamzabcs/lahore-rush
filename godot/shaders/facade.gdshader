shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// Building facades: lit shop-front bays at street level + a grid of upper-floor windows,
// all derived from world position so one MultiMesh draws the whole street wall.
// Per-instance custom data (INSTANCE_CUSTOM through a varying):
//   rgb = building's neon colour; a = 0 for ordinary buildings. For neon buildings
//   a = ledge_code + 1 (+0.5 when the road-facing front face is local +X). The front wall
//   takes a tight neon wash beside the roof edge, both front corners and 1-2 ledges; side
//   walls only take the wash fading back ~3 m from the front corner; the back stays dark.

uniform float lit_fraction = 0.09;
uniform float window_w = 2.2;
uniform float window_h = 1.75;
uniform float window_bottom = 3.9;
uniform float energy = 0.30;
uniform float shop_energy = 0.045;
uniform float neon_strength = 0.40;
uniform vec3 base_color : source_color = vec3(0.05, 0.047, 0.058);

const float ROOF_TUBE_OFF = 0.35;

varying vec3 v_world;
varying vec3 v_normal;
varying vec4 v_custom;
varying vec3 v_axis_x;
varying vec3 v_axis_z;
varying vec3 v_front_n;
varying float v_front_sign;
varying float v_local_x;
varying float v_half_d;
varying float v_along;
varying float v_half_w;
varying float v_base_y;
varying float v_top_y;

void vertex() {
	v_custom = INSTANCE_CUSTOM; // INSTANCE_CUSTOM is vertex-stage only
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_axis_x = normalize(MODEL_MATRIX[0].xyz);
	v_axis_z = normalize(MODEL_MATRIX[2].xyz);
	float cf = floor(v_custom.a);
	v_front_sign = ((v_custom.a - cf) > 0.25) ? 1.0 : -1.0;
	v_front_n = v_axis_x * v_front_sign;
	v_local_x = VERTEX.x * length(MODEL_MATRIX[0].xyz);
	v_half_d = 0.5 * length(MODEL_MATRIX[0].xyz);
	v_along = VERTEX.z * length(MODEL_MATRIX[2].xyz);
	v_half_w = 0.5 * length(MODEL_MATRIX[2].xyz);
	float bh = length(MODEL_MATRIX[1].xyz);
	v_base_y = MODEL_MATRIX[3].y - 0.5 * bh;
	v_top_y = MODEL_MATRIX[3].y + 0.5 * bh;
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float neon_fade(float d) {
	// brighter right beside the tube, quicker falloff, gone by 3 m
	return pow(clamp(1.0 - d / 3.0, 0.0, 1.0), 2.6);
}

void fragment() {
	vec3 n = normalize(v_normal);
	vec3 tint = COLOR.rgb;
	float tone = 0.75 + 0.35 * hash21(floor(v_world.xz * 0.35));
	ALBEDO = base_color * tone * tint;
	ROUGHNESS = 0.88;
	METALLIC = 0.0;
	SPECULAR = 0.3;

	float wall = step(0.5, 1.0 - abs(n.y));
	// horizontal coordinate along any vertical facade (works for curved/angled buildings)
	vec2 flat_n = normalize(n.xz + vec2(1e-5, 0.0));
	vec2 along_dir = vec2(-flat_n.y, flat_n.x);
	float along = dot(v_world.xz, along_dir);
	float y = v_world.y;

	// street-level shop bays: wide glass with pillars between bays (mostly warm, a few dim cool)
	float bay = fract(along / 7.0);
	float bay_id = floor(along / 7.0);
	float bay_open = step(0.22, bay) * step(bay, 0.68);
	float shop = step(0.6, y) * step(y, 2.95);
	float bay_lit = step(hash21(vec2(bay_id, 3.7)), 0.42);
	float shop_pick = hash21(vec2(bay_id, 9.1));
	vec3 shop_col = mix(vec3(1.0, 0.68, 0.40), vec3(0.95, 0.80, 0.58), step(0.5, shop_pick));
	shop_col = mix(shop_col, vec3(0.45, 0.55, 0.68) * 0.7, step(0.86, shop_pick));
	float shelves = 0.55 + 0.45 * step(0.45, fract(y * 2.1)) * step(0.12, fract(along * 0.9 + bay_id * 0.37));

	// upper-floor windows: fewer lit, almost all warm and dim, a few faint cool ones
	vec2 cell = vec2(along / window_w, (y - window_bottom) / window_h);
	vec2 id = floor(cell);
	vec2 f = fract(cell);
	float upper = step(window_bottom + 0.25, y);
	float win = step(0.28, f.x) * step(f.x, 0.72) * step(0.28, f.y) * step(f.y, 0.74);
	float floor_on = step(0.42, hash21(vec2(id.y, 7.7)));
	float lit = step(hash21(id + 3.1), lit_fraction) * win * upper * floor_on;
	float win_pick = hash21(id + 5.3);
	vec3 win_col = mix(vec3(1.0, 0.72, 0.44), vec3(1.0, 0.56, 0.28), step(0.45, win_pick));
	win_col = mix(win_col, vec3(0.52, 0.64, 0.82) * 0.6, step(0.84, win_pick));

	vec3 emit = vec3(0.0);
	emit += win_col * lit * energy;
	emit += shop_col * shop * bay_open * bay_lit * shop_energy * shelves;

	// neon building: coloured wash beside the outline tubes, face-aware so side walls
	// fade away from the front corner instead of becoming a flat slab
	vec3 neon_add = vec3(0.0);
	float neon_on = step(0.5, v_custom.a);
	if (neon_on > 0.5) {
		float front_dot = dot(n, normalize(v_front_n));
		float is_front = wall * step(0.75, front_dot);
		float is_side = wall * step(0.75, abs(dot(n, normalize(v_axis_z))));
		float wash = 0.0;
		if (is_front > 0.5) {
			int code = int(floor(v_custom.a) - 1.0);
			float roof_y = v_top_y + ROOF_TUBE_OFF;
			float d_roof = max(roof_y - y, 0.0);
			float dc = max(v_half_w - abs(v_along), 0.0);
			wash = neon_fade(d_roof) * 0.68 + neon_fade(dc) * 0.85;
			// decode the 1-2 outlined floor ledges so the wash sits beside the same tubes
			float d_l = 100.0;
			for (int i = 0; i < 2; i++) {
				int row = -1;
				if (i == 0) {
					if (code == 0) row = 0;
					else if (code == 1) row = 1;
					else if (code == 2) row = 0;
					else if (code == 3) row = 0;
					else row = 1;
				} else {
					if (code == 2) row = 2;
					else if (code == 3) row = 3;
					else if (code == 4) row = 3;
				}
				if (row >= 0) {
					float ly = window_bottom + float(row) * window_h;
					if (ly < v_top_y - 0.02 && ly > v_base_y + 0.1) {
						d_l = min(d_l, abs(y - ly));
					}
				}
			}
			wash += neon_fade(d_l) * 0.62;
			wash = clamp(wash, 0.0, 1.45);
		} else if (is_side > 0.5) {
			// side walls have no roof/ledge tubes: only the vertical front corner, fading along depth
			float front_x = v_front_sign * v_half_d;
			float d_front = abs(v_local_x - front_x);
			wash = neon_fade(d_front) * 0.85;
		}
		if (wash > 0.0) {
			float glass_m = max(win * upper, shop * bay_open * 0.55);
			wash *= 1.0 - 0.62 * glass_m;
			neon_add = v_custom.rgb * wash * neon_strength;
			ALBEDO += neon_add * 0.05 * wall;
		}
	}

	EMISSION = (emit + neon_add) * wall * tint;
}
