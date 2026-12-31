shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
// Fields in a few flat tones: broad patches, thinner mown bands and a sprinkle of dry spots near the camera.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 grass : source_color = vec3(0.72, 0.64, 0.24);
uniform vec3 grass_dark : source_color = vec3(0.57, 0.56, 0.21);
uniform vec3 grass_gold : source_color = vec3(0.86, 0.71, 0.29);

varying vec3 v_w;

void vertex() {
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float n = texture(noise_tex, v_w.xz * 0.0011).r;
	float m = texture(noise_tex, v_w.xz * 0.0062 + 0.37).r;
	float f = n * 0.7 + m * 0.3;
	vec3 c = mix(grass_dark, grass, smoothstep(0.440, 0.452, f));
	c = mix(c, grass_gold, smoothstep(0.560, 0.572, f));
	float near = 1.0 - smoothstep(30.0, 110.0, length(VERTEX));
	float spots = smoothstep(0.60, 0.64, texture(noise_tex, v_w.xz * 0.055).r);
	c *= 1.0 - 0.13 * spots * near;
	ALBEDO = c;
	ROUGHNESS = 1.0;
}
