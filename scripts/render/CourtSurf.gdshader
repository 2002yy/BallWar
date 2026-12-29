shader_type canvas_item;
render_mode unshaded;

// Fixed to the painted coast, in source texels. Reading letters freezes
// match time, including the crests, without refreshing the board geometry.
uniform float seconds = 0.0;

void fragment() {
	vec2 p = (UV - 0.5) / TEXTURE_PIXEL_SIZE;
	vec2 d = abs(p);
	float beach = max(d.y, dot(d, vec2(0.8660254, 0.5))) - 443.4;
	float along = p.x * 0.068 + p.y * 0.117;
	float ripple = sin(along + 0.8 * seconds) + 0.5 * sin(0.24 * p.x - 0.19 * p.y);
	float wave = sin(0.28 * beach + 2.1 * seconds + 0.67 * ripple);
	float crest = smoothstep(0.84, 1.0, wave) * smoothstep(-0.38, 0.66, ripple);
	float shallows = smoothstep(3.0, 9.0, beach) * (1.0 - smoothstep(21.0, 49.0, beach));
	float water = smoothstep(0.05, 0.15, COLOR.b - COLOR.r);
	COLOR.rgb = mix(COLOR.rgb, vec3(0.73, 0.97, 0.95), 0.62 * water * crest * shallows);
}
