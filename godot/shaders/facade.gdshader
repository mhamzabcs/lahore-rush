shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx, fog_disabled;
// Building facades: CC0 painted plaster mapped from the existing along / y coordinates at
// 2.5 m per tile, with rain streaks under windows and damp grime in the lowest 1.5 m.
// Windows are recessed dark glass with dim varied interiors (curtains, dim rooms, tube light, TV).
// Per-instance custom data (INSTANCE_CUSTOM through a varying):
//   rgb = building's neon colour; a = 0 for ordinary buildings. For neon buildings
//   a = ledge_code + 1 (+0.5 when the road-facing front face is local +X). The front wall
//   takes a tight neon wash beside the roof edge, both front corners and 1-2 ledges; side
//   walls only take the wash fading back ~3 m from the front corner; the back stays dark.

uniform sampler2D plaster_diff_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plaster_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plaster_rough_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plaster_ao_tex : filter_linear_mipmap_anisotropic, repeat_enable;

uniform float lit_fraction = 0.09;
uniform float window_w = 2.2;
uniform float window_h = 1.75;
uniform float window_bottom = 3.9;
uniform float energy = 0.30;
uniform float shop_energy = 0.045;
uniform float neon_strength = 0.40;
uniform float plaster_tile = 2.5;
uniform float plaster_gain = 2.35;
uniform float plaster_albedo_gain = 1.80;
uniform float non_neon_ambient_lift = 0.55;
uniform float plaster_normal_strength = 0.70;
uniform float grime_strength = 0.78;
uniform vec3 base_color : source_color = vec3(0.30, 0.27, 0.27);

// Height-aware distance haze: matches the sky gradient behind the building so tall far towers
// blend into the violet sky as they rise instead of turning into flat orange cut-outs.
uniform float haze_begin = 68.0;
uniform float haze_end = 350.0;
uniform float haze_curve = 1.05;
uniform float haze_density = 1.0;
uniform float haze_mode = 1.0; // 1 = Forward+ depth haze toward sky gradient, 0 = Compatibility exponential fog
uniform float haze_exp_density = 0.0022;
uniform vec3 haze_flat_color = vec3(0.114, 0.102, 0.15);
uniform vec3 sky_zenith_color = vec3(0.0175, 0.013, 0.0275);
uniform vec3 sky_horizon_color = vec3(0.030, 0.021, 0.034);
uniform vec3 sky_glow_color = vec3(0.772, 0.527, 0.403);
uniform float sky_glow_height = 0.23;

const float ROOF_TUBE_OFF = 0.35;

// street lamps wash the lower floors: COLOR.a = 100 + position of the nearest lamp along the front
uniform float lamp_h = 10.45;
uniform float lamp_dist = 13.8; // from the lamp head to the building line
uniform float lamp_step = 26.0; // to the next lamp on this side
uniform float lamp_gain = 1.7;
uniform vec3 lamp_tint = vec3(1.0, 0.95, 0.86);

varying float v_lamp;
varying vec3 v_world;
varying vec3 v_normal;
varying vec4 v_custom;
varying vec3 v_axis_x;
varying vec3 v_axis_z;
varying vec3 v_front_n;
varying float v_front_sign;
varying float v_local_x;
varying float v_half_d;
varying float v_view_z;
varying float v_along;
varying float v_half_w;
varying float v_base_y;
varying float v_top_y;

