shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// One nitro flame: a teardrop from the nozzle (local origin) along +Z, white-hot core, pink edge and tail.
// The quad turns about the flame axis to face the camera, and keeps a round root when seen end-on.
// The node's Z scale is the flame length in metres.

uniform float power = 1.0;
uniform float radius = 0.042; // core radius at its widest, metres (pipes are 0.11 m apart)
uniform vec3 core_color = vec3(2.6, 1.9, 2.3);
uniform vec3 edge_color = vec3(1.5, 0.12, 0.62);

varying vec2 p; // metres in the quad's plane, nozzle at 0
varying flat float len; // flame length as seen in that plane

void vertex() {
	float pad = radius * 3.0;
	vec3 root = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 axis = mat3(MODELVIEW_MATRIX) * vec3(0.0, 0.0, 1.0);
	vec3 to_cam = normalize(-root);
	vec3 flat_axis = axis - to_cam * dot(axis, to_cam);
	len = max(length(flat_axis), 0.001);
	vec3 along = flat_axis / len;
	vec3 side = cross(along, to_cam);
	float t = UV.y; // 0 nozzle, 1 tail
	p = vec2((UV.x - 0.5) * 2.0 * pad, mix(-pad, len + pad, t));
	// a small pull towards the camera keeps the root glow clear of the pipe rim
	VERTEX = root + axis * t + to_cam * 0.05 + side * p.x + along * (p.y - len * t);
	POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
}

void fragment() {
	float t = clamp(p.y / len, 0.0, 1.0);
	float ripple = 1.0 + 0.10 * t * sin(t * 19.0 - TIME * 61.0) + 0.05 * sin(TIME * 83.0 + t * 7.0);
	float r = radius * mix(1.0, 0.16, smoothstep(0.1, 1.0, t)) * ripple;
	float d = length(vec2(p.x, p.y - t * len));
	float core = (1.0 - smoothstep(0.45, 1.15, d / r)) * (1.0 - smoothstep(0.35, 0.75, t));
	float halo = exp(-pow(d / (r * 1.45), 2.0)) * (1.0 - smoothstep(0.55, 1.0, t));
	float fade = 1.0 - smoothstep(0.75, 1.0, max(abs(p.x), -p.y) / (radius * 3.0));
	ALBEDO = (core_color * core + edge_color * halo) * fade * power;
}
