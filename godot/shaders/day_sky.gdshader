shader_type sky;
// Warm afternoon over open country: cream haze, flat two-tone clouds, a low sun and two rows of far
// hills. cloud_time is a global uniform for the same reason as in night_sky.gdshader.

global uniform float cloud_time;
uniform sampler2D cloud_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 zenith_color : source_color = vec3(0.40, 0.62, 0.72);
uniform vec3 horizon_color : source_color = vec3(0.95, 0.87, 0.70); // same colour as the fog
uniform vec3 cloud_color : source_color = vec3(0.98, 0.93, 0.82);
uniform vec3 cloud_shade : source_color = vec3(0.84, 0.72, 0.64);
uniform vec3 ground_color : source_color = vec3(0.50, 0.48, 0.24);
uniform vec3 sun_dir = vec3(0.4, 0.5, 0.7);

float ridge(float az, float seed) {
	// whole numbers of waves around the circle, so the row closes without a seam
	return 0.5 + 0.22 * sin(az * 5.0 + seed) + 0.16 * sin(az * 11.0 + seed * 2.3) + 0.08 * sin(az * 23.0 + seed * 4.1);
}

void sky() {
	float h = EYEDIR.y;
	vec3 col = mix(horizon_color, zenith_color, smoothstep(0.02, 0.55, h));
	if (AT_CUBEMAP_PASS) {
		COLOR = h > 0.0 ? col : mix(horizon_color * 0.8, ground_color, smoothstep(0.0, 0.25, -h));
	} else {
		if (h > 0.0) {
			vec2 uv = EYEDIR.xz / (h + 0.16);
			float n = texture(cloud_tex, uv * 0.075 + cloud_time * vec2(0.0011, 0.0005)).r;
			float n2 = texture(cloud_tex, uv * 0.21 + cloud_time * vec2(0.0016, 0.0009)).r;
			float d = n * 0.72 + n2 * 0.28;
			float show = smoothstep(0.03, 0.14, h);
			col = mix(col, cloud_shade, smoothstep(0.535, 0.550, d) * show * 0.55);
			col = mix(col, cloud_color, smoothstep(0.585, 0.600, d) * show);
			float m = dot(EYEDIR, sun_dir);
			col = mix(col, vec3(1.0, 0.95, 0.80), smoothstep(0.90, 1.0, m) * 0.45);
			col = mix(col, vec3(1.25, 1.18, 0.98), smoothstep(0.99840, 0.99865, m));
		}
		float az = atan(EYEDIR.z, EYEDIR.x);
		float far_top = 0.030 + 0.050 * ridge(az, 1.7);
		float near_top = 0.004 + 0.040 * ridge(az, 4.4);
		col = mix(col, vec3(0.50, 0.58, 0.60), smoothstep(0.0015, 0.0, h - far_top) * 0.75);
		col = mix(col, vec3(0.46, 0.50, 0.33), smoothstep(0.0015, 0.0, h - near_top) * 0.80);
		col = mix(col, horizon_color, smoothstep(0.03, -0.01, h) * 0.55);
		COLOR = col;
	}
}
