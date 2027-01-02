shader_type spatial;
render_mode cull_disabled, specular_disabled;
// Flat-coloured bushes and trees pushed by the wind. Roots stay put, the bend grows with height.
// Everything on one tree (trunk, crown) needs the same bend_height and bend, or the parts come apart.

#include "res://shaders/plains.gdshaderinc"

uniform vec3 color : source_color = vec3(1.0);
uniform float bend_height = 1.0; // local height that moves by the full `bend`
uniform float bend = 0.3; // metres, in a full gust

void vertex() {
	vec2 o = MODEL_MATRIX[3].xz;
	vec2 push = wind_push(o, wind_gust(o), 0.1) * bend;
	float h = max(VERTEX.y / bend_height, 0.0);
	// world to local: the plants are turned and scaled at random
	VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(push.x, -0.25 * length(push) * h, push.y) * h * h;
}

void fragment() {
	ALBEDO = color * COLOR.rgb;
	ROUGHNESS = 1.0;
}
