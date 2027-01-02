shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
// Fields in a few flat tones: broad patches, thinner mown bands and a sprinkle of dry spots near the camera.

#include "res://shaders/plains.gdshaderinc"

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying vec3 v_w;

void vertex() {
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = field_color(texture(noise_tex, field_uv_a(v_w.xz)).r, texture(noise_tex, field_uv_b(v_w.xz)).r);
	float near = 1.0 - smoothstep(30.0, 110.0, length(VERTEX));
	float spots = smoothstep(0.60, 0.64, texture(noise_tex, v_w.xz * 0.055).r);
	c *= 1.0 - 0.13 * spots * near;
	ALBEDO = c;
	ROUGHNESS = 1.0;
}
