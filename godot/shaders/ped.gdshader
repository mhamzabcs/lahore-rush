shader_type spatial;
render_mode unshaded, cull_back, depth_draw_opaque;
// Street people: one MultiMesh per body, flat palette from a 32x1 colour ramp. Cloth colours come
// from the instance colour (palette indices r=shirt, g=trousers, b=skin, a=hair) and
// INSTANCE_CUSTOM (x=walk phase, y=move amount, z=0 walk / 1 floored pose, w=accent palette index).
// UV.x = cloth role (baked as id/255), UV2 = (limb id, swing weight) -> limb swing in vertex().

uniform sampler2D palette : source_color, filter_nearest, repeat_disable;
uniform float fill_strength = 0.62;
uniform vec3 fill_color : source_color = vec3(0.36, 0.44, 0.68);
uniform float warm_strength = 0.40;
uniform vec3 warm_color : source_color = vec3(1.0, 0.72, 0.42);
uniform float key_strength = 0.30;

varying vec3 v_normal_w;
varying vec4 v_idx;
varying float v_role;
varying float v_accent;

vec3 pal_col(float idx) {
	return texture(palette, vec2((floor(idx + 0.5) + 0.5) / 32.0, 0.5)).rgb;
}

vec3 rot_x(vec3 p, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec3(p.x, p.y * c - p.z * s, p.y * s + p.z * c);
}

// warm light of the nearest street lamps, per vertex: a soft cone under each head
uniform vec3 lamp_pos[10];
varying vec3 v_lamp;

vec3 lamp_light(vec3 p, vec3 n, vec3 cam) {
	float sum = 0.0;
	for (int i = 0; i < 10; i++) {
		vec3 to = lamp_pos[i] - p;
		float d2 = dot(to, to);
		if (d2 < 260.0) {
			vec3 l = to * inversesqrt(d2 + 0.01);
			sum += smoothstep(0.30, 0.85, l.y) * (0.35 + 0.65 * max(dot(n, l), 0.0)) * (1.0 - d2 / 260.0);
		}
	}
	return vec3(1.0, 0.66, 0.36) * sum * (1.0 - smoothstep(34.0, 58.0, distance(p, cam)));
}

void vertex() {
	v_idx = COLOR;
	v_accent = INSTANCE_CUSTOM.w;
	float limb = floor(UV2.x + 0.5);
	float wt = UV2.y;
	float phase = INSTANCE_CUSTOM.x;
	float move = INSTANCE_CUSTOM.y;
	float state = INSTANCE_CUSTOM.z;
	float swing = sin(phase) * 0.55 * move;
	float a_ll = swing;
	float a_lr = -swing;
	float a_al = -swing * 0.7;
	float a_ar = swing * 0.7;
	if (state > 0.5) {
		a_ll = 0.6;
		a_lr = -0.4;
		a_al = -1.2;
		a_ar = 1.1;
	}
	vec3 pivot = vec3(0.0);
	float ang = 0.0;
	if (limb > 0.5 && limb < 1.5) {
		pivot = vec3(-0.105, 0.86, 0.0);
		ang = a_ll;
	} else if (limb > 1.5 && limb < 2.5) {
		pivot = vec3(0.105, 0.86, 0.0);
		ang = a_lr;
	} else if (limb > 2.5 && limb < 3.5) {
		pivot = vec3(-0.285, 1.38, 0.0);
		ang = a_al;
	} else if (limb > 3.5) {
		pivot = vec3(0.285, 1.38, 0.0);
		ang = a_ar;
	}
	if (limb > 4.5) {
		// kameez hem: follows the stride by bellowing front/back (never splits at the centre)
		float stride = abs(swing);
		if (state > 0.5) {
			stride = 0.0;
		}
		float dz = sign(VERTEX.z) * stride * wt * 0.40;
		VERTEX.z += dz;
	} else if (limb > 0.5 && wt > 0.0001) {
		float oy = VERTEX.y;
		float a = ang * wt;
		VERTEX = pivot + rot_x(VERTEX - pivot, a);
		NORMAL = rot_x(NORMAL, a);
		if (limb < 2.5 && state < 0.5) {
			// keep the shoe rolling on the ground: shift each leg so its lowest shoe point touches y=0
			float lift = 0.86 * (1.0 - cos(a));
			float zc = (a >= 0.0) ? 0.177 : 0.073;
			float drop = lift - zc * abs(sin(a));
			float plant = clamp((0.78 - oy) / 0.55, 0.0, 1.0);
			VERTEX.y -= drop * plant;
		}
	}
	v_role = floor(UV.x * 255.0 + 0.5);
	v_normal_w = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_lamp = lamp_light((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz, v_normal_w, CAMERA_POSITION_WORLD);
}

void fragment() {
	vec4 idx = floor(v_idx * 255.0 + 0.5);
	float role = floor(v_role + 0.5);
	vec3 base;
	if (role < 0.5) {
		base = pal_col(idx.r);
	} else if (role < 1.5) {
		base = pal_col(idx.g + 12.0);
	} else if (role < 2.5) {
		base = pal_col(idx.b + 18.0);
	} else if (role < 3.5) {
		base = pal_col(idx.a + 23.0);
	} else if (role < 4.5) {
		base = pal_col(v_accent);
	} else if (role < 5.5) {
		base = vec3(0.040, 0.022, 0.014);
	} else {
		base = vec3(0.022, 0.018, 0.016);
	}
	vec3 wn = normalize(v_normal_w);
	if (!FRONT_FACING) {
		wn = -wn;
	}
	float up = clamp(wn.y * 0.5 + 0.5, 0.0, 1.0);
	float side = clamp(dot(wn, normalize(vec3(0.35, 0.45, 0.82))) * 0.5 + 0.5, 0.0, 1.0);
	vec3 fill = fill_color * base * fill_strength * (0.55 + 0.45 * up);
	vec3 warm = warm_color * base * warm_strength * (1.0 - 0.55 * up);
	vec3 key = vec3(0.55, 0.58, 0.72) * base * key_strength * (0.35 + 0.65 * side);
	ALBEDO = fill + warm + key + base * v_lamp * 1.3;
	ROUGHNESS = 0.85;
	METALLIC = 0.0;
}
