shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Concrete for pavements, medians, retaining walls and kerbs. The generated meshes carry no
// tangents, so the concrete set is projected in world space (triplanar) and the normal map is
// rebuilt in world space before moving it to view space. Kerbs reuse the same concrete base with
// worn black / yellow paint blocks along the route (ribbon UV.y = route_s * 0.02).

uniform sampler2D diff_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D ao_tex : filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 albedo_tint = vec3(0.55, 0.55, 0.58);
uniform float tile_size = 2.4;
uniform float base_roughness = 0.78;
uniform float normal_strength = 0.55;
uniform float ao_strength = 0.75;
uniform float desaturate = 0.65;
uniform float kerb_blocks = 0.0;
uniform vec3 kerb_yellow = vec3(0.26, 0.20, 0.07);
uniform vec3 kerb_black = vec3(0.024, 0.024, 0.028);

varying vec3 v_world;
varying vec3 v_world_n;
varying vec2 v_uv;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_uv = UV;
}

float ch(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(ch(i), ch(i + vec2(1.0, 0.0)), f.x),
		mix(ch(i + vec2(0.0, 1.0)), ch(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec3 n = normalize(v_world_n);
	// cull_disabled: walls seen from behind must flip their normal before triplanar bump,
	// otherwise pooled lights hit the back side as if it faced the lamp
	if (!FRONT_FACING) {
		n = -n;
	}
	vec3 bw = pow(abs(n), vec3(4.0));
	bw /= max(bw.x + bw.y + bw.z, 1e-4);
	vec2 uvx = v_world.zy / tile_size;
	vec2 uvy = v_world.xz / tile_size;
	vec2 uvz = v_world.xy / tile_size;

	vec3 d = texture(diff_tex, uvx).rgb * bw.x
		+ texture(diff_tex, uvy).rgb * bw.y
		+ texture(diff_tex, uvz).rgb * bw.z;
	float lum = dot(d, vec3(0.299, 0.587, 0.114));
	d = mix(d, vec3(lum), desaturate);
	float rough = texture(rough_tex, uvx).r * bw.x
		+ texture(rough_tex, uvy).r * bw.y
		+ texture(rough_tex, uvz).r * bw.z;
	float ao = texture(ao_tex, uvx).r * bw.x
		+ texture(ao_tex, uvy).r * bw.y
		+ texture(ao_tex, uvz).r * bw.z;

	// approximate world-space normal perturbation from the three projections
	vec3 nxm = texture(normal_tex, uvx).xyz * 2.0 - 1.0;
	vec3 nym = texture(normal_tex, uvy).xyz * 2.0 - 1.0;
	vec3 nzm = texture(normal_tex, uvz).xyz * 2.0 - 1.0;
	vec3 bump = vec3(
		nym.x * bw.y + nzm.x * bw.z,
		nxm.y * bw.x + nzm.y * bw.z,
		nxm.x * bw.x + nym.y * bw.y);
	vec3 nw = normalize(n + bump * normal_strength);

	// concrete is a warm beige in the source scan; pull it neutral/dark so it never floods
	// the night street with brown or flat grey
	vec3 base = d * albedo_tint * (1.0 - ao_strength + ao_strength * ao);
	float r = clamp(rough * 0.85 + 0.12, 0.25, 1.0) * mix(1.0, base_roughness, 0.55);

	if (kerb_blocks > 0.5) {
		float s_m = v_uv.y * 50.0;
		// regular 2 m yellow / 2 m black blocks along the kerb, anti-aliased at the joins
		float phase = s_m / 2.0;
		float block = floor(phase);
		float seg = fract(s_m / 4.0);
		float aa = clamp(fwidth(seg) * 1.5, 0.001, 0.25);
		float yellow = 1.0 - smoothstep(0.5 - aa, 0.5 + aa, seg);
		// light wear only: small chips near block joins and sparse scuffs
		float joint = min(seg, 0.5 - seg);
		float join_wear = 1.0 - smoothstep(0.0, 0.018, joint);
		float scuff = smoothstep(0.84, 0.94, vn(vec2(s_m * 6.5, v_uv.x * 7.0 + block * 3.1)));
		float concrete_show = clamp(join_wear * 0.28 + scuff * 0.22, 0.0, 0.38);
		vec3 paint = mix(kerb_black, kerb_yellow, yellow);
		vec3 paint_textured = paint * (0.88 + 0.16 * lum) * (1.0 - ao_strength + ao_strength * ao);
		base = mix(paint_textured, base, concrete_show);
		r = mix(0.66, r, concrete_show * 0.6);
	}

	ALBEDO = base;
	ROUGHNESS = r;
	METALLIC = 0.0;
	SPECULAR = 0.35;
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
}
