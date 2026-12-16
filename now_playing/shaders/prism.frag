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

// Independent glass planes and refracted beams, NOT a repeating triangle grid.
float cross2(vec2 a,vec2 b){return a.x*b.y-a.y*b.x;}
float segmentDist(vec2 p,vec2 a,vec2 b){
  vec2 v=b-a;float h=clamp(dot(p-a,v)/max(dot(v,v),.00001),0.,1.);
  return length(p-a-v*h);
}
vec3 spectrum(float v){
  return .48+.52*cos(6.2831853*(v+vec3(.0,.33,.67)));
}
vec3 scene(vec2 uv,vec2 p,float t){
  vec3 c=vec3(.002,.003,.014)+uB*.022*exp(-dot(p,p)*2.);
  float spread=max(1.,uSize.x/uSize.y);
  for(int i=0;i<5;i++){
    float j=float(i),seed=j*2.39996;
    vec2 center=vec2(.30*spread*sin(seed+t*.24),.26*cos(seed*1.3-t*.31));
    float a=seed*.72+t*(.17+.025*j)+.22*sin(t*.48+seed);
    vec2 q=rot(a)*(p-center);
    float size=.36+.13*hash(vec2(j,4.));
    vec2 v0=vec2(-size*.78,-size*.68);
    vec2 v1=vec2(size*1.36,-size*.16);
    vec2 v2=vec2(-size*.11,size*1.04);
    float e0=cross2(v1-v0,q-v0)/length(v1-v0);
    float e1=cross2(v2-v1,q-v1)/length(v2-v1);
    float e2=cross2(v0-v2,q-v2)/length(v0-v2);
    float inside=smoothstep(-.006,.009,min(e0,min(e1,e2)));
    float d=min(segmentDist(q,v0,v1),min(segmentDist(q,v1,v2),segmentDist(q,v2,v0)));
    float face=.5+.5*sin(q.x*6.+q.y*4.+t*.64+seed);
    vec3 tint=mix(uA,uB,.3+.6*hash(vec2(j,7.)));
    c+=tint*inside*(.018+.085*face);
    // Wide, transparent spectral dispersion around individual finite facets.
    c+=spectrum(d*25.+seed*.18)*exp(-sq((d-.016)/.022))*.16;
    c+=mix(tint,vec3(1.),.52)*exp(-d*220.)*.22;
    // Light strikes a different vertex of each glass plane and spreads into
    // a refracted fan; the rays move independently of the glass rotation.
    vec2 hit=i==1||i==3?v1:(i==2?v2:v0);
    vec2 r=q-hit;
    float angle=seed*.55+t*.37+.25*sin(t*.77+seed);
    vec2 b=rot(angle)*r;
    float forward=smoothstep(-.035,.045,b.x);
    float width=.016+max(b.x,0.)*.105;
    float across=b.y/max(width,.01);
    float beam=exp(-sq(across)*2.8)*forward*exp(-max(b.x,0.)*1.8);
    vec3 dispersed=spectrum(.45*across+seed*.13+t*.04);
    c+=mix(dispersed,tint,.26)*beam*(.40+.18*sin(t*.63+seed));
    c+=uC*exp(-sq(b.y/(.06+abs(b.x)*.13)))*forward*exp(-max(b.x,0.)*2.)*.07;
    float flare=exp(-dot(r,r)*420.);
    c+=mix(tint,vec3(1.),.74)*flare*(.64+.30*sin(t*.9+seed));
    c+=tint*exp(-dot(r,r)*30.)*.10;
  }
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
