shader_type canvas_item;
render_mode unshaded;

// The aerial plate is filtered. The simulation's one-texel-per-cell
// ownership mask is always nearest, including a one-cell counterattack.
uniform sampler2D landscape : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D masonry : source_color, filter_linear_mipmap, repeat_disable;
varying vec2 ground_uv;

void vertex() {
	// Keep the baked afternoon light in screen space when changing seats.
	mat2 board = mat2((CANVAS_MATRIX * MODEL_MATRIX)[0].xy, (CANVAS_MATRIX * MODEL_MATRIX)[1].xy);
	ground_uv = mat2(normalize(board[0]), normalize(board[1])) * (UV-0.5) + 0.5;
}

float hash(vec2 p) {
	return fract(52.982 * fract(dot(p, vec2(0.06711,0.005837))));
}

void fragment() {
	if (textureSize(TEXTURE, 0).x == 72) {
		vec2 p = (UV - 0.5) * 72.0;
		vec3 terrain = texture(landscape,ground_uv).rgb;
		vec3 ink = COLOR.rgb;
		float lum = dot(terrain,vec3(0.25,0.64,0.11));
		// Keep the rock faces and forest shadows, lay colour into midtones.
		vec3 land = (terrain-0.42)*1.18+0.39;
		vec2 local = fract(UV*72.0)-0.5;
		vec2 step_uv = sign(local)/72.0;
		vec4 dx = texture(TEXTURE,UV+vec2(step_uv.x,0.0))-COLOR;
		vec4 dy = texture(TEXTURE,UV+vec2(0.0,step_uv.y))-COLOR;
		vec2 border = step(vec2(0.00001),vec2(dot(dx,dx),dot(dy,dy)));
		vec2 inner = smoothstep(vec2(0.04),vec2(0.44),abs(local))*border;
		float seam = max(inner.x,inner.y);
		vec2 lip = smoothstep(vec2(0.35),vec2(0.50),abs(local))*border;
		float rim = max(lip.x,lip.y);
		vec3 pigment = clamp((ink-0.45)*1.38+0.45,0.0,1.0);
		float chroma = max(max(ink.r,ink.g),ink.b)-min(min(ink.r,ink.g),ink.b);
		float flag = smoothstep(0.10,0.19,chroma);
		float mid = 1.0-abs(2.0*lum-1.0);
		vec3 shade = mix(land,vec3(lum),0.22);
		shade = mix(shade,vec3(lum*0.70+0.13)*vec3(0.88,0.96,1.04),1.0-flag);
		vec3 cloth = pigment*(0.13+lum*1.62)+0.03;
		vec3 final_land = mix(shade,cloth,0.13+0.23*mid+seam*0.50);
		// Keep forest shadows cool and sunlight warm across faction lines.
		final_land += mix(vec3(-0.016,0.002,0.035),vec3(0.060,0.027,-0.012),smoothstep(0.21,0.72,lum));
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
		floor_color *= 1.0 - 0.30*smoothstep(5.7,7.8,plaza);
		vec2 plinth = (ground_uv-0.5)*72.0/9.5;
		vec4 base = texture(masonry,(vec2(939.0,929.0)+clamp(plinth,vec2(-0.48),vec2(0.48))*574.0)/1254.0);
		float mask = 1.0-smoothstep(0.457,0.48,length(plinth));
		floor_color = mix(floor_color,base.rgb*(0.79+0.28*pigment),mask*base.a*(0.98-0.68*seam));
		final_land = mix(final_land,floor_color,court);
		COLOR.rgb = final_land*(1.0-0.24*rim);
	}
}
