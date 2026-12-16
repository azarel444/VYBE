#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;

// A turbulent thunderhead bank, lit by recurring branching discharges.
// No rain, stars or particle field. Lightning is the dominant structure.
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float noise2(vec2 p){
  vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
  return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float cloud(vec2 p){
  float v=.55*noise2(p);
  p=mat2(.92,.39,-.39,.92)*p*2.07+vec2(3.4,7.2);
  v+=.27*noise2(p);
  p=mat2(.83,-.56,.56,.83)*p*2.13+vec2(5.2,2.4);
  v+=.13*noise2(p);
  v+=.055*noise2(p*2.03+8.4);
  return v;
}
float jag(float f,float seed,float len){
  // Linear interpolation between randomly displaced vertices yields actual
  // angular lightning segments, with smaller jagged subsegments.
  float segments=clamp(len*19.,4.,15.);
  float x=f*segments, y=f*segments*3.;
  float h=mix(hash(vec2(floor(x),seed)),hash(vec2(floor(x)+1.,seed)),fract(x))-.5;
  float h2=mix(hash(vec2(floor(y),seed+8.)),hash(vec2(floor(y)+1.,seed+8.)),fract(y))-.5;
  return (h*.22+h2*.065)*clamp(len*1.8,.28,1.)*sin(3.141593*clamp(f,0.,1.));
}
vec2 bolt(vec2 p,vec2 a,vec2 b,float seed,float reach,float width){
  vec2 d=b-a;
  float f=dot(p-a,d)/max(dot(d,d),.0001);
  vec2 n=normalize(vec2(-d.y,d.x));
  float r=abs(dot(p-a,n)-jag(f,seed,length(d)));
  float mask=smoothstep(-.012,.018,f)*(1.-smoothstep(reach-.05,reach,f));
  return vec2(exp(-r/width),exp(-r/.042))*mask;
}
float envelope(float age,float end){
  return smoothstep(0.,.22,age)*(1.-smoothstep(end-.65,end,age));
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  float aspect=uSize.x/max(uSize.y,1.);
  vec2 p=(uv-.5)*vec2(aspect,1.);
  float t=uTime;
  // The bank travels sideways with changing roiling structures.
  vec2 q=vec2(p.x*3.0-t*.31,p.y*3.7+t*.09);
  vec2 warp=vec2(cloud(q*.82+vec2(7.,2.)),cloud(q*.82+vec2(11.,8.)));
  q+=(warp-.5)*1.5;
  float n=cloud(q);
  float shade=cloud(q+vec2(-.17,-.21));
  float texture=cloud(q*2.1+vec2(5.,7.));
  float bank=smoothstep(.22,.74,n+.13*(.52-uv.y));
  float relief=clamp(.50+2.6*(n-shade),0.,1.);
  float back=cloud(vec2(p.x*2.1+t*.12,p.y*2.8-t*.04)+8.);
  float cycle=floor(t/3.65),age=mod(t,3.65);
  float seed=cycle+33.;
  float flip=step(.5,hash(vec2(seed,1.)))*2.-1.;
  float x0=(hash(vec2(seed,2.))-.5)*aspect*.75;
  vec2 a=vec2(x0,-.52);
  vec2 b=vec2(x0+flip*.29*min(1.,aspect),-.09);
  vec2 e=vec2(x0-flip*.11*min(1.,aspect),.52);
  float strike=envelope(age,2.10);
  float reach=clamp(age*1.85,0.,1.02);
  vec2 l=bolt(p,a,b,seed,min(reach*2.,1.02),.0045);
  l+=bolt(p,b,e,seed+4.,clamp(reach*2.-1.,0.,1.02),.0040);
  // Branches originate exactly at the endpoints of the main trunk.
  vec2 k=b+vec2(flip*.26*min(1.,aspect),.16);
  l+=bolt(p,b,k,seed+9.,clamp(reach*2.-.86,0.,1.02),.0030)*.82;
  l+=bolt(p,k,k+vec2(flip*.17*min(1.,aspect),.18),seed+11.,clamp(reach*2.-1.1,0.,1.02),.0025)*.61;
  l+=bolt(p,b,b+vec2(-flip*.44*min(1.,aspect),.23),seed+19.,clamp(reach*2.-.75,0.,1.02),.0027)*.71;
  // A second lateral cloud-to-cloud bolt echoes the primary discharge.
  float age2=mod(t+1.8,3.65);
  float strike2=envelope(age2,1.55)*.58;
  vec2 aa=vec2(-aspect*.50,-.20+.09*sin(cycle));
  vec2 bb=vec2(aspect*.06,-.10);
  vec2 cc=vec2(aspect*.50,-.32);
  float reach2=clamp(age2*1.6,0.,1.02);
  vec2 l2=bolt(p,aa,bb,seed+41.,min(reach2*2.,1.02),.0033);
  l2+=bolt(p,bb,cc,seed+43.,clamp(reach2*2.-1.,0.,1.02),.0031);
  l2+=bolt(p,bb,bb+vec2(.11,.31),seed+47.,clamp(reach2*2.-.7,0.,1.02),.0026)*.7;
  vec2 energy=l*strike+l2*strike2;
  float diffuse=(exp(-dot(p-b,p-b)*5.5)*strike+exp(-dot(p-bb,p-bb)*4.5)*strike2);
  vec3 c=vec3(.012,.016,.026)+mix(vec3(.13,.15,.22),uB,.40)*back*.38;
  c+=mix(vec3(.16,.18,.22),uA,.43)*bank*(.20+.50*relief)*(.62+.38*texture);
  c=mix(c,c*.32,smoothstep(.56,.89,n)*(.44-.25*relief));
  c+=mix(uB,vec3(.45,.57,.80),.48)*diffuse*bank*(.28+.45*relief);
  c+=mix(uC,vec3(.80,.88,1.),.50)*energy.y*.45;
  c+=mix(uC,vec3(1.),.82)*energy.x*1.85;
  c*=1.+.10*clamp(uBass,0.,1.);
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.25),1.);
}
