shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
// Wet asphalt: CC0 asphalt_02 PBR set mapped in world space (two scales blended to hide tiling),
// procedural cracks / tar seams / lane tyre tracks / oil stains, puddles that flatten the normal
// and drop roughness, plus the linear HDR planar mirror of the city rendered by city_world.gd.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 albedo_tint = vec3(0.52, 0.52, 0.525);
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular : hint_range(0.0, 1.0) = 0.55;
uniform float wetness : hint_range(0.0, 1.0) = 0.78;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;

uniform sampler2D refl_tex : filter_linear, repeat_disable;
uniform bool refl_linear = true;
uniform mat4 refl_vp;
uniform vec3 plane_p = vec3(0.0, 0.0, 0.0);
uniform vec3 plane_n = vec3(0.0, 1.0, 0.0);
uniform vec3 cam_pos = vec3(0.0, 0.0, 0.0);
uniform float planar_on : hint_range(0.0, 1.0) = 0.0;
uniform float time_sec = 0.0;
uniform sampler2D puddle_lattice : filter_nearest, repeat_enable; // shared with scripts/splash.gd
uniform sampler2D noise_lattice : filter_linear, repeat_enable; // random values behind wn()
uniform float ripple_on : hint_range(0.0, 1.0) = 1.0;

varying vec3 world_pos;
varying vec2 road_uv;

float wh(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float wn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	return textureLod(noise_lattice, (i + f + 0.5) / 256.0, 0.0).r; // the sampler blends the four corners
}

// value noise on a small shared lattice instead of sin() hashing, which no CPU can reproduce
float pl(ivec2 i) {
	return texelFetch(puddle_lattice, i & ivec2(63), 0).r;
}

float pn(vec2 p) {
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(pl(i), pl(i + ivec2(1, 0)), f.x), mix(pl(i + ivec2(0, 1)), pl(i + ivec2(1, 1)), f.x), f.y);
}

// Small expanding raindrop rings in world XZ. Random drop centres/phases per cell (not a regular
// grid); returns the slope gradient of the ring wavefront so it can bend the puddle normal/mirror.
vec2 rain_ring_grad(vec2 p, float t) {
	vec2 g = vec2(0.0);
	const float S = 1.15;
	vec2 base = floor(p / S);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 c = base + vec2(float(i), float(j));
			float seed = wh(c + vec2(3.1, 7.7));
			if (seed < 0.24) {
				continue;
			}
			vec2 jitter = vec2(wh(c + vec2(11.7, 2.3)), wh(c + vec2(5.9, 13.1))) - 0.5;
			vec2 center = (c + 0.5 + jitter * 0.74) * S;
			float period = mix(1.15, 2.35, wh(c + vec2(8.4, 1.6)));
			float age = mod(t + seed * period * 5.0, period);
			float life = period * 0.62;
			if (age < life) {
				float r = age / life;
				float radius = r * 0.41;
				vec2 d = p - center;
				float dist = length(d) + 1e-4;
				float s1 = (dist - radius) / 0.055;
				float e1 = exp(-s1 * s1);
				float s2 = (dist - radius * 0.56) / 0.042;
				float e2 = exp(-s2 * s2);
				float fade = (1.0 - r) * (1.0 - r) * smoothstep(0.0, 0.10, r);
				float slope = (-2.0 * s1 * e1 - 0.45 * 2.0 * s2 * e2) * fade;
				g += (d / dist) * slope;
			}
		}
	}
	return g;
}

float lane_tracks(float u) {
	// three race/oncoming lanes; UV.x runs 0..1 across each 11 m carriageway
	float t = 0.0;
	for (int i = 0; i < 3; i++) {
		float c = 0.182 + 0.327 * float(i);
		float d1 = abs(u - (c - 0.066));
		float d2 = abs(u - (c + 0.066));
		t = max(t, 1.0 - smoothstep(0.012, 0.070, min(d1, d2)));
	}
	return t;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	road_uv = UV;
}

