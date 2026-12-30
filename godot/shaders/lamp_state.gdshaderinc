// Street lamp condition: 0 works, 1 dead, anything between is a failing lamp (the value is its seed).
// Same maths as CityWorld.lamp_on(). cloud_time stands still with reduced motion, so nothing flickers.
global uniform float cloud_time;

float lamp_on(float code) {
	if (code < 0.01) {
		return 1.0;
	}
	if (code > 0.99) {
		return 0.0;
	}
	if (fract(floor(cloud_time * 0.4) * 0.618 + code * 7.0) < 0.55) {
		return 1.0;
	}
	float n = mod(floor(cloud_time * 14.0) + floor(code * 97.0), 101.0);
	return fract(n * 0.7548 + n * n * 0.0123) < 0.45 ? 0.06 : 1.0;
}
