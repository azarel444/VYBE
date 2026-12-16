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

float metalHeight(vec2 p,float t){
  vec2 q=p+vec2(.25*sin(p.y*3.3+t*.55),.24*cos(p.x*3.1-t*.43));
  q+=.13*vec2(sin(q.y*7.-q.x*2.1+t*.42),cos(q.x*5.5+q.y*1.8-t*.36));
  return .68*sin(q.x*4.2+q.y*2.5+t*.44)+.35*cos(q.y*6.1-q.x*1.8-t*.32)
    +.16*sin(q.x*10.3+q.y*7.2+t*.29)+.07*cos(q.y*19.-q.x*9.-t*.51);
}
vec3 scene(vec2 uv,vec2 p,float t){
  // Advect the entire metal surface through rolling folds, not just reflections.
  vec2 q=p*1.15+vec2(t*.16,-t*.095);
  q+=vec2(.16*sin(p.y*4.5-t*.75),.12*cos(p.x*3.8+t*.61));
  t*=1.8;
  float e=.004;
  float a=metalHeight(q+vec2(e,0),t)-metalHeight(q-vec2(e,0),t);
  float b=metalHeight(q+vec2(0,e),t)-metalHeight(q-vec2(0,e),t);
  vec3 n=normalize(vec3(-a/(2.*e)*.33,-b/(2.*e)*.33,1.));
  vec3 r=reflect(vec3(0,0,-1),n);
  float f=dot(r,normalize(vec3(.4,-.65,.7)));
  float g=dot(r,normalize(vec3(-.65,.35,.5)));
  float stripe=sin(r.x*5.5+r.y*3.8+.8*r.z+.32*sin(t*.51));
  float soft=pow(max(0.,stripe),3.);
  float rim=pow(max(0.,stripe),32.);
  float spec=pow(max(0.,f),28.)+pow(max(0.,g),22.);
  vec3 c=uC*(.045+.19*max(r.z,0.))+uB*(.23*soft+.38*pow(max(0.,f),4.));
  c+=uA*(.82*rim+1.45*spec)+uB*.14*pow(max(0.,g),4.);
  return c+uA*.10*sq(1.-n.z);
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
