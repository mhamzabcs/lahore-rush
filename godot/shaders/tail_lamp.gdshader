shader_type spatial;
render_mode specular_schlick_ggx;
// Round tail and indicator lamps of race_car.glb: ribbed lens, hot bulb in the middle, darker rim.
// Lamp centres (model space, metres) are y 0.648 and |z| 0.46 / 0.61 / 0.76, radius 0.06.

uniform vec3 lens : source_color = vec3(1.0, 0.07, 0.035);
uniform float energy = 2.2;
varying vec3 v_p;

void vertex() {
	v_p = VERTEX;
}

void fragment() {
	float zc = 0.46 + 0.15 * clamp(floor((abs(v_p.z) - 0.46) / 0.15 + 0.5), 0.0, 2.0);
	float r = length(vec2(v_p.y - 0.648, abs(v_p.z) - zc)) / 0.06;
	float lamp = 1.0 - step(-2.0, v_p.x); // the small side markers glow evenly
	float ribs = 0.72 + 0.28 * cos(r * 30.0);
	float glow = mix(0.8, (0.34 + 1.5 * exp(-r * r * 7.0)) * ribs * smoothstep(1.02, 0.86, r), lamp);
	ALBEDO = lens * 0.10;
	ROUGHNESS = 0.12;
	SPECULAR = 0.7;
	EMISSION = lens * glow * energy + vec3(1.0, 0.75, 0.6) * exp(-r * r * 26.0) * lamp * energy * 0.22;
}
