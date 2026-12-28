shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;
// Damp asphalt (web damp_ in src/10_world.js): the same dark road texture plus a wet film, darker puddles
// and a soft projective mirror of the city rendered by the mirrored camera (city_world.gd).

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 albedo_tint = vec3(0.37, 0.43, 0.53);
uniform float metallic : hint_range(0.0, 1.0) = 0.32;
uniform float specular : hint_range(0.0, 1.0) = 0.72;
uniform float wetness : hint_range(0.0, 1.0) = 0.75;

uniform sampler2D refl_tex : filter_linear, repeat_disable;
uniform bool refl_linear = true;
uniform mat4 refl_vp;
uniform vec3 plane_p = vec3(0.0, 0.0, 0.0);
uniform vec3 plane_n = vec3(0.0, 1.0, 0.0);
uniform vec3 cam_pos = vec3(0.0, 0.0, 0.0);
uniform float planar_on : hint_range(0.0, 1.0) = 0.0;
uniform float time_sec = 0.0;

varying vec3 world_pos;

float wh(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float wn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(wh(i), wh(i + vec2(1.0, 0.0)), f.x), mix(wh(i + vec2(0.0, 1.0)), wh(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// ribbon UVs are (0..1 across, s*0.02 along); the old StandardMaterial scale was (4, 1)
	vec2 ruv = vec2(UV.x * 4.0, UV.y);
	vec3 base = texture(albedo_tex, ruv).rgb * albedo_tint;
	float dry = texture(rough_tex, ruv).r;

	float rBig = wn(world_pos.xz * 0.35) * 0.6 + wn(world_pos.xz * 1.7) * 0.4;
	float rGrit = wn(world_pos.xz * 5.5) * 0.6 + wn(world_pos.xz * 14.0) * 0.4;
	float puddle = smoothstep(0.38, 0.8, wn(world_pos.xz * 0.16) * 0.7 + wn(world_pos.xz * 0.62) * 0.3);
	float film = wetness * (0.45 + 0.55 * puddle);

	ALBEDO = base * mix(1.0, 0.88, film * (0.55 + 0.45 * rGrit));
	ROUGHNESS = clamp(mix(dry * 0.9 + 0.07, 0.14, film * (0.45 + 0.55 * puddle)), 0.05, 1.0);
	METALLIC = metallic;
	SPECULAR = specular;

	vec3 V = normalize(world_pos - cam_pos);
	float ndv = 1.0 - abs(dot(V, plane_n));
	float fres = 0.12 + 0.88 * pow(ndv, 4.0);
	float refl_gain = 1.3 * fres * wetness * (0.28 + 0.95 * puddle);
	vec3 refl = vec3(0.0);
	if (planar_on > 0.5) {
		vec2 rip = vec2(wn(world_pos.xz * 2.3 + vec2(time_sec * 0.35, 0.0)), wn(world_pos.xz * 2.7 + vec2(17.0, -time_sec * 0.3))) - 0.5;
		rip = rip * 0.045 + (vec2(wn(world_pos.xz * 5.0), wn(world_pos.xz * 5.0 + 5.3)) - 0.5) * 0.012;
		// project the road point into the mirror view and blur vertically: damp = long streaks,
		// puddle = sharp mirror. (No ray march, so lights stay continuous streaks.)
		vec4 c0 = refl_vp * vec4(world_pos, 1.0);
		vec2 u0 = vec2(0.5);
		if (c0.w > 1e-5) {
			u0 = vec2(c0.x / c0.w * 0.5 + 0.5, 0.5 - c0.y / c0.w * 0.5);
		}
		u0 += rip * vec2(0.35, 0.5);
		float spread = mix(0.030, 0.008, puddle);
		float ws = 0.0;
		for (int k = -6; k <= 6; k++) {
			float fk = float(k) / 6.0;
			float w = exp(-fk * fk * 2.5);
			vec2 u = clamp(u0 + vec2(0.0, fk * spread * 2.2), vec2(0.002), vec2(0.998));
			vec3 s = min(texture(refl_tex, u).rgb, vec3(8.0));
			if (!refl_linear) {
				s = pow(s, vec3(2.2));
			}
			refl += s * w;
			ws += w;
		}
		refl *= step(0.0, c0.w) / ws;
	}
	EMISSION = refl * refl_gain;
}
