shader_type canvas_item;
render_mode unshaded;

// Work in board cells. Ownership stays nearest-sampled, including the
// irregular edge mask and the nine capture cells at each gate.
float grain(vec2 p) {
	vec3 a = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	a += dot(a, a.yzx + 33.33);
	return fract((a.x + a.y) * a.z);
}

float relief(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	return mix(mix(grain(i), grain(i + vec2(1, 0)), f.x),
		mix(grain(i + vec2(0, 1)), grain(i + 1.0), f.x), f.y);
}

void fragment() {
	// Frontier strokes share the canvas item but carry no board texture.
	if (textureSize(TEXTURE, 0).x == 72 && COLOR.a > 0.0) {
		vec2 p = (UV - 0.5) * 72.0;
		vec2 d = abs(p);
		float radius = max(d.x, dot(d, vec2(0.5, 0.8660254)));
		float edge = smoothstep(24.0, 32.0, radius);
		float height = relief(p * 0.109 + 31.4) * 0.74 + relief(p * 0.242) * 0.26;
		float fleck = grain(floor(p * 6.0)) - 0.5;
		float court = 1.0 - smoothstep(7.0, 8.0, max(d.x, d.y));
		// Broken contour lines fade out towards the busy middle of the map.
		float band = abs(fract(height * 6.0) - 0.5);
		float contour = (1.0 - smoothstep(0.012, 0.065, band)) * smoothstep(19.0, 28.0, radius);
		float lift = 0.058 + (height - 0.5) * 0.20 + fleck * 0.039 + contour * 0.042;
		vec3 ink = COLOR.rgb;
		vec3 pigment = mix(ink, vec3(0.105, 0.168, 0.238), 0.25 * edge);
		pigment *= 1.0 + lift - smoothstep(29.6, 31.6, radius) * 0.115;
		// Staggered flags are distinct from the square ownership grid.
		vec2 block = p * vec2(0.52, 0.94);
		block.x += mod(floor(block.y), 2.0) * 0.5;
		vec2 seam = abs(fract(block) - 0.5);
		float joint = smoothstep(0.40, 0.5, max(seam.x, seam.y));
		float stone = 0.76 + grain(floor(block)) * 0.068 - joint * 0.11 + fleck * 0.04;
		stone += 0.12 * (1.0 - smoothstep(1.0, 7.0, length(p)));
		COLOR.rgb = mix(pigment, mix(ink, vec3(0.76, 0.78, 0.76), 0.29) * stone, court);
	}
}
