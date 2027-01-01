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

const float TAU=6.28318530718;
float glow(float x){return exp(-x*x);}
void main(){
 vec2 uv=FlutterFragCoord().xy/uSize;
 float t=fract(uTime/19.5), phase=t*TAU, beat=clamp(uBass,0.,1.);
 float aspect=uSize.x/uSize.y;
 vec2 p=(uv-.5)*vec2(aspect,1.)/min(1.,aspect);
 p-=vec2(.083*sin(phase*2.),.052*cos(phase*3.));
 float r=max(length(p),.0001);
 vec2 v=rot(.18*sin(phase*2.)+.32*r+.32*sin(phase*3.-r*2.2))*p/r;
 float a=atan(v.y,v.x)/TAU+.5;
 float z=log(r+.025);
 float d=z-TAU*t*3.;
 vec3 tint=mix(uA,uB,smoothstep(-.72,.82,v.y+.26*sin(phase*2.)));
 vec3 side=mix(tint,uC,.55+.42*sin(phase*3.+v.x*5.+z));
 // Curl the gas and illuminated dust around the axis of travel.
 vec2 w=v*(2.8+.4*sin(d*2.))+vec2(sin(d),cos(d))*.64;
 float n=fbm(w+fbm(w*1.5+v*2.));
 float plasma=pow(max(n,0.),4.)*4.2;
 vec3 c=side*(.025+plasma)*(.5+.4*sin(v.x*4.+z*2.+phase*3.));
 c+=tint*plasma*(.32+.22*sin(6.*d+n*6.));
 // Ripple fronts crossing the dust banks
 float rings=z*1.46-27.*t+.21*sin(v.y*4.+phase*2.)+.22*n;
 float edge=fract(rings+.5)-.5;
 float ridge=glow(edge/.012)+.6*glow(edge/.042)+.22*glow(edge/.16);
 c+=side*ridge*(.09+plasma*1.18)*(.6+1.35*beat);
 for(int i=0;i<5;i++){
   float j=float(i), count=64.+j*56.;
   float lane=a*count+15.*j;
   float id=mod(floor(lane),count);
   float h=hash(vec2(id,j+8.)), k=hash(vec2(id+6.,j+42.));
   float dx=fract(lane)-.15-.7*h;
   float speed=7.+j*3.;
   float depth=fract(k+speed*t);
   float head=.016*exp(depth*4.85);
   float tail=(head-r)/head;
   float size=.028+.044*k+.015*beat;
   float px=count/(TAU*r*min(uSize.x,uSize.y));
   float width=max(size+.008/(r+.018),.66*px);
   float offset=dx/width;
   float len=.12+.38*h+.12*beat;
   float strength=smoothstep(.025,.15,head)*(1.-smoothstep(1.35,2.,head));
   float trail=smoothstep(-.012,.005,tail)*(1.-smoothstep(0.,len,tail));
   float beam=glow(offset)*trail+.19*glow(offset*.3)*trail;
   float point=glow(tail/(.01+.003/head))*glow(offset*.64);
   vec3 ink=mix(tint,uC,k*k);
   c+=strength*min(1.,(size+.014)/width)*(.12+2.3*h*h)*(ink*(beam+point)+vec3(.55)*point)*(.64+.6*beat);
 }
 float flare=1.+.6*beat;
 c+=mix(uA,uC,.3)*flare*(1.5*exp(-r*13.)+.6*exp(-r*4.));
 c+=uA*flare*glow(p.y/.006)*exp(-abs(p.x)*4.)*.68;
 c+=vec3(1.6)*glow(r/.028)*flare;
 c*=1.-.4*smoothstep(.28,.7,length(uv-.5));
 fragColor=vec4(1.-exp(-c*1.24),1.);
}
