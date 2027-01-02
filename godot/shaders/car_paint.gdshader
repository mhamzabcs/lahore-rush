shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
// Race car paint (player and rivals): object-space triplanar overlays (the car mesh has no UVs), fine scratches,
// road grime, procedural water beads and metal flake, damage (primer + bare metal), a white
// racing number / side stripe by object-space projection, and a cheap neon rim tint.
// VERTEX / NORMAL here are in the car model's own space (+X forward, +Y up, +Z right), so the
// pattern stays fixed to the body while the car drives.

uniform sampler2D scratch_mask_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D scratch_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D imperf_mask_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D imperf_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 base_color : source_color = vec3(0.62, 0.025, 0.035);
uniform float metallic : hint_range(0.0, 1.0) = 0.42;
uniform float roughness : hint_range(0.0, 1.0) = 0.30;
uniform float clearcoat : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_roughness : hint_range(0.0, 1.0) = 0.08;

uniform float gain = 1.0; // darker paint under the night maps' strong lights
uniform float damage : hint_range(0.0, 1.0) = 0.0;

uniform float scratch_scale = 0.85;
uniform float imperf_scale = 0.72;
uniform float clean_scratch = 0.60;
uniform float scratch_normal_strength = 0.85;
uniform float imperf_normal_strength = 0.55;
uniform float grime_strength = 0.80;
uniform float bead_strength = 0.40;
uniform float bead_scale = 36.0;
uniform float flake_strength = 0.40;
uniform float flake_scale = 110.0;

uniform int number = 27; // two digits
uniform float stripe_on = 1.0;
uniform float rear_number_on = 1.0;
uniform float side_number_on = 1.0;
uniform vec3 livery_color : source_color = vec3(0.84, 0.83, 0.80);
uniform vec3 primer_color : source_color = vec3(0.52, 0.50, 0.46);
uniform vec3 bare_metal_color : source_color = vec3(0.68, 0.70, 0.72);
uniform vec3 grime_color : source_color = vec3(0.11, 0.11, 0.115);

uniform vec3 neon_rim_color : source_color = vec3(1.0, 0.28, 0.58);
uniform float neon_rim_side = 0.0; // -1 = car's left flank, +1 = car's right flank
uniform float neon_rim_strength = 0.0;
uniform float neon_rim_gain = 1.0;

varying vec3 v_obj_pos;
varying vec3 v_obj_n;
varying vec3 v_mv0;
varying vec3 v_mv1;
varying vec3 v_mv2;
varying float v_cam_dist;
varying vec3 v_view_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

vec2 hash22(vec2 p) {
	return vec2(hash21(p), hash21(p + vec2(17.31, 9.17)));
}

