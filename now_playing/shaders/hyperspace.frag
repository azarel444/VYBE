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
  vec2 q=p-vec2(.075*sin(t*.45),.055*cos(t*.38));
  float r=max(length(q),.002),a=atan(q.y,q.x);
  vec3 c=vec3(.003,.005,.024)+uB*.055*exp(-r*2.);
  for(int i=0;i<3;i++){
    float j=float(i),lanes=94.+j*101.;
    float theta=a/(2.*PI)*lanes+lanes*.5,id=floor(theta),f=fract(theta)-.5;
    float h=hash(vec2(id,j+4.)),z=fract(h+t*(.42+j*.13));
    float head=.018+z*z*(1.20+j*.42),len=.04+head*(.52+j*.15);
    // Fade near the spawn point and after exiting the visible tunnel.
    float trail=smoothstep(head-len,head,r)*(1.-smoothstep(head,head+.018,r));
    trail*=smoothstep(.0,.12,z)*(1.-smoothstep(.87,1.,z));
    float width=.025+.055*hash(vec2(id,9.+j));
    float beam=exp(-sq(f/width))*trail,halo=exp(-sq(f/(width*3.)))*trail*.19;
    vec3 tint=mix(uA,mix(uB,uC,h),j*.28);
    c+=tint*(beam*1.35+halo)*(.25+.75*h)*smoothstep(.025,.22,r);
  }return c+uA*exp(-r*28.)*.10;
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
