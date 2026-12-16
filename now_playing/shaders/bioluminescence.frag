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
  // Transport the luminous current through a changing organic flow field.
  vec2 q=p+vec2(.18*sin(p.y*5.+t*.86)-t*.11,.15*cos(p.x*5.-t*.79));
  float x=q.x;
  vec3 c=vec3(.002,.009,.023)+uB*.035*fbm(q*4.+t*.04);
  for(int i=0;i<9;i++){
    float j=float(i);
    float line=.24*sin(x*3.8-t*1.05)+.12*sin(x*8.5+t*.83+j*.35)
      +.095*sin(x*13.-t*.67+j*.62)+(j-4.)*.022;
    float d=abs(q.y-line),soft=exp(-d*(13.+j*.8)),fiber=exp(-d*(105.+j*7.));
    float node=pow(.5+.5*sin(x*20.-t*4.6+j*1.9),4.);
    vec3 tint=mix(uB,uA,.5+.5*sin(x*2.+j*.4));
    c+=tint*(soft*.065+fiber*(.12+.48*node))+uC*fiber*node*.24;
  }
  vec2 dust=q+vec2(t*.085,-t*.11);
  return c+stars(dust,56.,.87)*uA*.60+stars(dust*1.16+vec2(5.,9.),115.,.95)*uB*.5;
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
