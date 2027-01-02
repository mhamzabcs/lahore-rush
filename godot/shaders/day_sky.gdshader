shader_type sky;
// Golden hour over open country: gold haze rising into teal, a small low sun, banks of puffy flat-toned
// clouds and three rows of mountains. cloud_time is a global uniform for the same reason as in
// night_sky.gdshader. Everything that goes round the horizon repeats a whole number of times, so the
// circle closes without a seam; textureLod because atan() jumps there and would pick a wrong mip level.

global uniform float cloud_time;
uniform sampler2D puff_tex : filter_linear, repeat_enable; // round bumps, bright in the middle
uniform vec3 zenith_color : source_color = vec3(0.30, 0.55, 0.68);
uniform vec3 middle_color : source_color = vec3(0.95, 0.77, 0.63);
uniform vec3 horizon_color : source_color = vec3(0.96, 0.85, 0.64); // same colour as the fog
uniform vec3 cloud_lit : source_color = vec3(1.0, 0.95, 0.83);
uniform vec3 cloud_color : source_color = vec3(0.97, 0.84, 0.74);
uniform vec3 cloud_shade : source_color = vec3(0.79, 0.66, 0.71);
uniform vec3 sun_color : source_color = vec3(1.0, 0.97, 0.84);
uniform vec3 glow_color : source_color = vec3(1.0, 0.86, 0.56);
uniform vec3 far_color : source_color = vec3(0.68, 0.64, 0.73);
uniform vec3 mid_color : source_color = vec3(0.55, 0.53, 0.64);
uniform vec3 foot_color : source_color = vec3(0.66, 0.61, 0.45);
uniform vec3 ground_color : source_color = vec3(0.50, 0.48, 0.24);
uniform vec3 sun_dir = vec3(0.4, 0.5, 0.7);

vec4 hash4(float n) {
	return fract(sin(vec4(n, n + 17.3, n + 41.9, n + 73.1)) * 43758.5453);
}

// One row of clouds, `count` places around the horizon. Above 0 inside a cloud. y: height in the cloud.
vec2 cloud_row(float az, float h, float count, float low, float span, float seed) {
	float x = az / TAU * count;
	float cell = floor(x);
	vec2 best = vec2(-9.0, 0.0);
	for (float i = -1.0; i <= 1.0; i++) {
		vec4 r = hash4(mod(cell + i, count) + seed);
		if (r.z < 0.22) {
			continue;
		}
		float wide = mix(0.34, 0.85, r.y);
		float dx = (x - (cell + i + 0.5 + (r.x - 0.5) * 0.7)) / wide;
		float dy = (h - low - span * r.w) / (wide * TAU / count * 0.42);
		float in_cloud = 1.0 - dx * dx - (dy > 0.0 ? dy * dy : dy * dy * 60.0);
		if (in_cloud > best.x) {
			best = vec2(in_cloud, dy);
		}
	}
	return best;
}

float puffs(float az, float h) {
	vec2 uv = vec2(az / TAU, h / TAU);
	return textureLod(puff_tex, uv * 5.0, 0.0).r * 0.8 + textureLod(puff_tex, uv * 13.0 + 0.3, 0.0).r * 0.2;
}

vec3 add_clouds(vec3 col, float az, float h, vec2 to_sun, float count, float low, float span, float seed, float haze, float clear) {
	vec2 row = cloud_row(az, h, count, low, span, seed);
	if (row.x < -1.0) {
		return col;
	}
	float n = puffs(az + seed, h);
	float d = row.x + (n - 0.62) * 1.5 - clear;
	// the side of every bump that faces the sun is lit
	float lit = (n - puffs(az + seed + to_sun.x * 0.022, h + to_sun.y * 0.022)) * 1.5 + row.y * 1.1;
	vec3 c = mix(cloud_shade, cloud_color, smoothstep(0.20, 0.25, lit));
	c = mix(c, cloud_lit, smoothstep(0.48, 0.53, lit));
	return mix(col, mix(c, horizon_color, haze), smoothstep(0.0, 0.035, d));
}

// 0..1, sharp summits; k: whole numbers of waves around the circle
float peaks(float az, vec3 k, float seed) {
	vec3 w = abs(fract(az / TAU * k + seed * vec3(1.0, 2.3, 4.1)) * 2.0 - 1.0);
	return dot(w, vec3(0.55, 0.30, 0.15));
}

float hills(float az, float seed) {
	return 0.5 + 0.25 * sin(az * 7.0 + seed) + 0.17 * sin(az * 16.0 + seed * 2.3) + 0.08 * sin(az * 31.0 + seed * 4.1);
}

void sky() {
	float h = EYEDIR.y;
	vec3 col = mix(horizon_color, middle_color, smoothstep(0.02, 0.17, h));
	col = mix(col, zenith_color, smoothstep(0.13, 0.42, h));
	if (AT_CUBEMAP_PASS) {
		COLOR = h > 0.0 ? col : mix(horizon_color * 0.8, ground_color, smoothstep(0.0, 0.25, -h));
	} else {
		float az = atan(EYEDIR.z, EYEDIR.x);
		float m = max(dot(EYEDIR, sun_dir), 0.0);
		col = mix(col, glow_color, 0.55 * pow(m, 14.0) + 0.35 * pow(m, 160.0));
		col = mix(col, sun_color, smoothstep(0.99945, 0.99953, m));
		if (h > 0.0 && h < 0.75) {
			vec2 to_sun = normalize(vec2(sin(atan(sun_dir.z, sun_dir.x) - az), 0.8));
			float clear = 1.6 * smoothstep(0.94, 0.995, m); // the clouds thin out in front of the sun
			col = add_clouds(col, az + cloud_time * 0.0006, h, to_sun, 15.0, 0.13, 0.05, 3.0, 0.45, clear);
			col = add_clouds(col, az + cloud_time * 0.0012, h, to_sun, 10.0, 0.24, 0.13, 11.0, 0.0, clear);
		}
		float top = 0.075 + 0.105 * peaks(az, vec3(9.0, 22.0, 51.0), 1.7);
		col = mix(col, mix(horizon_color, far_color, 0.55 + 0.45 * smoothstep(0.03, 0.15, h)), smoothstep(0.0012, 0.0, h - top));
		top = 0.050 + 0.085 * peaks(az, vec3(13.0, 31.0, 67.0), 4.4);
		col = mix(col, mix(horizon_color, mid_color, 0.45 + 0.55 * smoothstep(0.02, 0.11, h)), smoothstep(0.0012, 0.0, h - top));
		top = 0.030 + 0.045 * hills(az, 2.6);
		col = mix(col, foot_color, smoothstep(0.0012, 0.0, h - top));
		COLOR = mix(col, horizon_color, smoothstep(0.045, -0.01, h) * 0.6);
	}
}