float seg_box(vec2 p, vec2 c, vec2 h) {
	vec2 d = abs(p - c) - h;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

// Sparse long gouges in a projected plane (metres): they only show up through damage.
float gouge_layer(vec2 uv, float seed) {
	vec2 q = vec2(uv.x * 1.1, uv.y * 3.2) + vec2(seed * 0.37, seed * 0.73);
	vec2 id = floor(q);
	vec2 f = fract(q) - 0.5;
	float h = hash21(id + vec2(seed, 3.1));
	float slope = (hash21(id + vec2(7.3, seed)) - 0.5) * 1.6;
	float line = abs(f.y - slope * f.x + (h - 0.5) * 0.22);
	float w = mix(0.018, 0.055, hash21(id + vec2(1.9, seed + 4.2)));
	float m = (1.0 - smoothstep(w * 0.45, w, line)) * (1.0 - smoothstep(0.26, 0.49, abs(f.x)));
	m *= step(0.55, hash21(id + vec2(seed + 8.8, 2.4)));
	return m * (0.55 + 0.45 * h);
}

const int SEGMENTS[10] = int[10](63, 6, 91, 79, 102, 109, 125, 7, 127, 111);

// seven-segment digit in a 0..0.62 x 0..1 cell
float digit(vec2 p, int d) {
	int m = SEGMENTS[d];
	float r = 1e3;
	if ((m & 1) != 0) r = min(r, seg_box(p, vec2(0.31, 0.915), vec2(0.225, 0.085)));
	if ((m & 2) != 0) r = min(r, seg_box(p, vec2(0.535, 0.710), vec2(0.085, 0.215)));
	if ((m & 4) != 0) r = min(r, seg_box(p, vec2(0.535, 0.290), vec2(0.085, 0.215)));
	if ((m & 8) != 0) r = min(r, seg_box(p, vec2(0.31, 0.085), vec2(0.225, 0.085)));
	if ((m & 16) != 0) r = min(r, seg_box(p, vec2(0.085, 0.290), vec2(0.085, 0.215)));
	if ((m & 32) != 0) r = min(r, seg_box(p, vec2(0.085, 0.710), vec2(0.085, 0.215)));
	if ((m & 64) != 0) r = min(r, seg_box(p, vec2(0.31, 0.500), vec2(0.225, 0.085)));
	return r;
}

// uv in metres relative to the centre of the two-digit number, height = digit height in metres.
float racing_number(vec2 uv, float height) {
	float half_w = height * 1.39 * 0.5;
	float inside = (1.0 - smoothstep(half_w - 0.004, half_w + 0.004, abs(uv.x)))
		* (1.0 - smoothstep(height * 0.5 - 0.004, height * 0.5 + 0.004, abs(uv.y)));
	vec2 q = uv / height + vec2(0.695, 0.5);
	vec2 pa = q;
	pa.x -= (pa.y - 0.5) * 0.09;
	vec2 pb = q - vec2(0.77, 0.0);
	pb.x -= (pb.y - 0.5) * 0.09;
	float d = min(digit(pa, number / 10), digit(pb, number % 10)) * height;
	float aa = max(fwidth(d) * 0.75, 0.0012);
	return (1.0 - smoothstep(-aa, aa, d)) * inside;
}

void vertex() {
	v_obj_pos = VERTEX;
	v_obj_n = normalize(NORMAL);
	v_mv0 = MODELVIEW_MATRIX[0].xyz;
	v_mv1 = MODELVIEW_MATRIX[1].xyz;
	v_mv2 = MODELVIEW_MATRIX[2].xyz;
	vec3 view_pos = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_view_pos = view_pos;
	v_cam_dist = length(view_pos);
}

void fragment() {
	vec3 p = v_obj_pos;
	vec3 n_obj = normalize(v_obj_n);
	if (!FRONT_FACING) {
		n_obj = -n_obj;
	}

	// ---- object-space triplanar weights and overlay samples
	vec3 aw = pow(abs(n_obj), vec3(4.0));
	aw /= max(aw.x + aw.y + aw.z, 1e-5);
	vec2 off_x = vec2(0.13, 0.57);
	vec2 off_y = vec2(0.41, 0.23);
	vec2 off_z = vec2(0.67, 0.81);

	vec2 suv_x = p.zy * scratch_scale + off_x;
	vec2 suv_y = p.xz * scratch_scale + off_y;
	vec2 suv_z = p.xy * scratch_scale + off_z;
	float scr_mask = texture(scratch_mask_tex, suv_x).r * aw.x
		+ texture(scratch_mask_tex, suv_y).r * aw.y
		+ texture(scratch_mask_tex, suv_z).r * aw.z;
	vec3 sn_x = texture(scratch_normal_tex, suv_x).xyz * 2.0 - 1.0;
	vec3 sn_y = texture(scratch_normal_tex, suv_y).xyz * 2.0 - 1.0;
	vec3 sn_z = texture(scratch_normal_tex, suv_z).xyz * 2.0 - 1.0;
	vec3 scr_n = vec3(0.0, sn_x.y, sn_x.x) * aw.x
		+ vec3(sn_y.x, 0.0, sn_y.y) * aw.y
		+ vec3(sn_z.x, sn_z.y, 0.0) * aw.z;

	vec2 iuv_x = p.zy * imperf_scale + off_y;
	vec2 iuv_y = p.xz * imperf_scale + off_z;
	vec2 iuv_z = p.xy * imperf_scale + off_x;
	float imp_mask = texture(imperf_mask_tex, iuv_x).r * aw.x
		+ texture(imperf_mask_tex, iuv_y).r * aw.y
		+ texture(imperf_mask_tex, iuv_z).r * aw.z;
	vec3 in_x = texture(imperf_normal_tex, iuv_x).xyz * 2.0 - 1.0;
	vec3 in_y = texture(imperf_normal_tex, iuv_y).xyz * 2.0 - 1.0;
	vec3 in_z = texture(imperf_normal_tex, iuv_z).xyz * 2.0 - 1.0;
	vec3 imp_n = vec3(0.0, in_x.y, in_x.x) * aw.x
		+ vec3(in_y.x, 0.0, in_y.y) * aw.y
		+ vec3(in_z.x, in_z.y, 0.0) * aw.z;

	// ---- base paint + livery (side stripe and racing number)
	vec3 albedo = base_color;
	float metal = metallic;
	float rough = roughness;
	float cc = clearcoat;
	float ccr = clearcoat_roughness;

	float side_mask = smoothstep(0.45, 0.75, abs(n_obj.z)) * smoothstep(0.78, 0.90, abs(p.z));
	float livery = 0.0;
	if (stripe_on > 0.5) {
		float aa_y = fwidth(p.y) * 0.75;
		float band = 1.0 - smoothstep(0.055 - aa_y, 0.055 + aa_y, abs(p.y - 0.405));
		float pin = 1.0 - smoothstep(0.012 - aa_y, 0.012 + aa_y, abs(p.y - 0.488));
		livery = max(livery, max(band, pin) * side_mask);
	}
	if (side_number_on > 0.5) {
		float sgn = n_obj.z >= 0.0 ? 1.0 : -1.0;
		vec2 nuv = vec2(sgn * (p.x + 0.02), p.y - 0.615);
		livery = max(livery, racing_number(nuv, 0.28) * side_mask);
	}
	if (rear_number_on > 0.5) {
		// The clean central recess panel is y 0.325..0.468, z -0.26..0.26; keep both digits
		// wholly inside it so they never cross the grille bars or the bumper seam.
		float rear_mask = smoothstep(0.35, 0.75, -n_obj.x) * (1.0 - smoothstep(-2.06, -1.86, p.x));
		rear_mask *= smoothstep(0.325, 0.331, p.y) * (1.0 - smoothstep(0.462, 0.468, p.y));
		rear_mask *= 1.0 - smoothstep(0.235, 0.255, abs(p.z));
		vec2 nuv = vec2(p.z / 1.28, p.y - 0.3965);
		livery = max(livery, racing_number(nuv, 0.128) * rear_mask);
	}
	albedo = mix(albedo, livery_color, livery);
	metal = mix(metal, 0.0, livery);
	rough = mix(rough, 0.38, livery);
	cc = max(cc, livery * 0.35);
	ccr = mix(ccr, 0.20, livery * 0.5);

	// ---- fine scratches (subtle when clean, stronger with damage)
	float fine = smoothstep(0.04, 0.32, scr_mask);
	float fine_amt = clamp(fine * clean_scratch * (0.70 + 0.75 * damage), 0.0, 1.0);
	rough += fine_amt * 0.22;
	cc *= 1.0 - fine_amt * 0.35;
	albedo = mix(albedo, albedo * 1.25 + vec3(0.055, 0.050, 0.046), fine_amt * 0.34);

	// ---- road grime: sills, behind wheels and around the arches, broken up by imperfections
	float sill = 1.0 - smoothstep(0.19, 0.50, p.y);
	float side_low = smoothstep(0.52, 0.82, abs(p.z));
	float low = 1.0 - smoothstep(0.26, 0.64, p.y);
	float dxf = 1.28 - p.x;
	float dxr = -1.22 - p.x;
	float behind_f = smoothstep(0.0, 0.16, dxf) * (1.0 - smoothstep(0.35, 0.85, dxf));
	float behind_r = smoothstep(-0.05, 0.12, dxr) * (1.0 - smoothstep(0.30, 0.85, dxr));
	float wheel_grime = side_low * low * (behind_f * 0.85 + behind_r * 1.0);
	float arch_f = exp(-pow((p.x - 1.28) / 0.26, 2.0));
	float arch_r = exp(-pow((p.x + 1.22) / 0.26, 2.0));
	float arch_low = (arch_f + arch_r) * low * smoothstep(0.25, 0.65, abs(n_obj.z));
	float grime_field = clamp(sill * 0.85 + wheel_grime * 0.95 + arch_low * 0.35, 0.0, 1.0);
	float grime = clamp(grime_field * (0.45 + 0.75 * imp_mask) * grime_strength, 0.0, 1.0);
	albedo = mix(albedo, grime_color, grime * 0.78);
	rough = mix(rough, 0.82, grime * 0.85);
	metal = mix(metal, 0.0, grime * 0.70);
	cc = mix(cc, 0.0, grime * 0.85);

	// ---- damage: matte scuffs, primer and bare metal along the deepest scratches + gouges
	float scr_norm = clamp(scr_mask / 0.42, 0.0, 1.0);
	float deep_src = scr_norm * (0.25 + 1.65 * damage);
	float gouge = gouge_layer(p.zy, 2.0) * aw.x + gouge_layer(p.xz, 3.0) * aw.y + gouge_layer(p.xy, 1.0) * aw.z;
	float gouge_dmg = gouge * smoothstep(0.08, 0.50, damage);
	float primer = max(smoothstep(0.42, 0.72, deep_src), smoothstep(0.30, 0.58, gouge_dmg));
	float bare = max(smoothstep(0.88, 1.15, deep_src) * smoothstep(0.45, 0.95, damage),
		smoothstep(0.65, 0.92, gouge_dmg) * smoothstep(0.50, 0.95, damage));
	float scuff = smoothstep(0.42, 0.85, imp_mask) * smoothstep(0.15, 0.90, damage);
	float wear = clamp(max(primer, scuff * 0.45), 0.0, 1.0);
	albedo = mix(albedo, primer_color, wear * 0.85);
	rough = mix(rough, 0.74, wear);
	metal = mix(metal, 0.04, wear);
	cc = mix(cc, 0.0, wear * 0.95);
	albedo = mix(albedo, bare_metal_color, bare);
	rough = mix(rough, 0.34, bare);
	metal = mix(metal, 1.0, bare);
	cc = mix(cc, 0.0, bare);
	ccr += fine_amt * 0.25 + wear * 0.45 + grime * 0.35;

	// ---- water beads on upward faces (procedural domes, fade with distance and pixel size)
	vec2 bq = p.xz * bead_scale;
	vec2 bi = floor(bq);
	vec2 bf = fract(bq) - 0.5;
	float bh1 = hash21(bi + vec2(11.3, 4.7));
	vec2 bcen = (hash22(bi + vec2(3.1, 8.4)) - 0.5) * 0.55;
	float brad = mix(0.17, 0.37, hash21(bi + vec2(19.1, 2.3)));
	vec2 bd = bf - bcen;
	float br2 = dot(bd, bd) / (brad * brad);
	float present = step(0.42, bh1);
	float br2c = clamp(br2, 0.0, 1.0);
	vec2 bgrad = -4.0 * bd * (1.0 - br2c) / (brad * brad) * present;
	float cam_fade = 1.0 - smoothstep(3.5, 8.0, v_cam_dist);
	float b_aa = 1.0 - smoothstep(0.30, 0.85, max(fwidth(bq).x, fwidth(bq).y));
	float upward = smoothstep(0.55, 0.86, n_obj.y);
	float bead_vis = upward * cam_fade * b_aa;
	float bead_amt = present * smoothstep(1.0, 0.72, br2) * bead_vis;
	rough = mix(rough, rough * 0.65, bead_amt * 0.60 * step(0.001, bead_strength)); // none on a dry day

	// ---- fine metal flake, only close up and only while pixels can resolve it
	vec2 fx = p.zy * flake_scale;
	vec2 fy = p.xz * flake_scale;
	vec2 fz = p.xy * flake_scale;
	float fl_x = step(0.88, hash21(floor(fx))) * ((hash21(floor(fx)) - 0.88) / 0.12);
	float fl_y = step(0.88, hash21(floor(fy))) * ((hash21(floor(fy)) - 0.88) / 0.12);
	float fl_z = step(0.88, hash21(floor(fz))) * ((hash21(floor(fz)) - 0.88) / 0.12);
	fl_x *= 1.0 - smoothstep(0.30, 0.85, max(fwidth(fx).x, fwidth(fx).y));
	fl_y *= 1.0 - smoothstep(0.30, 0.85, max(fwidth(fy).x, fwidth(fy).y));
	fl_z *= 1.0 - smoothstep(0.30, 0.85, max(fwidth(fz).x, fwidth(fz).y));
	float flake = (fl_x * aw.x + fl_y * aw.y + fl_z * aw.z);
	flake *= (1.0 - smoothstep(2.4, 5.5, v_cam_dist)) * flake_strength;
	rough = max(0.05, rough - flake * 0.10);
	metal = clamp(metal + flake * 0.08, 0.0, 1.0);
	albedo += vec3(0.06, 0.035, 0.03) * flake;

	// ---- normals: object-space perturbations written back in view space
	vec3 bump_obj = vec3(0.0);
	float scr_n_w = smoothstep(0.01, 0.06, scr_mask) * (0.35 + 0.9 * damage) * scratch_normal_strength;
	bump_obj += scr_n * scr_n_w;
	bump_obj += imp_n * grime * imperf_normal_strength;
	bump_obj += vec3(-bgrad.x, 0.0, -bgrad.y) * (bead_amt * bead_strength * 0.055);
	vec3 n_final = normalize(n_obj + bump_obj);
	vec3 n_view = normalize(v_mv0 * n_final.x + v_mv1 * n_final.y + v_mv2 * n_final.z);
	NORMAL = n_view;

	// ---- cheap neon rim on the flank facing a nearby neon building (no extra lights)
	float ndv = clamp(dot(n_view, normalize(-v_view_pos)), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 4.0);
	float side_w = neon_rim_side > 0.0 ? smoothstep(0.05, 0.65, n_obj.z) : smoothstep(0.05, 0.65, -n_obj.z);
	float rim_w = abs(neon_rim_side) * fres * side_w * neon_rim_strength * neon_rim_gain;
	EMISSION = neon_rim_color * rim_w * 0.08;

	// baked shade in gaps and openings, tinted instead of grey so the paint stays lively
	float open = clamp(COLOR.r * 1.25, 0.0, 1.0);
	albedo *= mix(vec3(0.30, 0.24, 0.34), vec3(1.0), open) * gain;
	cc *= open;
	SPECULAR = 0.5 * open * open; // no sky shine inside the openings
	ALBEDO = clamp(albedo, vec3(0.0), vec3(1.0));
	METALLIC = clamp(metal, 0.0, 1.0);
	ROUGHNESS = clamp(rough, 0.04, 1.0);
	CLEARCOAT = clamp(cc, 0.0, 1.0);
	CLEARCOAT_ROUGHNESS = clamp(ccr, 0.03, 1.0);
}
