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

vec3 scene(vec2 uv,vec2 p,float t){
  // Continuous faceted rotation and translation; light travels independently.
  vec2 q=rot(.15+t*.23+.13*sin(t*.62))*p*(2.9+.32*sin(t*.56))
    +vec2(t*.19+.26*sin(t*.68),.32*cos(t*.49));
  vec2 g=vec2(q.x+q.y*.57735,q.y*1.1547),cell=floor(g),f=fract(g);
  float flip=step(1.,f.x+f.y);vec2 b=flip>.5?1.-f:f;
  vec3 bary=vec3(b,1.-b.x-b.y);
  float edge=min(bary.x,min(bary.y,bary.z)),vertex=1.-max(bary.x,max(bary.y,bary.z));
  float seed=hash(cell+flip*vec2(13.,7.)),face=.5+.5*sin(seed*12.+t*.83);
  vec3 tint=mix(uA,uB,face);
  vec3 c=vec3(.005,.009,.027)+tint*(.045+.12*face)*(.5+.5*bary.x);
  float white=exp(-edge*130.),flare=exp(-vertex*23.);
  float dispersion=exp(-sq((edge-.029)/.025));
  vec3 split=mix(uC,uA,smoothstep(.004,.06,edge));
  c+=tint*white*.48+split*dispersion*.46+vec3(1.)*flare*(.45+.52*face);
  for(int i=0;i<3;i++){
    float j=float(i),ang=j*1.047+t*(.19+j*.06)+.26*sin(t*.72+j);
    vec2 v=rot(ang)*p;float d=abs(v.y-.29*sin(t*.84+j*3.));
    c+=mix(uA,uC,j*.5)*exp(-d*32.)*.32+uB*exp(-d*7.)*.06;
  }return c;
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
