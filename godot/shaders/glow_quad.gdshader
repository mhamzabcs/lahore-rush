shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
// Additive fake light pools: radial texture * per-instance colour (also alpha).

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float boost = 1.0;

void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = COLOR.rgb * boost;
	ALPHA = t.a * COLOR.a;
}
