shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Lamp light on the ground for every lamp of the route: multiplies what is already there, so asphalt
// grain, lane paint and wet reflections get brighter instead of being covered by a glowing patch.
// Needs an HDR target (Forward+); the web renderer keeps the additive pools.

uniform vec3 tint = vec3(1.0, 0.96, 0.88);
uniform float gain = 1.1;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	// flat across the carriageways, falling off along the road between two posts
	vec2 q = vec2(p.x * p.x * p.x * p.x, p.y * p.y);
	float f = clamp(1.0 - q.x, 0.0, 1.0) * clamp(1.0 - q.y, 0.0, 1.0);
	ALBEDO = vec3(1.0) + tint * gain * COLOR.a * f * f;
}
