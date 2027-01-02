// Shared by everything that grows on the Open Plains: one wind, and the field colours (the grass takes
// its root colour from the ground it stands on).
// cloud_time stands still with reduced motion, and so do the plants.
global uniform float cloud_time;

const vec2 wind_dir = vec2(0.8, 0.6);

// Gust strength 0..1 at a place: two wave trains, about 90 m and 35 m long, moving downwind.
float wind_gust(vec2 o) {
	float along = dot(o, wind_dir);
	float across = dot(o, vec2(-wind_dir.y, wind_dir.x));
	return 0.5 + 0.32 * sin(cloud_time * 1.3 - along * 0.07 + across * 0.013)
			+ 0.18 * sin(cloud_time * 2.7 - along * 0.18 - across * 0.04);
}

// Sideways push in world x/z for a full bend of 1 m; every plant trembles in its own time.
vec2 wind_push(vec2 o, float gust, float flutter) {
	float own = o.x * 1.7 + o.y * 2.3;
	vec2 shake = vec2(sin(cloud_time * 7.1 + own), sin(cloud_time * 5.3 + own * 1.3)) * flutter * (0.3 + gust);
	return wind_dir * (0.1 + 0.9 * gust) + shake;
}

uniform vec3 grass : source_color = vec3(0.72, 0.64, 0.24);
uniform vec3 grass_dark : source_color = vec3(0.57, 0.56, 0.21);
uniform vec3 grass_gold : source_color = vec3(0.86, 0.71, 0.29);

// n, m: the noise texture at field_uv_a and field_uv_b
vec2 field_uv_a(vec2 p) {
	return p * 0.0011;
}

vec2 field_uv_b(vec2 p) {
	return p * 0.0062 + 0.37;
}

vec3 field_color(float n, float m) {
	float f = n * 0.7 + m * 0.3;
	vec3 c = mix(grass_dark, grass, smoothstep(0.440, 0.452, f));
	return mix(c, grass_gold, smoothstep(0.560, 0.572, f));
}
