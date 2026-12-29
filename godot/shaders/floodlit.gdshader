shader_type spatial;
render_mode unshaded, shadows_disabled;
// Floodlit monument: warm light grazing up from the ground, cool night sky above, so the big plain
// shapes keep their edges in the dark. Engine fog still applies.

uniform vec3 stone : source_color = vec3(0.58, 0.51, 0.42);
varying vec3 v_n;
varying float v_y;

void vertex() {
	v_n = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_y = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
}

void fragment() {
	vec3 n = normalize(v_n);
	float side = 1.0 - abs(n.y);
	float key = 0.45 + 0.55 * clamp(dot(n, normalize(vec3(0.55, 0.1, 0.83))) * 0.5 + 0.5, 0.0, 1.0);
	// a pool of light on each tier that dies out with height
	float flood = side * key * (0.30 + 0.70 * exp(-max(v_y, 0.0) / 34.0));
	vec3 sky = mix(vec3(0.050, 0.036, 0.034), vec3(0.052, 0.060, 0.092), n.y * 0.5 + 0.5);
	ALBEDO = stone * (vec3(1.0, 0.66, 0.36) * flood * 0.62 + sky);
}
