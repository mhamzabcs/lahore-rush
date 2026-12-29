shader_type sky;
// Monsoon night over the city: low cloud lit from below by the streets, a faint moon behind it,
// a hazy far skyline and now and then lightning inside the cloud. The clouds only modulate one
// gradient(h), which facade.gdshader repeats for its distance haze, so far buildings always melt
// into the sky behind them. cloud_time / cloud_flash are global uniforms on purpose: TIME or a
// changing material parameter would rebuild the reflection cubemap every frame.

global uniform float cloud_time;
global uniform float cloud_flash;
uniform sampler2D panorama : source_color, filter_linear_mipmap;
uniform sampler2D cloud_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 zenith_color = vec3(0.034, 0.030, 0.046);
uniform vec3 horizon_color = vec3(0.105, 0.066, 0.058);
uniform vec3 glow_color = vec3(0.36, 0.205, 0.130); // same colour as the depth fog
uniform float glow_height = 0.30;
uniform vec3 moon_dir = vec3(0.4, 0.72, -0.57);
uniform vec3 flash_dir = vec3(-0.6, 0.25, -0.76);

float hash1(float n) {
	return fract(sin(n * 127.1) * 43758.5453);
}

vec3 gradient(float h) {
	if (h >= 0.0) {
		float t = pow(clamp(h / 0.42, 0.0, 1.0), 0.70);
		float glow = pow(clamp(1.0 - h / glow_height, 0.0, 1.0), 2.4);
		return mix(mix(horizon_color, zenith_color, t), glow_color, glow * 0.97);
	}
	float glow = pow(clamp(1.0 + h / 0.10, 0.0, 1.0), 2.0);
	return mix(mix(horizon_color, zenith_color * 0.35, clamp(-h * 5.0, 0.0, 1.0)), glow_color, glow * 0.85);
}

// one row of far buildings: x = cover 0..1, y = lit window 0..1
vec2 skyline(float az, float h, float cells, float tall, float seed) {
	float x = az * cells;
	float id = floor(x);
	float f = fract(x);
	float top = tall * (0.25 + 0.75 * pow(hash1(id + seed), 1.8));
	float gap = step(0.04, f) * step(f, 0.80 + 0.2 * hash1(id + seed * 2.0));
	float cover = gap * smoothstep(0.0012, -0.0012, h - top);
	vec2 w = vec2(f * 7.0, h * 420.0);
	float lit = step(0.93, hash1(dot(floor(w), vec2(3.7, 11.3)) + id * 5.1 + seed));
	lit *= step(0.25, fract(w.x)) * step(0.35, fract(w.y)) * step(0.004, h);
	return vec2(cover, cover * lit);
}

// the web renderer shows dark tones much darker; lift them so both nights look alike
vec3 finish(vec3 c) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	return pow(max(c, vec3(0.0)), vec3(0.60)) * 1.05;
#else
	return max(c, vec3(0.0));
#endif
}

void sky() {
	float h = EYEDIR.y;
	if (AT_CUBEMAP_PASS) {
		// ambient light and glossy reflections: cool cloud above, warm streets from the sides and
		// the wet road below, plus a blurred hint of the neon street
		vec2 uv = vec2(atan(EYEDIR.z, EYEDIR.x) / TAU + 0.5, acos(clamp(h, -1.0, 1.0)) / PI);
		vec3 p = textureLod(panorama, uv, 4.5).rgb;
		vec3 accent = p - vec3(dot(p, vec3(0.2126, 0.7152, 0.0722)));
		vec3 up = vec3(0.165, 0.185, 0.290);
		vec3 side = vec3(0.250, 0.165, 0.130);
		vec3 down = vec3(0.085, 0.058, 0.055);
		vec3 c = h > 0.0 ? mix(side, up, smoothstep(0.05, 0.65, h)) : mix(side, down, smoothstep(0.0, 0.5, -h));
		COLOR = finish(c + accent * 0.35);
	} else {
		vec3 col = gradient(h);
		if (h > 0.0) {
			// cloud deck: a flat plane that bends down to the horizon
			vec2 uv = EYEDIR.xz / (h + 0.13);
			float n1 = texture(cloud_tex, uv * 0.085 + cloud_time * vec2(0.0011, 0.0005)).r;
			float n2 = texture(cloud_tex, uv * 0.230 + cloud_time * vec2(0.0019, 0.0012) + n1 * 0.10).r;
			float d = n1 * 0.66 + n2 * 0.34;
			float body = smoothstep(0.24, 0.62, d);
			float shape = smoothstep(0.015, 0.16, h); // calm at the horizon, where the haze takes over
			vec3 tint = mix(vec3(0.42, 0.50, 0.74), vec3(1.72, 1.50, 1.34), body);
			col *= mix(vec3(1.0), tint, shape);
			// moon behind the cloud: only a cool bloom that the thin places let through
			float m = max(dot(EYEDIR, moon_dir), 0.0);
			col += vec3(0.115, 0.135, 0.190) * (pow(m, 90.0) * 0.85 + pow(m, 14.0) * 0.22) * (1.25 - body);
			float fl = pow(max(dot(normalize(EYEDIR + vec3(n2 - 0.5) * 0.5), flash_dir), 0.0), 7.0);
			col += vec3(0.13, 0.15, 0.22) * cloud_flash * fl * (0.35 + body) * shape;
		}
		if (h < 0.10 && h > -0.05) {
			float az = atan(EYEDIR.z, EYEDIR.x) / TAU + 0.5;
			vec2 back = skyline(az, h, 170.0, 0.085, 3.0);
			vec2 front = skyline(az, h, 96.0, 0.050, 41.0);
			col = mix(col, gradient(max(h, 0.0)) * 0.74, back.x);
			col = mix(col, gradient(max(h, 0.0)) * 0.52, front.x);
			col += vec3(0.50, 0.33, 0.17) * (back.y * 0.35 + front.y * 0.8);
		}
		// break up 8-bit banding in the dark gradients
		col += (fract(sin(dot(FRAGCOORD.xy, vec2(12.9898, 78.233))) * 43758.5453) - 0.5) * 0.004;
		COLOR = finish(col);
	}
}
