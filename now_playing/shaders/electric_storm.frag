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
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float noise2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1,1)),f.x),f.y);}
mat2 rot(float a){float s=sin(a),c=cos(a);return mat2(c,s,-s,c);}
float fbm(vec2 p){float v=0.,a=.52;for(int i=0;i<5;i++){v+=noise2(p)*a;p=rot(.53)*p*2.03+vec2(7.2,3.6);a*=.49;}return v;}
float stars(vec2 p,float scale,float threshold){vec2 g=p*scale,id=floor(g),f=fract(g)-.5;float h=hash(id+13.);vec2 o=(vec2(hash(id+5.),hash(id+9.))-.5)*.72;float d=length(f-o);return step(threshold,h)*(exp(-d*d*190.)+.12*exp(-d*d*23.));}

float bolt(vec2 p,vec2 start,vec2 end,float seed){
  vec2 d=end-start;float f=clamp(dot(p-start,d)/dot(d,d),0.,1.);
  float wig=(noise2(vec2(f*21.,seed))-.5)*.075+(noise2(vec2(f*60.,seed+7.))-.5)*.031;
  vec2 n=normalize(vec2(-d.y,d.x));
  float dist=length(p-(start+d*f+n*wig*sin(f*PI)));
  return exp(-dist*550.)+exp(-dist*65.)*.40+exp(-dist*16.)*.08;
}
vec3 scene(vec2 uv,vec2 p,float t){
  vec2 q=p*3.8+vec2(t*.027,t*.017);
  float n=fbm(q+vec2(fbm(q*.8+5.),fbm(q*.8+14.))*1.5);
  float detail=fbm(q*2.2+vec2(9.,2.));
  float clouds=smoothstep(.27,.72,n),ridge=pow(clamp(1.-abs(n-.49)*4.2,0.,1.),3.);
  // Restrained illumination, no abrupt full-screen flashes.
  float pulse=.18+.82*pow(.5+.5*sin(t*.49),9.);
  vec2 start=vec2(.27*sin(t*.14),-.28),mid=start+vec2(-.14,.24);
  float light=exp(-dot(p-start,p-start)*6.)*.7+exp(-dot(p-mid,p-mid)*9.)*.4;
  vec3 c=vec3(.004,.007,.019)+uB*(clouds*.18+ridge*.11);
  c+=uA*ridge*light*(.10+.48*pulse)*(.45+.55*detail);
  c+=uC*pow(ridge,3.)*light*pulse*.23;
  float bolts=bolt(p,start,mid,3.)+bolt(p,mid,vec2(-.38,.56),8.)
    +.60*bolt(p,mid,vec2(.43,.20),13.)+.42*bolt(p,start,vec2(-.66,-.08),18.);
  return c+mix(uA,uC,.55)*bolts*pulse*1.1;
}
void main(){
  vec2 uv=FlutterFragCoord().xy/uSize;
  vec2 p=vec2((uv.x-.5)*uSize.x/uSize.y,uv.y-.5);
  vec3 col=scene(uv,p,uTime);
  float vignette=1.-.25*smoothstep(.28,.73,length((uv-.5)*vec2(1.,.83)));
  col=max(col,vec3(0.))*vignette*(1.+.16*clamp(uBass,0.,1.));
  col=1.-exp(-col*1.35);
  fragColor=vec4(pow(clamp(col,0.,1.),vec3(.94)),1.);
}
