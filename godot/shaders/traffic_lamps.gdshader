shader_type spatial;
render_mode cull_back;
// Traffic lamps + lit destination boards, one emissive surface per vehicle.
// Vertex colour rgb = linear lamp colour; alpha 0.25 marks an atlas art cell (destination board),
// UV2.x = emission gain baked per material (headlamp / tail lamp / amber / board).

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;

instance uniform float flash : instance_index(2) = 1.0; // headlights only; 0 and 1 belong to traffic_body
varying vec2 v_uv2;
varying vec3 v_p;

void vertex() {
	v_uv2 = UV2;
	v_p = VERTEX;
}

void fragment() {
	vec3 tex = vec3(1.0);
	if (COLOR.a > 0.12 && COLOR.a < 0.4) {
		tex = texture(atlas, UV).rgb;
	}
	vec3 c = COLOR.rgb * tex;
	if (COLOR.a > 0.4) {
		// moulded lens: fine vertical flutes crossed by a few steps
		c *= 0.62 + 0.38 * cos(v_p.x * 260.0) * cos(v_p.x * 260.0) + 0.22 * step(0.5, fract(v_p.y * 38.0));
	}
	ALBEDO = c * 0.06;
	EMISSION = c * max(v_uv2.x, 0.0) * (v_p.z > 0.0 ? flash : 1.0); // traffic faces +Z
	ROUGHNESS = 0.15;
	METALLIC = 0.0;
	SPECULAR = 0.5;
}
