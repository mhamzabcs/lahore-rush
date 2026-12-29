shader_type canvas_item;
render_mode unshaded;
// Finishing pass drawn below every HUD layer: subtle film grain plus a very slight radial
// chromatic edge that grows with speed and nitro. Uses nearest sampling and only offsets
// red/blue near the edges, so signs and text are not softened. The reduced-motion path keeps
// the grade but sets grain and chromatic edge to zero.
// Folded colour grade: brightness 1.0, contrast 1.05 around 0.5, saturation 1.08 (same as the
// previous engine adjustments, collapsed into one 3x3 matrix + offset to avoid an extra pass).

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_nearest;
uniform float grain_amount = 0.0113;
uniform float chroma_px = 0.0;
uniform float time = 0.0;

const vec3 GRADE_R0 = vec3(1.108884, -0.049308, -0.009576);
const vec3 GRADE_R1 = vec3(-0.025116, 1.084692, -0.009576);
const vec3 GRADE_R2 = vec3(-0.025116, -0.049308, 1.124424);
const vec3 GRADE_OFFSET = vec3(-0.025);

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 c = texture(screen_tex, uv).rgb;
	if (chroma_px > 0.001) {
		vec2 centered = uv - vec2(0.5);
		float radius = length(centered * vec2(1.0, 0.75));
		float edge = smoothstep(0.24, 0.72, radius);
		float off_px = edge * chroma_px;
		if (off_px >= 0.5) {
			// nearest sampling only changes texel once the offset reaches half a pixel
			vec2 dir = normalize(centered + vec2(1e-6, 0.0));
			vec2 off = dir * off_px * SCREEN_PIXEL_SIZE;
			c.r = texture(screen_tex, uv + off).r;
			c.g = texture(screen_tex, uv).g;
			c.b = texture(screen_tex, uv - off).b;
		}
	}
	// Folded colour grade: brightness 1.0, contrast 1.05 around 0.5, saturation 1.08.
	c = vec3(dot(c, GRADE_R0), dot(c, GRADE_R1), dot(c, GRADE_R2)) + GRADE_OFFSET;
	if (grain_amount > 0.0) {
		// fine monochrome grain, held at 24 fps so it reads as film rather than digital noise
		vec2 px = floor(FRAGCOORD.xy);
		float frame = floor(time * 24.0);
		float n = hash12(px + vec2(frame * 17.0, frame * 29.0));
		c += vec3((n - 0.5) * grain_amount);
	}
	COLOR = vec4(c, 1.0);
}
