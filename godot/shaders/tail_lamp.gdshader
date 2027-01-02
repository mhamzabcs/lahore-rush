shader_type spatial;
render_mode specular_schlick_ggx;
// Square tail and indicator lamps of race_car.glb: ribbed lens, hot bulb in the middle, darker rim.
// Lamp centres (model space, metres) are y 0.635 and |z| 0.515 / 0.640 / 0.765, half size 0.055 x 0.045.

uniform vec3 lens : source_color = vec3(1.0, 0.07, 0.035);
uniform float energy = 2.2;
varying vec3 v_p;

void vertex() {
	v_p = VERTEX;
}

void fragment() {
	float zc = 0.515 + 0.125 * clamp(floor((abs(v_p.z) - 0.515) / 0.125 + 0.5), 0.0, 2.0);
	vec2 q = vec2((v_p.y - 0.635) / 0.045, (abs(v_p.z) - zc) / 0.055);
	float r = length(q) * 0.75;
	float edge = max(abs(q.x), abs(q.y));
	float lamp = 1.0 - step(-2.0, v_p.x); // the small side markers glow evenly
	float ribs = 0.72 + 0.28 * cos(q.y * 26.0);
	float glow = mix(0.8, (0.34 + 1.5 * exp(-r * r * 7.0)) * ribs * (0.25 + 0.75 * smoothstep(1.0, 0.84, edge)), lamp);
	ALBEDO = lens * 0.10;
	ROUGHNESS = 0.12;
	SPECULAR = 0.7;
	EMISSION = lens * glow * energy + vec3(1.0, 0.75, 0.6) * exp(-r * r * 26.0) * lamp * energy * 0.22;
}
