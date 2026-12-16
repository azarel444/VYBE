#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
// Electric Storm: horizontally rolling storm shelf, directional rain,
// occasional jagged cloud-to-ground bolts. No space particles or plasma rims.
float noise2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);}
float cloud(vec2 q){return .57*noise2(q)+.28*noise2(q*2.06+7.3)+.10*noise2(q*4.21+3.7);}
float boltX(float y,float seed){
  return (noise2(vec2(y*12.,seed))-.5)*.19+(noise2(vec2(y*35.,seed+5.))-.5)*.075;
}
float lineGlow(float d,float w){return exp(-d/max(w,.001))+.25*exp(-d/.025);}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  float aspect=uSize.x/max(uSize.y,1.);
  vec2 p=(uv-.5)*vec2(aspect,1.);
  float t=uTime;
  float cycle=floor(t/4.8), age=mod(t,4.8);
  float seed=cycle+15.;
  float origin=(hash(vec2(seed,7.))-.5)*aspect*.76;
  // Smooth attack and decay; no full-screen strobe.
  float strike=smoothstep(.02,.15,age)*(1.-smoothstep(.21,.70,age));
  float x=p.x-origin;
  float local=exp(-x*x*5.)*strike;
  vec2 q=vec2(p.x*3.1-t*.38,uv.y*8.2);
  float n=cloud(q), n2=cloud(q*1.38+vec2(t*.15,7.));
  float shelf=.35+.13*(n-.5)+.06*sin(p.x*6.-t*.64);
  float top=1.-smoothstep(shelf-.10,shelf+.20,uv.y);
  float low=1.-smoothstep(.33,.75,uv.y);
  vec3 c=vec3(.009,.012,.023)+uB*(.025+.045*low);
  c+=mix(vec3(.13,.15,.19),uB,.40)*top*(.24+.65*n);
  c+=mix(vec3(.22,.24,.29),uA,.45)*top*max(0.,n2-n*.76)*(.35+local*1.5);
  // Distinct dark low sky below the solid storm shelf.
  c+=mix(uC,vec3(.75,.82,1.),.45)*local*top*(.08+.30*n2);
  float y=clamp((uv.y-.19)/.79,0.,1.);
  float mainX=boltX(y,seed)+y*(hash(vec2(seed,4.))-.5)*.36;
  float mask=smoothstep(.19,.25,uv.y)*(1.-smoothstep(.87,.99,uv.y));
  float b=lineGlow(abs(x-mainX),.0034)*mask;
  float f1=clamp((y-.29)/.48,0.,1.);
  float f2=clamp((y-.53)/.34,0.,1.);
  float bx1=boltX(.29,seed)+.29*(hash(vec2(seed,4.))-.5)*.36-f1*.30+boltX(f1,seed+11.)*.55*f1;
  float bx2=boltX(.53,seed)+.53*(hash(vec2(seed,4.))-.5)*.36+f2*.24+boltX(f2,seed+21.)*.45*f2;
  b+=lineGlow(abs(x-bx1),.0023)*smoothstep(.29,.32,y)*(1.-smoothstep(.67,.77,y))*.70;
  b+=lineGlow(abs(x-bx2),.0018)*smoothstep(.53,.56,y)*(1.-smoothstep(.80,.87,y))*.55;
  c+=mix(uC,vec3(.94,.96,1.),.75)*b*strike*1.5;
  // Slanting rain streaks, independently descending, not rising sparks.
  vec2 rain=vec2((p.x+uv.y*.19)*72.,uv.y*15.-t*7.3);
  vec2 rid=floor(rain), rf=fract(rain)-.5;
  float rh=hash(rid+11.);
  float streak=(1.-smoothstep(.025,.10,abs(rf.x)))*(1.-smoothstep(.10,.47,abs(rf.y)));
  c+=mix(vec3(.55,.62,.75),uC,.25)*streak*step(.76,rh)*(.10+.14*local);
  c*=1.+.08*clamp(uBass,0.,1.);
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.35),1.);
}
