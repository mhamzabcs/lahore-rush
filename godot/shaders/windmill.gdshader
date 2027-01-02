shader_type spatial;
render_mode cull_disabled, specular_disabled;
// Farm windmill wheel, turning around its own z axis. cloud_time stands still with reduced motion.

global uniform float cloud_time;
uniform vec3 color : source_color = vec3(1.0);

void vertex() {
	float a = cloud_time * 1.1 + MODEL_MATRIX[3].x;
	mat2 turn = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a)));
	VERTEX.xy = turn * VERTEX.xy;
	NORMAL.xy = turn * NORMAL.xy;
}

void fragment() {
	ALBEDO = color;
	ROUGHNESS = 1.0;
}
