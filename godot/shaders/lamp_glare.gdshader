shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// The bright point every street lamp becomes from the road: a hot core, a soft halo and faint
// streaks. It keeps a minimum size on screen so the row of lamps runs on into the distance.

#include "res://shaders/lamp_state.gdshaderinc"

uniform vec3 tint = vec3(1.0, 0.95, 0.86);
varying float v_fade;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	float dist = distance(centre, CAMERA_POSITION_WORLD);
	float size = 2.3 + min(dist, 420.0) * 0.016;
	vec3 view = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	view.xy += VERTEX.xy * size;
	view.z += 0.35; // in front of its own lamp head
	POSITION = PROJECTION_MATRIX * vec4(view, 1.0);
	v_fade = (1.0 - smoothstep(300.0, 620.0, dist)) * mix(0.55, 1.0, smoothstep(8.0, 40.0, dist)) * lamp_on(COLOR.r);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float edge = clamp(1.0 - r, 0.0, 1.0);
	float core = exp(-r * r * 90.0) * 5.0;
	float halo = pow(edge, 3.0) * 0.34;
	float rays = (exp(-abs(p.y) * 46.0) + exp(-abs(p.x) * 46.0)) * edge * edge * 0.30;
	ALBEDO = tint * (core + halo + rays) * v_fade;
}
