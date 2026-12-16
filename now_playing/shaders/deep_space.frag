#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;

// A flight through a luminous stellar nursery. Clouds occupy several
// independently moving depth layers; stars are accents, not the animation.
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float noise2(vec2 p){
  vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
  return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
mat2 rot(float a){float c=cos(a),s=sin(a);return mat2(c,s,-s,c);}
float fbm(vec2 p){
  float v=0.,a=.52;
  for(int i=0;i<4;i++){v+=a*noise2(p);p=rot(.46)*p*2.09+vec2(7.1,3.3);a*=.49;}
  return v;
}
vec3 hue(vec3 color,vec3 neutral,float strength){return mix(neutral,color,strength);}
vec3 starfield(vec2 p,float t,float scale,float speed,float seed,float brightness){
  vec2 g=(p+vec2(t*speed,-t*speed*.37))*scale+seed;
  vec2 id=floor(g),f=fract(g)-.5;
  float h=hash(id+seed),present=step(.925,h);
  vec2 d=f-(vec2(hash(id+4.),hash(id+13.))-.5)*.65;
  float r=dot(d,d);
  float core=exp(-r*mix(85.,310.,hash(id+9.)));
  float halo=exp(-r*21.)*.12;
  float twinkle=.75+.25*sin(t*.89+h*54.);
  vec3 tint=mix(vec3(.82,.90,1.),uC,hash(id+31.)*.42);
  return tint*(core+halo)*present*twinkle*brightness;
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  float aspect=uSize.x/max(uSize.y,1.);
  vec2 p=(uv-.5)*vec2(aspect,1.);
  float t=uTime;
  // Slow camera translation through a large diagonal nebula. The nearer
  // structures move faster and rotate around the view, independently.
  vec2 far=rot(.18*sin(t*.14))*p*2.5+vec2(-t*.085,t*.042);
  vec2 mid=rot(-.20-.17*sin(t*.18))*p*3.5+vec2(-t*.16,t*.072);
  vec2 near=rot(.13*cos(t*.23))*p*4.8+vec2(-t*.23,t*.12);
  float lane=exp(-pow((p.y+.37*p.x+.13*sin(p.x*3.-t*.23))/.47,2.));
  float farD=fbm(far);
  vec2 warp=vec2(fbm(mid*.89+vec2(4.3,2.)),fbm(mid*.89+vec2(11.6,7.)));
  vec2 q=mid+(warp-.5)*2.8;
  float gas=fbm(q),detail=fbm(q*2.5+vec2(8.,2.));
  float dust=fbm(near+vec2(1.2,6.));
  // Diffuse emissive gas, soft absorption and granular knots instead of
  // luminous contour lines. Neutral highlights hold up with dark album colors.
  float outer=smoothstep(.27,.66,farD)*(.42+.58*lane);
  float body=smoothstep(.24,.71,gas+detail*.12)*lane;
  float absorption=1.-.72*smoothstep(.43,.72,dust);
  float knots=pow(smoothstep(.39,.79,gas*.72+detail*.43),2.7)*lane;
  float pockets=exp(-dot(p-vec2(.25,-.09),p-vec2(.25,-.09))*4.2);
  vec3 dark=hue(uB,vec3(.026,.035,.085),.65);
  vec3 gasColor=mix(hue(uA,vec3(.16,.24,.38),.76),hue(uB,vec3(.16,.10,.30),.76),smoothstep(.25,.72,warp.x));
  vec3 c=vec3(.006,.007,.019)+dark*outer*.20;
  c+=gasColor*body*absorption*.78;
  c+=hue(uC,vec3(.65,.75,.91),.62)*knots*(.74+.40*pockets)*absorption;
  c+=mix(uC,vec3(.94,.91,.86),.62)*pow(knots,2.5)*.8;
  c+=starfield(far*.37,t,58.,.003,17.,.60)*(1.-body*.60);
  c+=starfield(p,t,88.,.021,42.,.85)*(1.-body*.22);
  c+=starfield(p,t,26.,.054,81.,1.1);
  c*=1.+.11*clamp(uBass,0.,1.);
  c*=1.-.20*smoothstep(.30,.83,length(uv-.5));
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.36),1.);
}
