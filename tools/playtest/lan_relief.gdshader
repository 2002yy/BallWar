shader_type canvas_item;
render_mode unshaded;

// LAN variant of scripts/render/CourtGround.gdshader. Work in board cells. Ownership stays nearest-sampled, including the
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
	if (textureSize(TEXTURE, 0).x == 72) {
		// Cells span 9.5 display pixels. Sample at texel centres even when
		// the raster hits an exact half-pixel boundary.
		vec2 cell = floor(UV * 72.0 + 0.0001);
		vec2 center = (cell + 0.5) / 72.0;
		COLOR = texture(TEXTURE, center);
		vec2 p = (UV - 0.5) * 72.0;
		vec2 d = abs(p);
		float radius = max(d.x, dot(d, vec2(0.5, 0.8660254)));
		float edge = smoothstep(24.0, 32.0, radius);
		// Soft terraced hills around the outer ring. Derivatives keep the sun
		// at screen upper left for all six rotations of the board.
		float hill = relief(p * 0.149 + 31.4);
		float rock = relief(p * 0.389 + 12.2);
		float height = hill * 0.65 + rock * 0.26 + relief(p * 0.91) * 0.09;
		float ridge = 1.0 - abs(2.0 * height - 1.0);
		float level = ridge * 4.0;
		// Shade the continuous slope, then accent the terraces per pixel.
		// Differentiating a steep step directly gives paired, dotted pixels.
		float cliff = 1.0 - smoothstep(0.05, 0.34, abs(fract(level) - 0.5));
		vec2 slope = vec2(dFdx(ridge), dFdy(ridge)) / max(length(dFdx(p)), 0.001);
		slope *= 0.44 + cliff * 1.6;
		float sun = dot(normalize(vec3(slope * 3.0, 1.0)), vec3(0.48, 0.64, 0.6));
		float hillside = smoothstep(14.0, 27.0, radius) * smoothstep(0.12, 0.62, hill);
		float fleck = grain(floor(p * 6.0)) - 0.5;
		float court = 1.0 - smoothstep(7.0, 8.0, max(d.x, d.y));
		float lift = 0.062 + (height - 0.5) * 0.23 + fleck * 0.049;
		lift += hillside * ((sun - 0.54) * 0.46 + (ridge - 0.67) * 0.21);
		vec3 ink = COLOR.rgb;
		vec3 pigment = mix(ink, vec3(0.105, 0.168, 0.238), 0.25 * edge);
		pigment *= 1.0 + lift - smoothstep(29.6, 31.6, radius) * 0.115;
		// Staggered flags are distinct from the square ownership grid.
		vec2 block = p * vec2(0.52, 0.94);
		block.x += mod(floor(block.y), 2.0) * 0.5;
		vec2 seam = abs(fract(block) - 0.5);
		float joint = smoothstep(0.40, 0.5, max(seam.x, seam.y));
		float stone = 0.76 + grain(floor(block)) * 0.068 - joint * 0.11 + fleck * 0.04;
		// Weathered roads link the six gun positions to the keep. Their
		// soft shoulders preserve the hard outlines of real ownership.
		float lane = min(d.y, abs(0.8660254 * d.x - 0.5 * d.y));
		float road = 1.0 - smoothstep(0.64, 1.48, lane + (rock - 0.5) * 0.52);
		road *= smoothstep(8.0, 11.0, length(p)) * (1.0 - smoothstep(25., 28., length(p)));
		float paving = 1.04 + 0.17 * grain(floor(block)) - 0.22 * joint;
		pigment = mix(pigment, mix(ink, vec3(.88,.74,.53),.42) * paving, road * .48);
		// A raised circular parade ground beneath the keep. Leave the
		// surrounding pavement plain so a new breach stays legible.
		float plaza = length(p);
		float ring = abs(plaza - 4.65);
		float spoke = abs(fract(atan(p.y, p.x + 0.0001) * 3.81972) - 0.5);
		float arch = 1.0 - smoothstep(0.46, 0.55, ring);
		stone += 0.12 * (1.0 - smoothstep(1.0, 7.0, plaza));
		stone -= 0.19 * (1.0 - smoothstep(0.06, 0.21, abs(ring - 0.53)));
		stone = mix(stone, 0.94 - 0.18 * smoothstep(0.4, 0.5, spoke) + fleck * 0.065, arch);
		pigment = mix(pigment, mix(ink, vec3(0.76, 0.78, 0.76), 0.29) * stone, court);
		// Bevel only on real ownership edges. Never blend neighbouring
		// colours or shift the painted boundary away from its capture cell.
		vec2 local = UV * 72.0 - cell - 0.5;
		vec2 step_uv = sign(local) / 72.0;
		vec4 dx = texture(TEXTURE, center + vec2(step_uv.x, 0.0)) - COLOR;
		vec4 dy = texture(TEXTURE, center + vec2(0.0, step_uv.y)) - COLOR;
		vec2 border = step(vec2(0.00001), vec2(dot(dx, dx), dot(dy, dy)));
		vec2 lip = smoothstep(vec2(0.12), vec2(0.48), abs(local)) * border;
		COLOR.rgb = pigment * (1.0 - 0.17 * max(lip.x, lip.y));
	}
}
