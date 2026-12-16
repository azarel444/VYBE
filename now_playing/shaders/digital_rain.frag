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
  vec3 c=vec3(.001,.010,.014)+uB*.012;
  for(int i=0;i<3;i++){
    float j=float(i),scale=32.+j*25.;
    float x=p.x*scale+j*17.13,id=floor(x),f=fract(x)-.5;
    float h=hash(vec2(id,j+3.));
    // Sustained downward travel with separate layer velocities.
    float v=uv.y*(1.6+j*.25)-t*(.32+.36*h+j*.15);
    float segment=fract(-v+hash(vec2(id,j+8.)));
    float head=1.-smoothstep(0.,.038,segment),tail=exp(-segment*(3.2+2.8*h));
    float d=fract(v*(18.+j*9.)),dash=smoothstep(.06,.23,d)*(1.-smoothstep(.69,.94,d));
    float width=.08+.065*h,line=exp(-sq(f/width)),halo=exp(-sq(f/(width*2.7)));
    float flicker=.52+.48*hash(vec2(id,floor(v*(18.+j*9.))+j));
    vec3 tint=mix(uA,uB,h*.7);
    c+=(tint*line*dash*tail*flicker*.77+uC*line*head*1.22
       +tint*halo*(tail*.052+head*.17))*(1.-j*.20);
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
