shader_type spatial;
render_mode cull_back;
// Traffic lamps + lit destination boards, one emissive surface per vehicle.
// Vertex colour rgb = linear lamp colour; alpha 0.25 marks an atlas art cell (destination board),
// UV2.x = emission gain baked per material (headlamp / tail lamp / amber / board).

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;

varying vec2 v_uv2;

void vertex() {
	v_uv2 = UV2;
}

void fragment() {
	vec3 tex = vec3(1.0);
	if (COLOR.a > 0.12 && COLOR.a < 0.4) {
		tex = texture(atlas, UV).rgb;
	}
	vec3 c = COLOR.rgb * tex;
	ALBEDO = c * 0.06;
	EMISSION = c * max(v_uv2.x, 0.0);
	ROUGHNESS = 0.45;
	METALLIC = 0.0;
	SPECULAR = 0.12;
}
