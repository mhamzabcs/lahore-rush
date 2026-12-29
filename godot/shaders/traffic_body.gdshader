shader_type spatial;
render_mode cull_back;
// Traffic body + painted panels, one surface per vehicle. Shared 2048 traffic art atlas.
// Vertex colour: rgb = linear base colour (or white where a TRAFFIC_DEFS variant supplies it),
// alpha = paint role: 1 primary variant colour, 0.5 secondary variant colour, 0.25 art cell
// (sample atlas UV), 0 fixed colour. UV2 = (roughness, metallic).

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 color1 = vec3(0.3, 0.03, 0.02);
uniform vec3 color2 = vec3(0.6, 0.2, 0.02);
instance uniform float wheel_dist = 0.0;

varying vec2 v_uv2;

void vertex() {
	v_uv2 = UV2;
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
}
