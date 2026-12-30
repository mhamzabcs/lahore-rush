shader_type spatial;
render_mode cull_back, specular_schlick_ggx;
// Vehicle windows: dark reflecting glass. `interior` > 0 shows a lit cabin behind the side windows,
// projected onto a plane inside the vehicle so it shifts with the view: ceiling light, hand rails and
// passengers' heads. Object space: x right, y up, z back.

uniform float interior = 0.0;
uniform vec2 window_y = vec2(1.35, 2.35); // bottom, top of the side windows
uniform vec3 cabin_light : source_color = vec3(1.0, 0.86, 0.62);

varying vec3 v_p;
varying vec3 v_cam;
varying vec3 v_on;

float hash1(float n) {
	return fract(sin(n * 91.345) * 47453.545);
}

void vertex() {
	v_p = VERTEX;
	v_on = NORMAL;
	v_cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
}

void fragment() {
	ALBEDO = vec3(0.010, 0.013, 0.018);
	ROUGHNESS = 0.06;
	METALLIC = 0.0;
	SPECULAR = 0.6;
	if (interior > 0.0) {
		vec3 d = normalize(v_p - v_cam);
		float side = step(0.6, abs(v_on.x));
		float depth = mix(0.9 / max(abs(d.z), 0.15), 0.55 / max(abs(d.x), 0.22), side);
		vec3 q = v_p + d * depth;
		float along = mix(q.x, q.z, side);
		float h = (q.y - window_y.x) / (window_y.y - window_y.x);
		vec3 c = cabin_light * mix(0.10, 0.85, smoothstep(-0.2, 1.0, h));
		c += cabin_light * 2.2 * smoothstep(0.03, 0.0, abs(h - 1.02)) * step(0.35, fract(along * 0.55));
		c *= 1.0 - 0.75 * smoothstep(0.022, 0.012, abs(fract(along / 1.7) - 0.5) * 1.7);
		// two rows of passengers: a head and shoulders per seat, some seats empty
		for (int i = 0; i < 2; i++) {
			float cell = along / 0.78 + float(i) * 0.5;
			float id = floor(cell) + float(i) * 57.0;
			vec2 p = vec2((fract(cell) - 0.5) * 0.78, q.y - window_y.x - 0.22 - 0.10 * hash1(id + 3.0) - float(i) * 0.10);
			float head = smoothstep(0.115, 0.095, length(p * vec2(1.15, 0.92)));
			float body = smoothstep(0.02, -0.02, p.y + 0.10 + p.x * p.x * 3.2);
			float who = step(0.38 + 0.2 * float(i), hash1(id));
			c = mix(c, c * (0.10 + 0.14 * float(i)), max(head, body) * who);
		}
		float fres = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 3.0);
		EMISSION = c * interior * (1.0 - 0.7 * fres);
	}
}
