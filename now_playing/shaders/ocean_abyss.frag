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
  float depth=uv.y;
  vec3 c=mix(vec3(.003,.009,.026),uB*.22,exp(-depth*4.5));
  float surface=.13+.042*sin(p.x*6.+t*1.05)+.026*sin(p.x*13.-t*.82);
  float sd=uv.y-surface;vec2 q=vec2(p.x*7.,sd*28.);
  float wave=fbm(q+vec2(t*.75,t*.38)),crest=exp(-abs(wave-.5)*25.);
  c+=uA*crest*exp(-abs(sd)*18.)*.84+uC*crest*exp(-abs(sd)*37.)*.42;
  float waterline=smoothstep(-.01,.04,sd);
  for(int i=0;i<8;i++){
    float j=float(i),origin=(j-3.5)*.20+.17*sin(t*.72+j*2.1);
    float slope=.34*sin(j*2.7+t*.48),d=abs(p.x-origin-sd*slope);
    float width=.026+max(sd,0.)*(.07+.019*j);
    float beam=exp(-pow(d/max(width,.01),1.7));
    float flutter=.36+.64*sq(.5+.5*sin(p.x*17.+j+t*1.28));
    c+=mix(uA,uC,j/9.)*beam*waterline*exp(-max(sd,0.)*3.1)*flutter*.33;
  }
  return c+stars(p+vec2(t*.055,-t*.067),67.,.91)*uA*.27;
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
