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

uniform sampler2D refl_tex : source_color, filter_linear, repeat_disable;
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
		vec3 R = normalize(reflect(V, plane_n) + vec3(rip.x, 0.0, rip.y));
		float jit = fract(wn(world_pos.xz * 1.1) * 7.0 + rBig * 5.0 + wn(world_pos.xz * 2.6) * 1.2);
		float t = 1.1 + 1.3 * jit;
		float w = 1.0;
		for (int k = 0; k < 9; k++) {
			vec3 Q = world_pos + R * t;
			vec4 clip = refl_vp * vec4(Q, 1.0);
			vec2 u = vec2(clip.x / clip.w * 0.5 + 0.5, 0.5 - clip.y / clip.w * 0.5);
			vec2 e = smoothstep(vec2(0.0), vec2(0.06), u) * smoothstep(vec2(0.0), vec2(0.06), vec2(1.0) - u);
			float inside = step(0.0, clip.w);
			vec3 s = min(texture(refl_tex, u).rgb, vec3(2.2));
			refl += s * (e.x * e.y * w * inside);
			t *= 1.5;
			w *= 0.86;
		}
		refl *= 0.165;
	}
	EMISSION = refl * refl_gain;
}
