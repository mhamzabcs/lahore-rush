shader_type spatial;
render_mode unshaded;
// Trees and bushes of the Open Plains (tools/build_plains_trees.py), painted like the clouds of
// day_sky.gdshader: a sunlit, a middle and a shaded tone with soft leafy borders. Unshaded, so the
// tones stay as picked. Vertex colour: r = leaf / wood, g = openness, b = value per puff.
// Instance custom data: rgb = tint.

#include "res://shaders/plains.gdshaderinc"

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 leaf_lit : source_color = vec3(0.72, 0.70, 0.33);
uniform vec3 leaf_color : source_color = vec3(0.46, 0.53, 0.28);
uniform vec3 leaf_shade : source_color = vec3(0.28, 0.36, 0.31);
uniform vec3 wood_lit : source_color = vec3(0.56, 0.40, 0.31);
uniform vec3 wood_shade : source_color = vec3(0.31, 0.23, 0.26);
uniform vec3 rim_color : source_color = vec3(1.0, 0.84, 0.50);
uniform vec3 light_dir = vec3(0.5, 0.6, 0.6); // towards the light
uniform vec3 disc_dir = vec3(0.5, 0.2, 0.8); // towards the sun drawn in the sky
uniform float bend_height = 6.0; // local height that moves by the full `bend`
uniform float bend = 0.8; // metres, in a full gust

varying vec3 v_normal;
varying vec3 v_local;
varying vec3 v_world;
varying vec3 v_tint;

void vertex() {
	vec2 o = MODEL_MATRIX[3].xz;
	vec2 push = wind_push(o, wind_gust(o), 0.1) * bend;
	float h = max(VERTEX.y / bend_height, 0.0);
	v_local = VERTEX + vec3(o.x, 0.0, o.y); // no two trees with the same leaf pattern
	v_tint = INSTANCE_CUSTOM.rgb;
	v_normal = MODEL_NORMAL_MATRIX * NORMAL;
	// world to local: the plants are turned and scaled at random
	VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(push.x, -0.25 * length(push) * h, push.y) * h * h;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 n = normalize(v_normal);
	// leafy borders up close, plain ones far away where they would flicker
	float leaves = texture(noise_tex, v_local.xy * 0.11 + v_local.z * 0.07).r + texture(noise_tex, v_local.zy * 0.13 - v_local.x * 0.05).r - 1.0;
	float near = 1.0 - smoothstep(60.0, 160.0, length(VERTEX));
	float light = 0.46 * dot(n, light_dir) + 0.14 * n.y + 0.62 * COLOR.g + (COLOR.b - 0.5) * 0.26;
	float lit = light + leaves * 0.75 * near;
	float soft = fwidth(light) + 0.02;
	vec3 leaf = mix(leaf_shade, leaf_color, smoothstep(0.26 - soft, 0.26 + soft, lit));
	leaf = mix(leaf, leaf_lit, smoothstep(0.64 - soft, 0.64 + soft, lit));
	vec3 wood = mix(wood_shade, wood_lit, smoothstep(0.35 - soft, 0.35 + soft, light));
	vec3 c = mix(wood, leaf * v_tint, step(0.5, COLOR.r));
	// a warm edge on the trees that stand in front of the low sun
	vec3 away = normalize(v_world - CAMERA_POSITION_WORLD);
	float edge = smoothstep(0.55, 0.85, 1.0 - abs(dot(n, away)));
	c = mix(c, rim_color, edge * smoothstep(0.55, 1.0, dot(away, disc_dir)) * smoothstep(0.0, 0.4, dot(n, disc_dir)) * 0.6 * COLOR.r);
	ALBEDO = c;
}
