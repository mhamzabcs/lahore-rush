shader_type spatial;
render_mode unshaded, cull_disabled;
// Neon outline tubes (roof edges, front corners, floor ledges): HDR colour from the MultiMesh
// instance colour. The colour is pushed to a saturated neon hue and kept at a modest boost so
// ACES does not bleach it to white. At distance the tube is pure colour; only up close does a
// hairline pale centre line appear on the camera-facing middle of the tube.

uniform float boost = 1.30;

varying float v_dist;

void vertex() {
	vec4 vpos = VIEW_MATRIX * (MODEL_MATRIX * vec4(VERTEX, 1.0));
	v_dist = length(vpos.xyz);
}

void fragment() {
	vec3 c = COLOR.rgb;
	float cmax = max(c.r, max(c.g, max(c.b, 0.001)));
	vec3 sat = pow(c / cmax, vec3(1.8));
	float ndv = clamp(dot(normalize(NORMAL), VIEW), 0.0, 1.0);
	// hairline pale centre only near the camera; distance fades it out completely
	float near = 1.0 - smoothstep(9.0, 26.0, v_dist);
	float core = pow(ndv, 14.0);
	float hot_mask = smoothstep(0.78, 0.995, core) * near;
	vec3 pure = sat * boost * (0.90 + 0.10 * ndv);
	vec3 pale = mix(sat, vec3(1.0, 0.96, 0.90), 0.55) * boost * 1.15;
	ALBEDO = mix(pure, pale, hot_mask);
}
