shader_type canvas_item;
render_mode unshaded;

// One local quad per confirmed change. Time is client animation time,
// independent of the simulation tick, pause and resolution.
uniform float age;
uniform float salt;
uniform float power;

float hash(vec2 p) {
	vec3 a = fract(vec3(p.xyx) * vec3(.1031,.103,.0973));
	a += dot(a,a.yzx + 33.33);
	return fract((a.x + a.y)*a.z);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = smoothstep(vec2(0.),vec2(1.),fract(p));
	return mix(mix(hash(i),hash(i + vec2(1.,0.)),f.x),
		mix(hash(i + vec2(0.,1.)),hash(i + 1.),f.x),f.y);
}

void fragment() {
	vec2 p = UV * 2. - 1.;
	float t = age;
	float r = length(p);
	float pixel = max(fwidth(r), .008);
	float expansion = 1. - exp(-10. * t);
	float angle = atan(p.y,p.x + .00001);
	// Advect a coarse plume and a second octave of glowing fragments upwards.
	vec2 v = p + vec2(-.09,.30) * t * power;
	vec2 flow = v * (6. - 2. * expansion) + vec2(salt,t*1.7);
	float cloud = noise2(flow) * .64 + noise2(flow * 2.36 + t) * .25
		+ noise2(flow * 5.7) * .11;
	float edge = length(v) + .32 * (cloud - .5) + .035*sin(angle*7. + salt);
	float envelope = .095 + (.24 + .16*power) * expansion;
	float body = 1. - smoothstep(envelope - .07,envelope + .025,edge);
	float heat = 1.14 - t*1.59 - edge/(envelope + .05) * .73 + (cloud - .5)*.76;
	float flame = smoothstep(.07,.31,heat);
	vec3 hot = mix(vec3(.67,.13,.045),vec3(1.,.53,.065),smoothstep(.07,.44,heat));
	hot = mix(hot,vec3(1.,.96,.63),smoothstep(.4,.72,heat));
	vec3 smoke = mix(vec3(.095,.086,.11),vec3(.51,.45,.42),cloud);
	smoke += vec3(.30,.13,.04)*smoothstep(-.14,.2,heat);
	float opacity = body * mix(.61*power,1.,flame) * (1. - smoothstep(.40,.97,t));
	vec3 pigment = mix(smoke,hot,flame);
	// Separate expanding pressure front and hot core, both shorter than the smoke.
	float front = abs(r - .85*(1. - exp(-5.*t)));
	float ring = (1. - smoothstep(.005,.021+pixel,front)) * (1. - smoothstep(.04,.43,t));
	float glow = (1. - smoothstep(.0,.75,r)) * (1. - smoothstep(.08,.52,t));
	float flash = (1. - smoothstep(.0,.35,r)) * (1. - smoothstep(.0,.16,t));
	// Each angular sector contains one ballistic ember with its own travel,
	// streak length and lifetime. Gravity bends the bank down as it cools.
	vec2 ember = p - vec2(0.,.33*t*t);
	float dist = length(ember);
	float sector = (atan(ember.y,ember.x + .00001)/TAU + .5) * 22.;
	float random = hash(vec2(floor(sector),salt));
	float aim = abs(fract(sector) - (.18 + .64*random)) * dist * TAU/22.;
	float reach = (.47 + random*.52) * (1. - exp(-6.*t));
	float spark = (1. - smoothstep(.004,.009+pixel,aim)) *
		(1. - smoothstep(.01,.045+random*.09,abs(dist-reach))) *
		(1. - smoothstep(.19,.45+.41*random,t)) * smoothstep(.08,.26,dist);
	spark *= .52 + .48 * random;
	vec3 light = vec3(1.,.56,.14) * glow * .44 + vec3(1.,.88,.54) * (spark + flash + ring*.5);
	float alpha = max(opacity,max(spark,max(.49*ring,.58*glow)));
	vec3 rgb = pigment*opacity + light;
	COLOR = vec4(rgb / max(alpha,.001), alpha * (1. - smoothstep(.90,.998,r)));
}
