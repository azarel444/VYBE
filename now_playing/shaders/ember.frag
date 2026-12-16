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
  // Buoyant smoke and hot filaments rise independently of sparks.
  vec2 q=p*3.7+vec2(.42*sin(t*.58),t*.92);
  q.x+=.32*sin(q.y*1.8+t*.74);
  vec2 w=vec2(fbm(q+vec2(3.7+t*.19,2.)),fbm(q+vec2(9.,7.+t*.24)));
  float smoke=fbm(q+(w-.5)*2.2),lower=smoothstep(.26,1.,uv.y);
  float heat=smoothstep(.40,.76,smoke)*lower;
  float curl=exp(-abs(smoke-.53)*32.)*sq(lower);
  vec3 c=vec3(.008,.005,.009)+vec3(.085,.068,.071)*smoothstep(.22,.76,smoke);
  c+=uB*heat*.85+uA*curl*.64+uC*pow(curl,3.)*.38;
  for(int i=0;i<3;i++){
    float j=float(i),scale=19.+j*19.;
    vec2 g=p*scale+vec2(0.,t*(4.8+j*2.4));
    g.x+=.72*sin(g.y*.16+j+t*1.15);
    vec2 id=floor(g),f=fract(g)-.5;
    vec2 v=f-(vec2(hash(id+j+3.),hash(id+j+9.))-.5)*.75;
    v.y*=.48+j*.13;float d=dot(v,v);
    float spark=exp(-d*(145.+j*35.))+.16*exp(-d*28.);
    float alive=step(.87-j*.035,hash(id+19.))*sq(.5+.5*sin(hash(id+4.)*19.+t*.9));
    c+=mix(uA,uC,j*.30)*spark*alive*(1.2-j*.2);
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
