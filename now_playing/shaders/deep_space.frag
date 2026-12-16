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
  // Steady camera travel plus rolling nebula deformation and star parallax.
  vec2 q=rot(.09*sin(t*.23))*p*2.7+vec2(t*.26,-t*.14);
  vec2 warp=vec2(fbm(q+vec2(2.1,t*.22)),fbm(q+vec2(8.2-t*.17,3.7+t*.09)));
  vec2 r=q+(warp-.5)*2.8;
  float a=fbm(r*1.3+vec2(-t*.09,t*.19));
  float b=fbm(r*2.7+vec2(12.4+t*.31,9.1-t*.15));
  float lane=exp(-sq((p.y+.39*p.x+.25*sin(p.x*4.+t*.40))/.35));
  float mass=smoothstep(.26,.72,a)*lane;
  float filament=pow(clamp(1.-abs(a-.49)*4.7,0.,1.),5.)*smoothstep(.33,.66,b)*lane;
  float voids=1.-smoothstep(.48,.75,fbm(r*1.7+vec2(4.,5.)));
  vec3 tint=mix(uA,uB,smoothstep(-.65,.65,p.x+.20*sin(r.y*2.)));
  vec3 c=vec3(.004,.003,.019)+tint*mass*voids*.70+uC*filament*.52;
  c+=mix(tint,vec3(1.),.5)*pow(filament,3.)*1.25;
  c+=stars(p+vec2(t*.032,-t*.014),83.,.945)*vec3(.75,.82,1.)*.85;
  c+=stars(p*1.2+vec2(t*.085,13.-t*.035),175.,.985)*uC*.6;
  return c;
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
