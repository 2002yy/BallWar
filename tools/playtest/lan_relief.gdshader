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

// Staggered courses with chipped corners, a lit bevel and recessed mortar.
float stonework(vec2 q, float grit) {
	q.x += .5 * mod(floor(q.y), 2.);
	vec2 f = fract(q) - .5;
	float cut = grain(floor(q));
	float rim = max(max(abs(f.x),abs(f.y)), dot(abs(f),vec2(.62))) + grit * .052;
	float mortar = smoothstep(.414,.507,rim);
	float lip = smoothstep(.28,.46,rim) * (1. - mortar);
	return .94 + .13 * cut - .26 * mortar - .23 * lip * (f.x + f.y) + .09 * grit;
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
		vec2 warped = p + vec2(rock, hill) * 1.24;
		float grit = relief(warped * 2.85) - .5;
		vec2 strata_axis = mat2(vec2(.8,.6),vec2(-.6,.8)) * warped;
		float crags = relief(strata_axis * vec2(.92,1.47) + 7.);
		float height = hill * .60 + rock * .26 + crags * .14;
		float ridge = 1.0 - abs(2.0 * height - 1.0);
		float level = ridge * 4.0;
		// Shade the continuous slope, then accent the terraces per pixel.
		// Differentiating a steep step directly gives paired, dotted pixels.
		float cliff = 1.0 - smoothstep(0.05, 0.34, abs(fract(level) - 0.5));
		vec2 slope = vec2(dFdx(ridge), dFdy(ridge)) / max(length(dFdx(p)), 0.001);
		slope *= 0.44 + cliff * 1.6;
		float sun = dot(normalize(vec3(slope * 3.0, 1.0)), vec3(0.48, 0.64, 0.6));
		float hillside = smoothstep(10.0, 26.0, radius) * smoothstep(0.12, 0.62, hill);
		float fleck = grain(floor(p * 6.0)) - 0.5;
		float court = 1.0 - smoothstep(7.0, 8.0, max(d.x, d.y));
		float lift = .04 + (height - .5) * .28 + fleck * .068 + grit * .082;
		lift += hillside * ((sun - .54) * .52 + (ridge - .67) * .24);
		// Sunlit ledges break up the smooth slopes. Keep all relief fixed in
		// board space so a capture only changes the pigment.
		float strata = fract(height * 10. + grit * .15);
		float ledge = smoothstep(.52,.9,strata) - (1. - smoothstep(.06,.34,strata));
		lift += .088 * ledge * hillside * smoothstep(.24,.64,rock);
		vec3 ink = COLOR.rgb;
		vec3 pigment = mix(ink, vec3(0.105, 0.168, 0.238), 0.25 * edge);
		pigment *= 1.0 + lift - smoothstep(29.6, 31.6, radius) * 0.115;
		float outcrop = hillside * smoothstep(.56,.82,crags + grit * .26);
		pigment = mix(pigment, vec3(.46,.45,.43) * (.64 + sun), outcrop * .36);
		float stone = .8 * stonework(p * vec2(.58,1.),grit) + fleck * .035;
		// Project each road into its own longitudinal and transverse axes.
		vec2 along = d.y < .57735*d.x ? vec2(1.,0.) : vec2(.5,.8660254);
		vec2 path = vec2(dot(d,along),dot(d,vec2(-along.y,along.x)));
		float lane = abs(path.y);
		float span = smoothstep(8.,10.,path.x) * (1. - smoothstep(25.,28.,path.x));
		float road = 1. - smoothstep(.89,1.34,lane + .24 * grit + .21 * (rock - .5));
		float curb = 1. - smoothstep(.036,.146,abs(lane - .92));
		float paving = stonework(path * vec2(.83,1.6) + vec2(0.,.5),grit);
		vec3 flag = mix(ink, vec3(.89,.77,.57),.37) * (paving + .10 + .2 * curb);
		pigment *= 1. - span * .18 * (1. - smoothstep(.1,.56,abs(lane - 1.1)));
		pigment = mix(pigment,flag,road * span * (.63 + .17 * grit));
		// A raised circular parade ground beneath the keep. Leave the
		// surrounding pavement plain so a new breach stays legible.
		float plaza = length(p);
		float ring = abs(plaza - 4.65);
		float spoke = abs(fract(atan(p.y, p.x + 0.0001) * 3.81972) - 0.5);
		float arch = 1.0 - smoothstep(0.46, 0.55, ring);
		stone += 0.12 * (1.0 - smoothstep(1.0, 7.0, plaza));
		stone -= 0.19 * (1.0 - smoothstep(0.06, 0.21, abs(ring - 0.53)));
		stone = mix(stone, 0.94 - 0.18 * smoothstep(0.4, 0.5, spoke) + fleck * 0.065, arch);
		vec3 square = mix(ink,vec3(.76,.78,.76),.29) * stone;
		float brass = 1. - smoothstep(.025,.128,abs(ring - .34));
		brass += (1. - smoothstep(.05,.14,spoke)) * arch * .55;
		square = mix(square,vec3(.97,.78,.45),.62 * brass);
		pigment = mix(pigment,square,court);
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