void vertex() {
	v_lamp = COLOR.a;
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
	// view-space depth for a cheap conservative near-facade early-out in the fragment haze
	v_view_z = -(VIEW_MATRIX * vec4(v_world, 1.0)).z;
	float bh = length(MODEL_MATRIX[1].xyz);
	v_base_y = MODEL_MATRIX[3].y - 0.5 * bh;
	v_top_y = MODEL_MATRIX[3].y + 0.5 * bh;
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

float neon_fade(float d) {
	// brighter right beside the tube, quicker falloff, gone by 3 m
	return pow(clamp(1.0 - d / 3.0, 0.0, 1.0), 2.6);
}

vec3 sky_at_height(float h) {
	// Mirrors shaders/night_sky.gdshader (the non-cubemap branch).
	if (h >= 0.0) {
		float t = pow(clamp(h / 0.42, 0.0, 1.0), 0.70);
		vec3 base = mix(sky_horizon_color, sky_zenith_color, t);
		float glow = pow(clamp(1.0 - h / sky_glow_height, 0.0, 1.0), 2.4);
		return mix(base, sky_glow_color, glow * 0.97);
	}
	vec3 base = mix(sky_horizon_color, sky_zenith_color * 0.35, clamp(-h * 5.0, 0.0, 1.0));
	float glow = pow(clamp(1.0 + h / 0.10, 0.0, 1.0), 2.0);
	return mix(base, sky_glow_color, glow * 0.85);
}

void fragment() {
	vec3 n = normalize(v_normal);
	vec3 tint = COLOR.rgb;
	vec3 n_g = normalize(v_normal);
	float wall = step(0.5, 1.0 - abs(n_g.y));
	// horizontal coordinate along any vertical facade (works for curved/angled buildings)
	vec2 flat_n = normalize(n_g.xz + vec2(1e-5, 0.0));
	vec2 along_dir = vec2(-flat_n.y, flat_n.x);
	float along = dot(v_world.xz, along_dir);
	float y = v_world.y;

	// ---- plaster PBR (world along / y, 2.5 m per tile) + world-space normal
	vec2 puv = vec2(along, y) / plaster_tile;
	if (wall < 0.5) {
		puv = v_world.xz / plaster_tile;
	}
	vec3 pdiff = texture(plaster_diff_tex, puv).rgb;
	vec3 pnrm = texture(plaster_normal_tex, puv).xyz * 2.0 - 1.0;
	float progh = texture(plaster_rough_tex, puv).r;
	float pao = texture(plaster_ao_tex, puv).r;
	vec3 plaster_detail = mix(vec3(1.0), pdiff * plaster_gain, 1.55);
	vec3 wall_tone = vec3(0.75 + 0.35 * hash21(floor(v_world.xz * 0.35)));
	vec3 albedo = base_color * wall_tone * tint * plaster_detail * plaster_albedo_gain;
	albedo *= mix(1.0, pao, 0.65);
	float roughness = clamp(progh * 0.84 + 0.10, 0.62, 0.98);

	// world-space normal from OpenGL plaster normal map (tilt is subtle; no mesh tangents needed)
	vec3 T = normalize(vec3(along_dir.x, 0.0, along_dir.y) + vec3(1e-5, 0.0, 0.0));
	vec3 B = vec3(0.0, 1.0, 0.0);
	vec3 n_world = normalize(n_g + (T * pnrm.x + B * pnrm.y) * plaster_normal_strength * wall);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	// ---- window grid derived from the same world-space coordinates
	vec2 cell = vec2(along / window_w, (y - window_bottom) / window_h);
	vec2 id = floor(cell);
	vec2 f = fract(cell);
	float upper = step(window_bottom + 0.25, y);
	float win = step(0.28, f.x) * step(f.x, 0.72) * step(0.28, f.y) * step(f.y, 0.74);
	float opening = win * upper;
	float glass_in = step(0.325, f.x) * step(f.x, 0.675) * step(0.325, f.y) * step(f.y, 0.695);
	float glass = opening * glass_in;
	float frame = opening * (1.0 - glass_in);
	float floor_on = step(0.42, hash21(vec2(id.y, 7.7)));

	// rain streaks running down from upper windows + damp grime in the lowest 1.5 m
	float wx = f.x;
	float wy = (y - window_bottom) / window_h;
	float dist_w = mod(0.28 - fract(wy), 1.0) * window_h;
	float sx = smoothstep(0.0, 0.035, wx - 0.27) * smoothstep(0.0, 0.035, 0.73 - wx);
	float streak_seed = 0.30 + 0.70 * hash21(vec2(id.x, 4.9));
	float streak = smoothstep(1.65, 0.04, dist_w) * sx * streak_seed;
	streak *= 0.70 + 0.30 * vnoise(vec2(along * 5.0, y * 0.85));
	streak *= step(window_bottom - 1.65, y) * upper * wall;
	float rel_y = max(y - v_base_y, 0.0);
	float low = 1.0 - smoothstep(0.0, 1.5, rel_y);
	float grime_n = vnoise(vec2(along * 0.70, y * 0.45)) * 0.65
		+ vnoise(vec2(along * 2.60, y * 1.70) + vec2(3.1, 7.4)) * 0.35;
	float grime = low * (0.40 + 0.60 * grime_n) * wall;
	albedo *= mix(vec3(1.0), vec3(0.48, 0.50, 0.46), grime * grime_strength);
	albedo *= 1.0 - 0.32 * streak;
	roughness = mix(roughness, 0.58, grime * grime_strength * 0.45);
	roughness = mix(roughness, 0.66, streak * 0.35);

	// ---- street-level shop bays: wide glass with pillars between bays
	float bay = fract(along / 7.0);
	float bay_id = floor(along / 7.0);
	float bay_open = step(0.22, bay) * step(bay, 0.68);
	float shop = step(0.6, y) * step(y, 2.95);
	float bay_lit = step(hash21(vec2(bay_id, 3.7)), 0.42);
	float shop_pick = hash21(vec2(bay_id, 9.1));
	vec3 shop_col = mix(vec3(1.0, 0.68, 0.40), vec3(0.95, 0.80, 0.58), step(0.5, shop_pick));
	shop_col = mix(shop_col, vec3(0.45, 0.55, 0.68) * 0.7, step(0.86, shop_pick));
	float shelves = 0.55 + 0.45 * step(0.45, fract(y * 2.1)) * step(0.12, fract(along * 0.9 + bay_id * 0.37));
	float shop_glass = shop * bay_open;

	// ---- upper windows: recessed dark glass, varied dim interiors
	float lit = step(hash21(id + 3.1), lit_fraction) * floor_on;
	float style = hash21(id + vec2(5.3, 17.1));
	float pick = hash21(id + 5.3);
	vec3 warm_a = mix(vec3(1.0, 0.72, 0.44), vec3(1.0, 0.56, 0.28), step(0.45, pick));
	float gx = clamp((f.x - 0.28) / 0.44, 0.0, 1.0);
	float gy = clamp((f.y - 0.28) / 0.46, 0.0, 1.0);
	// curtain folds drawn across the window, slightly open in the middle
	float folds = 0.62 + 0.38 * (0.5 + 0.5 * sin(gx * 34.0 + id.x * 2.1 + id.y * 0.7));
	float curtain_gap = smoothstep(0.42, 0.58, abs(gx - 0.5)) * 0.45 + 0.55;
	vec3 curtain_col = warm_a * folds * curtain_gap * 0.72;
	// dim room: ceiling-biased warm wash + dark furniture silhouette near the sill
	vec3 room_col = warm_a * (0.26 + 0.48 * smoothstep(0.30, 0.74, gy));
	room_col *= 0.72 + 0.28 * step(0.34, gy);
	// cool tube light near the top of the window
	float tube = exp(-pow((gy - 0.86) / 0.09, 2.0));
	vec3 tube_col = vec3(0.70, 0.86, 1.0) * (0.30 + 0.75 * tube);
	// TV blue: a dim box inside the window with horizontal scan bands
	float tv_box = step(0.20, gx) * step(gx, 0.80) * step(0.16, gy) * step(gy, 0.58);
	float scan = 0.55 + 0.45 * sin(gy * 90.0 + id.x * 7.0 + id.y * 3.0);
	vec3 tv_col = vec3(0.20, 0.40, 1.0) * (0.14 + tv_box * (0.38 + 0.34 * scan));
	vec3 interior = curtain_col;
	if (style > 0.42) {
		interior = room_col;
	}
	if (style > 0.76) {
		interior = tube_col;
	}
	if (style > 0.89) {
		interior = tv_col;
	}
	// recessed perspective shading: top/lintel and side jambs fall darker, sill edge catches light
	float recess = 0.58 + 0.42 * smoothstep(0.0, 0.16, gy) * (1.0 - 0.25 * smoothstep(0.84, 1.0, gy));
	recess *= 0.72 + 0.28 * smoothstep(0.0, 0.10, gx) * smoothstep(0.0, 0.10, 1.0 - gx);
	vec3 glass_emit = interior * lit * energy * recess;

	vec3 emit = vec3(0.0);
	emit += glass_emit * glass;
	emit += shop_col * shop * bay_open * bay_lit * shop_energy * shelves;

	// recessed glass / dark frame overwrite plaster albedo, roughness and specular
	vec3 plaster_base = albedo;
	vec3 glass_base = vec3(0.018, 0.024, 0.034) * (0.65 + 0.35 * smoothstep(0.0, 0.7, gy));
	albedo = mix(albedo, vec3(0.014, 0.014, 0.016), frame);
	albedo = mix(albedo, glass_base, glass);
	float glass_m = max(glass, shop_glass * 0.55);
	albedo = mix(albedo, vec3(0.018, 0.022, 0.030), shop_glass);
	roughness = mix(roughness, 0.28, frame * 0.5);
	roughness = mix(roughness, 0.16, glass);
	roughness = mix(roughness, 0.18, shop_glass * 0.65);
	float spec = mix(0.30, 0.62, max(glass, shop_glass * 0.7));

	// neon building: coloured wash beside the outline tubes, face-aware so side walls
	// fade away from the front corner instead of becoming a flat slab
	vec3 neon_add = vec3(0.0);
	float neon_on = step(0.5, v_custom.a);
	if (neon_on > 0.5) {
		float front_dot = dot(n_g, normalize(v_front_n));
		float is_front = wall * step(0.75, front_dot);
		float is_side = wall * step(0.75, abs(dot(n_g, normalize(v_axis_z))));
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
			// keep the wash from painting flat over the glass
			wash *= 1.0 - 0.62 * glass_m;
			// pick up the plaster grain and damp patches in the wash (mean stays ~1, grain contrast boosted)
			float grain_raw = dot(pdiff, vec3(0.299, 0.587, 0.114)) * plaster_gain;
			float grain = clamp(1.0 + (grain_raw - 0.96) * 2.4, 0.50, 1.50);
			neon_add = v_custom.rgb * wash * neon_strength * grain * (0.82 + 0.18 * streak - 0.22 * grime);
			ALBEDO = albedo + neon_add * 0.05 * wall;
		} else {
			ALBEDO = albedo;
		}
	} else {
		ALBEDO = albedo;
	}

	ROUGHNESS = roughness;
	METALLIC = 0.0;
	SPECULAR = spec;
	// window/shop light keeps a slight paint tint; neon_add is never tinted by the paint colour
	vec3 emit_tint = mix(tint, vec3(1.0), 0.55);
	vec3 light_out = emit * emit_tint + neon_add;
	if (neon_on < 0.5) {
		// subtle albedo-shaped night ambient lift for ordinary buildings: plaster grain + paint
		// colour stay readable, never a flat grey fill, and neon buildings keep their wash lead
		vec3 albedo_only = plaster_base * (1.0 - clamp(max(glass, frame) + shop_glass * 0.75, 0.0, 1.0));
		// warm bounce from the street low down, cool cloud light higher up
		vec3 sky_fill = mix(vec3(0.86, 0.60, 0.44), vec3(0.50, 0.57, 0.82), smoothstep(0.0, 11.0, rel_y)) * non_neon_ambient_lift;
		light_out += albedo_only * sky_fill * (0.85 + 0.15 * clamp(n_g.y * 0.5 + 0.5, 0.0, 1.0));
	}
	if (v_lamp > 50.0 && abs(dot(n_g, v_axis_x)) > 0.75) {
		float first = v_lamp - 100.0;
		float drop = lamp_h - (y - v_base_y);
		float sum = 0.0;
		for (int k = 0; k < 2; k++) {
			float da = v_along - (k == 0 ? first : first - sign(first) * lamp_step);
			float dd = da * da + drop * drop + lamp_dist * lamp_dist;
			float d = sqrt(dd);
			sum += smoothstep(0.0, 0.55, drop / d) * lamp_dist / (d * dd);
		}
		light_out += albedo * lamp_tint * sum * lamp_dist * lamp_dist * lamp_gain;
	}
	// distance haze: Forward+ blends toward the sky gradient at this view elevation (engine fog
	// is off here); Compatibility keeps its exponential flat fog fallback.
	float haze = 0.0;
	vec3 haze_col = vec3(0.0);
	if (haze_mode > 0.5) {
		// Euclidean distance <= 2x view depth at any screen corner: near facades (most pixels)
		// skip the per-pixel distance/sky evaluation entirely.
		if (v_view_z * 2.0 >= haze_begin) {
			vec3 to_cam = v_world - CAMERA_POSITION_WORLD;
			float cam_dist = length(to_cam);
			float raw = (cam_dist - haze_begin) / max(haze_end - haze_begin, 1.0);
			if (raw > 0.0) {
				haze = pow(clamp(raw, 0.0, 1.0), haze_curve) * haze_density;
				if (haze > 0.001) {
					haze_col = sky_at_height(normalize(to_cam).y);
				} else {
					haze = 0.0;
				}
			}
		}
	} else {
		vec3 to_cam = v_world - CAMERA_POSITION_WORLD;
		float cam_dist = length(to_cam);
		haze = 1.0 - exp(-cam_dist * haze_exp_density);
		haze_col = haze_flat_color;
	}
	haze = clamp(haze, 0.0, 1.0);
	if (haze > 0.0) {
		float keep = 1.0 - haze;
		ALBEDO *= keep;
		SPECULAR *= keep;
		EMISSION = light_out * wall * keep + haze_col * haze;
	} else {
		EMISSION = light_out * wall;
	}
}
