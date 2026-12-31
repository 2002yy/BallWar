shader_type canvas_item;
render_mode unshaded;

// Coastline distances are fractions of the board width, independent of
// source resolution. The simulation clock freezes the breaking waves.
uniform float seconds = 0.0;

void fragment() {
	vec2 p = (UV - 0.5) * 72.0;
	vec2 d = abs(p);
	float distance_to_land = max(d.y,dot(d,vec2(0.8660254,0.5))) - 31.18;
	float choppy = sin(3.25*p.x + p.y) * sin(2.48*p.y - p.x);
	float surf = distance_to_land + choppy*0.25 + sin(1.4*p.x-1.2*p.y)*0.22;
	float tide = sin(surf*4.4 + 2.0*seconds + sin(p.x*1.8+p.y*0.5));
	float foam = smoothstep(0.2,0.96,tide+choppy*0.42);
	float fringe = 1.0-smoothstep(0.55,2.3,surf);
	vec3 sea = COLOR.rgb;
	float glint = smoothstep(0.43,0.88,sea.g);
	sea += vec3(0.012,0.19,0.14)*(1.0-smoothstep(0.5,5.0,surf));
	sea = mix(sea,vec3(0.78,0.96,0.94),fringe*(0.18+foam*0.54));
	sea *= 0.55+0.45*smoothstep(0.0,0.48,distance_to_land);
	COLOR.rgb = sea * 0.75 + glint*0.038*sin(seconds*2.0+p.y*4.5);
}
