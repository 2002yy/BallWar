shader_type canvas_item;
render_mode unshaded;

// The aerial plate is filtered. The simulation's one-texel-per-cell
// ownership mask is always nearest, including a one-cell counterattack.
uniform sampler2D landscape : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D masonry : source_color, filter_linear_mipmap, repeat_disable;
varying vec2 ground_uv;
uniform int field_grid = 0;

void vertex() {
	// Keep the baked afternoon light in screen space when changing seats.
	mat2 board = mat2((CANVAS_MATRIX * MODEL_MATRIX)[0].xy, (CANVAS_MATRIX * MODEL_MATRIX)[1].xy);
	ground_uv = mat2(normalize(board[0]), normalize(board[1])) * (UV-0.5) + 0.5;
}

float hash(vec2 p) {
	return fract(52.982 * fract(dot(p, vec2(0.06711,0.005837))));
}

void fragment() {
	int cells = field_grid > 0 ? field_grid : 72;
	if (textureSize(TEXTURE, 0) == ivec2(cells)) {
		vec2 p = (UV - 0.5) * 72.0;
		vec3 terrain = texture(landscape,ground_uv).rgb;
		vec3 ink = COLOR.rgb;
		float lum = dot(terrain,vec3(0.25,0.64,0.11));
		// Compress local relief before tinting. Carry broad shadows through
		// each faction without stamping bright rock highlights onto shots.
		vec3 land = (terrain-0.42)*0.68+0.405;
		vec2 local = fract(UV*float(cells))-0.5;
		vec2 step_uv = sign(local)/float(cells);
		vec4 dx = texture(TEXTURE,UV+vec2(step_uv.x,0.0))-COLOR;
		vec4 dy = texture(TEXTURE,UV+vec2(0.0,step_uv.y))-COLOR;
		vec2 border = step(vec2(0.00001),vec2(dot(dx,dx),dot(dy,dy)));
		border *= 1.0 - abs(vec2(dx.a,dy.a));
		vec2 inner = smoothstep(vec2(0.04),vec2(0.44),abs(local))*border;
		float seam = max(inner.x,inner.y);
		vec2 lip = smoothstep(vec2(0.35),vec2(0.50),abs(local))*border;
		float rim = max(lip.x,lip.y);
		vec3 pigment = clamp((ink-0.45)*1.38+0.45,0.0,1.0);
		float chroma = max(max(ink.r,ink.g),ink.b)-min(min(ink.r,ink.g),ink.b);
		float flag = smoothstep(0.10,0.19,chroma);
		float mid = 1.0-abs(2.0*lum-1.0);
		vec3 shade = mix(land,vec3(0.405+0.68*(lum-0.42)),0.40);
		shade = mix(shade,vec3(lum*0.70+0.13)*vec3(0.88,0.96,1.04),1.0-flag);
		vec3 cloth = pigment*(0.54+0.92*lum)+0.015;
		vec3 final_land = mix(shade,cloth,0.31+0.12*mid+seam*0.47);
		// Keep forest shadows cool and sunlight warm across faction lines.
		final_land += mix(vec3(-0.012,0.002,0.024),vec3(0.028,0.013,-0.01),smoothstep(0.21,0.72,lum));
		// Keep light over the fortress. A soft falloff avoids a visible ring.
		final_land *= 1.0 - 0.16*smoothstep(10.0,35.0,length(p));
		if (field_grid > 0) {
			// Ordinary maps keep their own silhouette, walls and neutral cells.
			COLOR.rgb = mix(final_land, cloth, 0.16 * flag) * (1.0 - 0.31 * rim);
		} else {
			// Staggered, worn cobbles inside the real keep. A destroyed wall
			// has no baked shadow here. Its shadow is drawn with the live wall.
			float plaza = max(abs(p.x),abs(p.y));
			float court = 1.0-smoothstep(7.3,8.12,plaza+(lum-0.45)*1.3);
			vec2 block = p*vec2(0.63,1.20);
			block.x += 0.5*mod(floor(block.y),2.0);
			vec2 joints = abs(fract(block)-0.5);
			float mortar = smoothstep(0.39,0.50,max(joints.x,joints.y));
			float stone = 0.46+0.30*lum+0.15*(hash(floor(block))-0.5)-0.14*mortar;
			vec3 floor_color = mix(vec3(1.0,0.912,0.766),pigment,0.23+0.54*seam)*stone;
			// Warm the keep centre and deepen the foot of standing parapets.
			floor_color *= 1.06 - 0.39*smoothstep(5.2,7.65,plaza);
			vec2 plinth = (ground_uv-0.5)*72.0/9.5;
			vec4 base = texture(masonry,(vec2(939.0,929.0)+clamp(plinth,vec2(-0.48),vec2(0.48))*574.0)/1254.0);
			float mask = 1.0-smoothstep(0.457,0.48,length(plinth));
			floor_color = mix(floor_color,base.rgb*(vec3(0.98,0.91,0.78)+0.22*pigment),mask*base.a*(0.98-0.68*seam));
			final_land = mix(final_land,floor_color,court);
			// Soften only the outer half-cell. Never colour sea cells.
			vec2 d = abs(p);
			float shore = max(d.x,dot(d,vec2(0.5,0.8660254))) + 0.26*(lum-0.42);
			float wet = smoothstep(29.9,31.2,shore);
			final_land = mix(final_land,land*vec3(0.65,0.68,0.70),0.70*wet);
			COLOR.rgb = final_land*(1.0-0.31*rim);
			COLOR.a *= 1.0-smoothstep(30.64,31.54,shore);
		}
	}
}
