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
  vec3 c=vec3(.003,.008,.023)+uC*.015*(1.-uv.y);
  c+=stars(p+vec2(t*.004,0),95.,.94)*vec3(.52,.65,.92)*.68;
  c+=stars(p*1.13+vec2(17.,t*.003),162.,.975)*uA*.27;
  for(int i=0;i<4;i++){
    float j=float(i),x=p.x*(1.1+j*.13)-t*(.12+j*.025);
    float sway=.075*sin(t*.92+j*1.9);
    float edge=.10-j*.125+sway+.20*sin(x*3.5+t*.68+j*1.7)
      +.105*sin(x*7.-t*.81+j*2.3)+.048*cos(x*13.+t*.48);
    float d=edge-p.y,height=.25+.13*sin(x*3.+j+t*.61);
    float folds=.38+.62*pow(.5+.5*sin(x*52.+4.*sin(x*9.+t*.86+j)),1.8);
    float curtain=smoothstep(-.025,.013,d)*exp(-max(d,0.)/max(height,.09));
    float rim=exp(-abs(d)*92.),upper=smoothstep(.03,.27,d);
    float fade=.45+.55*noise2(vec2(x*3.+j*8.,t*.36+j));
    vec3 base=mix(uA,uC,.45+.36*sin(x*2.+j));
    c+=(mix(base,uB,upper)*curtain*folds*.63+base*rim*.94)*fade/(1.+j*.38);
    c+=uB*exp(-abs(d)*11.)*.035;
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
