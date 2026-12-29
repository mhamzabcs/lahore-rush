shader_type sky;
// Dusky violet night sky: blue-dominant zenith, only a little warmer/lighter near the horizon.
// The cubemap pass samples a blurred version of the painted night-street panorama so glossy
// paint still picks up soft neon colour without sharp panorama rectangles on the wet road.

uniform sampler2D panorama : source_color, filter_linear_mipmap;
uniform vec3 zenith_color = vec3(0.0175, 0.013, 0.0275);
uniform vec3 horizon_color = vec3(0.030, 0.021, 0.034);
// Narrow warm peach band just above the horizon; matches the depth-fog glow at street level.
// Not used in AT_CUBEMAP_PASS, so glossy paint/glass reflections are unchanged.
uniform vec3 glow_color = vec3(0.772, 0.527, 0.403);
uniform float glow_height = 0.23; // ~13 degrees above the horizon

void sky() {
	if (AT_CUBEMAP_PASS) {
		vec2 uv = vec2(atan(EYEDIR.z, EYEDIR.x) / TAU + 0.5, acos(clamp(EYEDIR.y, -1.0, 1.0)) / PI);
		vec3 p = textureLod(panorama, uv, 4.5).rgb;
		float l = dot(p, vec3(0.2126, 0.7152, 0.0722));
		// warm, dim dusk bounce so red paint stays clearly red, plus a little neon accent
		vec3 warm = vec3(l) * vec3(1.08, 0.72, 0.60);
		vec3 accent = p - vec3(l);
		COLOR = warm * 0.55 + accent * 0.40 + vec3(0.012, 0.008, 0.007);
	} else {
		float h = EYEDIR.y;
		if (h >= 0.0) {
			float t = pow(clamp(h / 0.24, 0.0, 1.0), 0.70);
			vec3 base = mix(horizon_color, zenith_color, t);
			float glow = pow(clamp(1.0 - h / glow_height, 0.0, 1.0), 2.4);
			COLOR = mix(base, glow_color, glow * 0.97);
		} else {
			vec3 base = mix(horizon_color, zenith_color * 0.35, clamp(-h * 5.0, 0.0, 1.0));
			float glow = pow(clamp(1.0 + h / 0.10, 0.0, 1.0), 2.0);
			COLOR = mix(base, glow_color, glow * 0.85);
		}
	}
}
