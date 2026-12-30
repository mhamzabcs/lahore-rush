shader_type spatial;
render_mode unshaded, shadows_disabled;
// Lit lens under a street lamp head. COLOR.r = lamp condition.
#include "res://shaders/lamp_state.gdshaderinc"

uniform vec3 tint = vec3(1.0, 0.95, 0.86);
varying float v_on;

void vertex() {
	v_on = lamp_on(COLOR.r);
}

void fragment() {
	ALBEDO = tint * mix(0.02, 7.0, v_on);
}
