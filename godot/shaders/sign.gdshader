shader_type spatial;
render_mode unshaded, cull_disabled;
// Neon signs: HDR colour from the MultiMesh instance colour (COLOR), pushed past 1.0 so glow blooms it.

uniform float boost = 3.2;

void fragment() {
	ALBEDO = COLOR.rgb * boost * COLOR.a;
}
