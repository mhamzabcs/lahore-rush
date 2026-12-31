shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// Finishing layer under the HUD: soft lens vignette plus fine film grain in one blended pass.
// It never reads the screen back (that copy cost about 1 ms at full-screen Retina size); contrast and
// saturation live in the Environment adjustments, which run inside the engine's tonemap pass.

uniform float grain_amount = 0.0113;
uniform float vignette = 1.0;
const vec3 VIGNETTE = vec3(8.0, 6.0, 10.0) / 255.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = sqrt(p.x * p.x + p.y * p.y * 1.15);
	float a = 0.2 * clamp((r - 0.5) / 0.32, 0.0, 1.0) + 0.28 * clamp((r - 0.82) / 0.28, 0.0, 1.0);
	a *= vignette;
	// monochrome grain held at 24 fps so it reads as film rather than digital noise
	float frame = floor(mod(TIME, 60.0) * 24.0);
	float n = hash12(floor(FRAGCOORD.xy) + vec2(frame * 17.0, frame * 29.0));
	COLOR = vec4(VIGNETTE * a + vec3(n * grain_amount), a);
}
