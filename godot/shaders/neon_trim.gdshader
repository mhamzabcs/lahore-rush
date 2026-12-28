shader_type spatial;
render_mode unshaded, cull_disabled;
// Thin neon trim lines (roof edges / floor ledges): HDR colour from the MultiMesh instance colour.

uniform float boost = 3.0;

void fragment() {
	ALBEDO = COLOR.rgb * boost;
}
