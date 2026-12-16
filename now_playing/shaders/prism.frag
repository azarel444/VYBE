#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
const float PI=3.14159265359;
float sq(float x){return x*x;}
vec2 direction(float a){return vec2(cos(a),sin(a));}
vec3 opticalRay(vec2 r,float a,float power,float spread){
  vec2 axis=direction(a),normal=vec2(-axis.y,axis.x);
  float x=dot(r,axis),y=dot(r,normal),z=max(x,0.);
  float gate=smoothstep(-.016,.025,x)*exp(-z*.67);
  // Wavelengths diverge from the SAME point, not along polygon outlines.
  float separation=z*spread;
  float w=.0035+z*.007;
  vec3 spectral=vec3(exp(-sq((y+separation)/w)),exp(-sq(y/w)),exp(-sq((y-separation)/w)));
  float core=exp(-sq(y/(.004+z*.009)))*exp(-z*5.);
  vec3 haze=vec3(exp(-sq((y+separation)/(.019+z*.022))),exp(-sq(y/(.019+z*.022))),exp(-sq((y-separation)/(.019+z*.022))));
  return power*gate*(spectral*1.06+vec3(core)*.38+haze*.085);
}
vec3 glassFan(vec2 r,float a,float opening,vec3 tint,float intensity){
  vec2 axis=direction(a),normal=vec2(-axis.y,axis.x);
  float x=dot(r,axis),y=dot(r,normal),z=max(x,0.);
  float width=.006+z*opening;
  float f=y/width;
  // Broad filled transparent facet: one soft face and one sharp optical break.
  float face=smoothstep(-1.04,-.91,f)*(1.-smoothstep(.84,1.02,f));
  float sheen=exp(-sq((f+.53)/.52));
  float gate=smoothstep(-.008,.035,x)*exp(-z*.85);
  vec3 cool=mix(tint,vec3(.38,.53,.91),.28);
  return intensity*gate*face*(cool*(.13+.50*sheen)+vec3(.33,.22,.53)*(.16+.14*f));
}
vec3 refraction(vec2 r,float angle,float strength,vec3 tint,float seed){
  float d=length(r);
  vec3 c=glassFan(r,angle+.39,.61,tint,strength*.63);
  c+=glassFan(r,angle-1.03,.40,mix(tint,uB,.46),strength*.42);
  c+=glassFan(r,angle+2.50,.46,mix(tint,uC,.25),strength*.24);
  c+=opticalRay(r,angle,strength,.036);
  c+=opticalRay(r,angle+1.08,strength*.70,.023);
  c+=opticalRay(r,angle+2.76,strength*.56,.027);
  c+=opticalRay(r,angle-1.27,strength*.39,.014);
  // Diffraction star at the actual focal point, with a bright white center.
  vec2 axis=direction(angle+.22),normal=vec2(-axis.y,axis.x);
  float x=abs(dot(r,axis)),y=abs(dot(r,normal));
  float flare=exp(-x*13.-y*125.)+exp(-x*115.-y*16.);
  c+=strength*(vec3(1.)*(2.5*exp(-d*d*3600.)+.55*flare)
      +tint*(.78*exp(-d*d*105.)+.15*exp(-d*d*12.)));
  return c;
}
void main(){
  vec2 uv=FlutterFragCoord().xy/uSize;
  float aspect=uSize.x/uSize.y;
  vec2 p=vec2((uv.x-.5)*aspect,uv.y-.5);
  float t=uTime;
  vec3 c=vec3(.003,.006,.021)+uB*.035*exp(-dot(p,p)*2.);
  // Three prominent asymmetric optical intersections, plus a softer deep light.
  vec2 n0=vec2(aspect*(-.25+.055*sin(t*.47)), -.16+.065*cos(t*.59));
  vec2 n1=vec2(aspect*(.015+.075*sin(t*.39+1.)), .035+.075*cos(t*.53+2.));
  vec2 n2=vec2(aspect*(.31+.045*sin(t*.42+3.)), .29+.070*cos(t*.43+1.));
  c+=refraction(p-n0,-.83+.40*sin(t*.63),1.05,mix(uA,vec3(.32,.56,1.),.30),0.);
  c+=refraction(p-n1,-.36+.48*sin(t*.51+1.5),.83,mix(uB,vec3(.50,.34,1.),.24),1.);
  c+=refraction(p-n2,-1.12+.43*cos(t*.57),1.12,mix(uC,vec3(.95,.42,.74),.49),2.);
  vec2 deep=p-vec2(aspect*(-.37+.06*sin(t*.28)),.12+.08*sin(t*.36));
  c+=glassFan(deep,-.22+.35*sin(t*.43),.27,uA,.28);
  c+=uA*.24*exp(-dot(deep,deep)*70.);
  c*=1.+.12*clamp(uBass,0.,1.);
  c=1.-exp(-max(c,vec3(0.))*1.35);
  fragColor=vec4(pow(clamp(c,0.,1.),vec3(.94)),1.);
}
