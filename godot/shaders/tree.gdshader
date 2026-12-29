shader_type spatial;
render_mode unshaded, cull_disabled;
// Shared street-tree material: one atlas for bark and leaf clusters, alpha scissor only (no
// blending). Vertex colour: r = sway weight, g = 1 leaf / 0 bark, b = per-card variation,
// a = 1 near / 0 far (dither LOD crossfade). Per-instance custom data: rgb = nearest neon
// building tint, a = tint strength. Near/far crossfade is a screen-space dither discard so it
// stays alpha-scissor and works in the Compatibility renderer; the wet-road mirror camera
// (visible-layer flag 4 absent) skips the crossfade and draws the far cards it is given.

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float alpha_cut = 0.34;
uniform float albedo_gain = 1.25;
uniform float fill_strength = 0.62;
uniform vec3 fill_color : source_color = vec3(0.34, 0.42, 0.66);
uniform float warm_fill_strength = 0.42;
uniform vec3 warm_fill_color : source_color = vec3(1.0, 0.74, 0.46);
uniform float backlight_strength = 0.30;
uniform float neon_strength = 0.52;
uniform float wind_strength = 0.10;
uniform float fade_near = 52.0;
uniform float fade_far = 68.0;

varying vec3 v_world;
varying vec3 v_normal_w;
varying vec4 v_custom;
varying float v_leaf;
varying float v_variation;
varying float v_near;

float bayer4(vec2 p) {
	// standard 4x4 ordered-dither matrix, 0..~1
	ivec2 q = ivec2(mod(p, 4.0));
	int idx = q.x + q.y * 4;
	float m[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
	return (m[idx] + 0.5) / 16.0;
}

// warm light of the nearest street lamps, per vertex: a soft cone under each head
uniform vec3 lamp_pos[10];
varying vec3 v_lamp;

vec3 lamp_light(vec3 p, vec3 n, vec3 cam) {
	float sum = 0.0;
	for (int i = 0; i < 10; i++) {
		vec3 to = lamp_pos[i] - p;
		float d2 = dot(to, to);
		if (d2 < 260.0) {
			vec3 l = to * inversesqrt(d2 + 0.01);
			sum += smoothstep(0.30, 0.85, l.y) * (0.35 + 0.65 * max(dot(n, l), 0.0)) * (1.0 - d2 / 260.0);
		}
	}
	return vec3(1.0, 0.66, 0.36) * sum * (1.0 - smoothstep(34.0, 58.0, distance(p, cam)));
}

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	v_leaf = COLOR.g;
	v_variation = COLOR.b;
	v_near = COLOR.a;
	float sw = COLOR.r * COLOR.r;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float ph = origin.x * 0.21 + origin.z * 0.17;
	float t = TIME;
	float w1 = sin(t * 1.15 + ph) * 0.62 + sin(t * 1.95 + ph * 1.7 + 1.3) * 0.38;
	float w2 = sin(t * 1.38 + ph * 1.3 + 2.1) * 0.58 + sin(t * 2.25 + ph * 0.7) * 0.42;
	float amp = wind_strength * sw * (0.45 + 0.55 * COLOR.g);
	VERTEX.x += w1 * amp;
	VERTEX.z += w2 * amp;
	VERTEX.y += 0.12 * amp * w2;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 nw = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
	v_normal_w = normalize(nw);
	v_lamp = lamp_light(v_world, v_normal_w, CAMERA_POSITION_WORLD);
}

void fragment() {
	float leaf = v_leaf;
	// dither LOD crossfade on the main camera; mirror pass keeps the far version at all distances
	bool mirror_pass = (CAMERA_VISIBLE_LAYERS & 4u) == 0u;
	if (!mirror_pass) {
		float d = length(v_world - CAMERA_POSITION_WORLD);
		float t = smoothstep(fade_near, fade_far, d);
		float keep = mix(1.0 - t, t, 1.0 - v_near);
		if (keep <= 0.002) {
			discard;
		}
		if (keep < 0.998) {
			float threshold = bayer4(FRAGCOORD.xy);
			// near survives threshold <= 1-t; far uses the inverted threshold so the two
			// LOD patterns are exact complements (threshold >= 1-t) and never both vanish
			if (v_near < 0.5) {
				threshold = 1.0 - threshold;
			}
			if (threshold > keep) {
				discard;
			}
		}
	}
	vec4 tex = texture(atlas, UV);
	if (tex.a < alpha_cut) {
		discard; // early out: skip shading on the transparent part of every leaf card
	}
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	vec3 base = tex.rgb;
	base *= mix(1.0, 0.86 + 0.28 * v_variation, leaf);
	vec3 wn = normalize(v_normal_w);
	if (!FRONT_FACING) {
		wn = -wn;
	}
	float up = clamp(wn.y * 0.5 + 0.5, 0.0, 1.0);
	vec3 neon = v_custom.rgb * v_custom.a;
	vec3 bg = base * albedo_gain;
	// Unshaded custom night lighting: the outward clump normals still shade every leaf softly.
	// Keeps the cost to one colour expression (no per-pixel light loop) so dense canopies stay
	// inside the frame budget, and values stay well below HDR bloom.
	vec3 fill = fill_color * bg * fill_strength * (0.50 + 0.50 * up) * (0.45 + 0.55 * leaf);
	vec3 warm = warm_fill_color * bg * warm_fill_strength * (1.0 - 0.55 * up) * (0.35 + 0.65 * leaf);
	vec3 key = vec3(0.48, 0.52, 0.64) * bg * 0.42 * (0.30 + 0.70 * up) * (0.40 + 0.60 * leaf);
	vec3 neon_add = neon * bg * neon_strength * (0.35 + 0.55 * leaf) * (0.50 + 0.50 * up);
	ALBEDO = fill + warm + key + neon_add + bg * v_lamp * 1.1;
}