void fragment() {
	vec2 p = world_pos.xz;
	// ~3 m per tile, with a second scale (and rotated albedo sample) to break repetition
	vec2 uv1 = p / 3.0;
	vec2 uv2 = p / 7.4 + vec2(0.37, 0.61);
	float hide = smoothstep(0.30, 0.70, wn(p * 0.21 + vec2(3.7, 1.9)));
	vec2 p2r = vec2(p.x * 0.86 - p.y * 0.51, p.x * 0.51 + p.y * 0.86);
	vec3 a1 = texture(albedo_tex, uv1).rgb;
	vec3 a2 = texture(albedo_tex, p2r / 7.4 + vec2(0.37, 0.61)).rgb;
	vec3 alb_src = mix(a1, a2, hide * 0.40);
	// neutral grey road, never warm/brown
	float al = dot(alb_src, vec3(0.299, 0.587, 0.114));
	alb_src = mix(alb_src, vec3(al), 0.90);
	// keep the mean but deepen the aggregate grain so dry asphalt is readable at night
	alb_src = max(vec3(0.105) + (alb_src - vec3(0.105)) * 1.55, vec3(0.0));

	float rough1 = texture(rough_tex, uv1).r;
	float rough2 = texture(rough_tex, uv2).r;
	float rough_tex_val = mix(rough1, rough2, 0.35);
	float ao1 = texture(ao_tex, uv1).r;
	float ao2 = texture(ao_tex, uv2).r;
	float ao_val = mix(ao1, ao2, 0.35);

	vec3 nt1 = texture(normal_tex, uv1).xyz * 2.0 - 1.0;
	vec3 nt2 = texture(normal_tex, uv2).xyz * 2.0 - 1.0;
	vec3 nt = normalize(mix(nt1, nt2, 0.35));

	// It has just rained: the whole road is wet in three levels with soft ~0.5-1 m transitions.
	// 1) puddles in broad low spots (~17%), 2) damp film default (~65%), 3) drying patches
	// (~18%) only along tyre tracks. The remaining weight is damp film.
	float low = pn(p * 0.13 + vec2(4.0, 1.0)) * 0.64
		+ pn(p * 0.39 + vec2(1.0, 7.0)) * 0.30
		+ pn(p * 1.70 + vec2(9.0, 2.0)) * 0.06;
	float puddle = smoothstep(0.628, 0.683, low);

	// lane tyre tracks (route-space so they follow the bends)
	float s_m = road_uv.y * 50.0;
	float lat_m = road_uv.x * 11.0;
	float tracks = lane_tracks(road_uv.x);
	// drying patches: elongated along the lane, soft edges, confined to the tyre-track bands
	// (lane gaps stay damp, so a patch never spans the whole road width)
	float dry_field = wn(vec2(s_m * 0.18 + 11.0, lat_m * 0.48 + 4.0)) * 0.62
		+ wn(vec2(s_m * 0.414 + 5.0, lat_m * 1.008 + 9.0)) * 0.38;
	float dry_cand = smoothstep(0.480, 0.600, dry_field);
	float drying = dry_cand * tracks * (1.0 - puddle);
	float damp = clamp(1.0 - puddle - drying, 0.0, 1.0);

	// hairline cracks (two scales, patchy coverage)
	float c1 = abs(wn(p * 0.62 + vec2(3.1, 7.2)) - 0.5);
	float c2 = abs(wn(p * 1.47 + vec2(-5.3, 2.7)) - 0.5);
	float c3 = abs(wn(p * 3.30 + vec2(1.9, -8.4)) - 0.5);
	float crack_mask = smoothstep(0.32, 0.64, wn(p * 0.18 + vec2(9.2, 4.4)));
	float crack = max(smoothstep(0.028, 0.0, c1), smoothstep(0.021, 0.0, c2) * 0.88);
	crack = max(crack, smoothstep(0.015, 0.0, c3) * 0.60) * crack_mask;

	// tar repair strips: long rope seams + occasional transverse patch seal
	float seam_wob = 0.072 + 0.055 * wn(vec2(s_m * 0.37, 4.2));
	float seam = 0.0;
	seam = max(seam, 1.0 - smoothstep(0.0, seam_wob, abs(lat_m - 3.35 + 0.10 * (wn(vec2(s_m * 0.55, 1.7)) - 0.5))));
	seam = max(seam, 1.0 - smoothstep(0.0, seam_wob, abs(lat_m - 7.15 + 0.10 * (wn(vec2(s_m * 0.43, 8.7)) - 0.5))));
	seam = max(seam, 1.0 - smoothstep(0.0, seam_wob * 0.85, abs(lat_m - 10.15 + 0.10 * (wn(vec2(s_m * 0.48, 5.1)) - 0.5))));
	seam *= smoothstep(0.36, 0.60, wn(vec2(s_m * 0.09, 2.1)));
	float tseg = floor(s_m / 29.0);
	float tf = abs(fract(s_m / 29.0 + 0.10 * (wn(vec2(lat_m * 0.35, tseg * 3.7)) - 0.5)) - 0.5);
	float trans = (1.0 - smoothstep(0.0, 0.0046, tf));
	trans *= smoothstep(0.30, 0.53, wn(vec2(lat_m * 0.55 + tseg * 11.3, 1.3)));
	float tar = clamp(max(seam, trans * 0.9), 0.0, 1.0);

	// oil stains: dark, glossy, irregular blobs
	float oil_field = wn(p * 0.75 + vec2(11.0, 4.0)) * 0.62 + wn(p * 2.1 + vec2(3.0, 8.0)) * 0.38;
	float oil = smoothstep(0.64, 0.79, oil_field) * smoothstep(0.30, 0.58, wn(p * 0.31 + vec2(5.0, 2.0)));
	float rGrit = wn(p * 5.5) * 0.6 + wn(p * 14.0) * 0.4;

	// albedo per level: damp film dark, puddles darkest, drying patches lighter matte grey;
	// aggregate grain, cracks, tar and oil remain visible underneath
	vec3 base = alb_src * albedo_tint;
	base *= 0.66 + 0.34 * ao_val;
	base *= 1.0 - 0.26 * tracks;
	base *= 1.0 - 0.82 * crack;
	base *= mix(1.0, 0.36, tar);
	base *= mix(1.0, 0.42, oil);
	base *= damp * 0.70 + puddle * 0.34 + drying * 0.95;
	base *= mix(1.0, 0.94, (1.0 - drying) * (0.55 + 0.45 * rGrit));
	ALBEDO = base;

	// roughness per level: damp wet film, drying matte, puddle near-mirror
	float damp_rough = clamp(0.28 + (rough_tex_val - 0.77) * 0.16, 0.20, 0.40);
	float dry_rough = clamp(0.82 + (rough_tex_val - 0.77) * 0.38, 0.68, 0.96);
	float rgh = damp * damp_rough + puddle * 0.042 + drying * dry_rough;
	rgh = mix(rgh, 0.32, oil * 0.78);
	rgh = mix(rgh, 0.30, tar * 0.65);
	rgh = mix(rgh, 0.60, crack * 0.25);
	ROUGHNESS = clamp(rgh, 0.04, 1.0);
	METALLIC = 0.0;
	SPECULAR = specular;

	// world-space normal: OpenGL normal map tangent x->world x, green y->world z
	vec3 plane = normalize(plane_n);
	vec3 bump = vec3(nt.x, 0.0, nt.y);
	vec3 dry_n = normalize(plane + bump * normal_strength);
	float normal_keep = clamp(damp * 0.38 + puddle * 0.05 + drying * 1.0, 0.0, 1.0);
	// rain rings: puddles only, hidden under the underpass and faded with distance
	float cam_dist = length(world_pos - cam_pos);
	float rip_fade = (1.0 - smoothstep(16.0, 38.0, cam_dist)) * ripple_on;
	vec2 ring_g = vec2(0.0);
	if (puddle > 0.02 && rip_fade > 0.01) {
		ring_g = rain_ring_grad(p, time_sec) * smoothstep(0.10, 0.85, puddle) * rip_fade;
	}
	vec3 n_world = normalize(mix(plane, dry_n, normal_keep) + vec3(ring_g.x, 0.0, ring_g.y) * 0.32);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	vec3 V = normalize(world_pos - cam_pos);
	float ndv = 1.0 - abs(dot(V, plane));
	float fres = 0.12 + 0.88 * pow(ndv, 4.0);
	// damp = baseline long soft streak; puddle = sharper brighter mirror; drying = 33% of damp
	float damp_strength = 0.38;
	float puddle_strength = 1.30;
	float dry_strength = damp_strength * 0.33;
	float streak_strength = damp * damp_strength + puddle * puddle_strength + drying * dry_strength;
	float refl_gain = 1.3 * fres * wetness * streak_strength;
	vec3 refl = vec3(0.0);
	// skip the reflection work entirely where the Fresnel/puddle gain is near zero
	if (planar_on > 0.5 && refl_gain > 0.04) {
		// slow, mostly vertical breathing so streaks stay straight instead of wriggling sideways
		vec2 rip = vec2(
			wn(p * 1.6 + vec2(time_sec * 0.07, 0.0)),
			wn(p * 1.9 + vec2(17.0, -time_sec * 0.05))) - 0.5;
		rip = rip * 0.034 + (vec2(
			wn(p * 4.2 + vec2(time_sec * 0.10, 3.0)),
			wn(p * 4.6 + vec2(5.3, time_sec * 0.09))) - 0.5) * 0.007;
		rip.x *= 0.22; // cut sideways ripple strongly so streaks stay straight
		// project the road point into the mirror view and blur vertically: damp = long soft streaks,
		// puddle = tighter mirror. (No ray march, so lights stay continuous streaks.)
		vec4 c0 = refl_vp * vec4(world_pos, 1.0);
		vec2 u0 = vec2(0.5);
		if (c0.w > 1e-5) {
			u0 = vec2(c0.x / c0.w * 0.5 + 0.5, 0.5 - c0.y / c0.w * 0.5);
		}
		// slight micro-ripple from the asphalt normal; mostly vertical and flattened in puddles so
		// the reflection does not wriggle or break into a dotted lattice
		vec2 n_rip = vec2(nt.x * 0.0030, nt.y * 0.0080) * (damp * 0.55 + puddle * 0.10 + drying * 1.0);
		u0 += rip * vec2(0.18, 0.32) + n_rip + ring_g * vec2(0.028, 0.036);
		float spread = mix(0.060, 0.014, puddle);
		// 65 dense taps over the long vertical spread: sub-pixel sampling in the half-res mirror
		// integrates the streak smoothly instead of leaving a dotted lattice of blur taps
		float ws = 0.0;
		for (int k = -32; k <= 32; k++) {
			float fk = float(k) / 32.0;
			float w = exp(-fk * fk * 2.4);
			vec2 u = clamp(u0 + vec2(0.0, fk * spread * 2.2), vec2(0.002), vec2(0.998));
			vec3 s = min(texture(refl_tex, u).rgb, vec3(8.0));
			if (!refl_linear) {
				s = pow(s, vec3(2.2));
			}
			refl += s * w;
			ws += w;
		}
		refl *= step(0.0, c0.w) / ws;
		// slightly richer neon colour in the wet mirror
		float lum = dot(refl, vec3(0.2126, 0.7152, 0.0722));
		refl = max(mix(vec3(lum), refl, 1.22), vec3(0.0));
	}
	EMISSION = refl * refl_gain;
}
