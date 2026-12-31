shader_type spatial;
render_mode cull_back, specular_schlick_ggx;
// Traffic body + painted panels, one surface per vehicle. Shared 2048 traffic art atlas.
// Vertex colour: rgb = linear base colour (or white where a TRAFFIC_DEFS variant supplies it),
// alpha = paint role: 1 primary variant colour, 0.5 secondary variant colour, 0.25 art cell
// (sample atlas UV), 0 fixed colour. UV2 = (roughness, metallic).

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 color1 = vec3(0.3, 0.03, 0.02);
uniform vec3 color2 = vec3(0.6, 0.2, 0.02);
uniform float dirt_amount = 1.0; // 0 on daylight maps: flat, clean paint
instance uniform float wheel_dist = 0.0;
instance uniform int plate = 0; // row in plates.png
uniform sampler2D plates : source_color, filter_linear_mipmap_anisotropic, repeat_disable;

varying vec2 v_uv2;
varying vec3 v_p;
varying vec3 v_on;

float hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1130, 0.1370));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash3(i), hash3(i + vec3(1, 0, 0)), f.x), mix(hash3(i + vec3(0, 1, 0)), hash3(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash3(i + vec3(0, 0, 1)), hash3(i + vec3(1, 0, 1)), f.x), mix(hash3(i + vec3(0, 1, 1)), hash3(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void vertex() {
	v_uv2 = UV2;
	v_p = VERTEX;
	v_on = NORMAL;
	// baked wheels: role 0.10, UV = ((axle_z + 10) / 20, wheel_radius)
	if (COLOR.a > 0.09 && COLOR.a < 0.11) {
		float wz = (UV.x - 0.5) / 0.05;
		float wr = max(UV.y, 0.05);
		float ang = wheel_dist / wr;
		vec2 d = VERTEX.yz - vec2(wr, wz);
		float cs = cos(ang);
		float sn = sin(ang);
		VERTEX.yz = vec2(wr, wz) + vec2(d.x * cs - d.y * sn, d.x * sn + d.y * cs);
		NORMAL.yz = vec2(NORMAL.y * cs - NORMAL.z * sn, NORMAL.y * sn + NORMAL.z * cs);
	}
}

void fragment() {
	vec3 base;
	if (COLOR.a > 0.75) {
		base = color1;
	} else if (COLOR.a > 0.35) {
		base = color2;
	} else if (COLOR.a > 0.12) {
		base = texture(atlas, UV).rgb;
		// the two plate cells of the atlas are replaced by this vehicle's own plate
		vec2 q = (UV * 2048.0 - vec2(1536.0, 136.0)) / vec2(512.0, 80.0);
		if (q.x > 0.0 && q.x < 1.0 && q.y > 0.0 && q.y < 1.0) {
			base = texture(plates, vec2(q.x, (float(plate) + q.y) / 8.0)).rgb;
		}
	} else {
		base = COLOR.rgb;
	}
	ALBEDO = base;
	ROUGHNESS = clamp(v_uv2.x, 0.04, 1.0);
	METALLIC = clamp(v_uv2.y, 0.0, 1.0);
	SPECULAR = 0.32;
	if (COLOR.a > 0.35 && COLOR.a < 0.75) {
		ROUGHNESS = max(ROUGHNESS, 0.88);
		METALLIC = 0.0;
		SPECULAR = 0.12;
	}
	// wheels keep their own dull finish
	if (COLOR.a < 0.09 || COLOR.a > 0.11) {
		float n = noise3(v_p * 3.1) * 0.65 + noise3(v_p * 11.0) * 0.35;
		// road spray up to knee height, thin rain streaks below the roof line, dust in between
		float low = 1.0 - smoothstep(0.22, 0.95, v_p.y + (n - 0.5) * 0.5);
		float streak = smoothstep(0.62, 0.90, noise3(vec3(v_p.x * 16.0, v_p.y * 0.8, v_p.z * 16.0))) * (1.0 - abs(v_on.y));
		float dirt = clamp(low * 0.72 + streak * 0.22 + n * 0.10, 0.0, 0.85) * dirt_amount;
		ALBEDO = mix(ALBEDO, vec3(0.062, 0.055, 0.048), dirt);
		ROUGHNESS = mix(ROUGHNESS, 0.86, dirt);
		METALLIC *= 1.0 - dirt;
		// wet lacquer over paint and painted panels
		if (COLOR.a > 0.75 || (COLOR.a > 0.12 && COLOR.a < 0.35)) {
			float art = 1.0 - step(0.35, COLOR.a); // hand-painted panels: satin, or headlights flare on them
			CLEARCOAT = mix(0.85, 0.22, art) * (1.0 - dirt);
			CLEARCOAT_ROUGHNESS = mix(0.10, 0.45, art) + 0.35 * dirt;
			ROUGHNESS = max(ROUGHNESS, art * 0.62);
		}
	}
}
