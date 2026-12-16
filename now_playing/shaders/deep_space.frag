#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
// Deep Space: spiral galaxy, distant star clusters, perspective star travel.
// No glowing cloud contours. Three independently advancing depth planes.
mat2 rot(float a){float s=sin(a),c=cos(a);return mat2(c,s,-s,c);}
vec3 starPlane(vec2 p,float t,float layer){
  float phase=fract(t*(.058+layer*.017)+layer*.333333);
  float depth=mix(1.45,.24,phase);
  vec2 g=p*44.*depth+vec2(layer*83.7,layer*31.9);
  vec2 id=floor(g), f=fract(g)-.5;
  float h=hash(id+19.);
  vec2 o=(vec2(hash(id+5.),hash(id+9.))-.5)*.68;
  vec2 d=f-o;
  float r=length(d);
  float presence=step(.87,h);
  float fade=smoothstep(0.,.14,phase)*(1.-smoothstep(.82,1.,phase));
  float size=mix(.045,.115,hash(id+4.));
  float core=1.-smoothstep(size*.25,size,r);
  float halo=exp(-r*r*55.)*.13;
  vec3 tint=mix(vec3(.78,.85,1.),mix(uA,uC,hash(id+27.)),.28);
  return tint*(core+halo)*presence*fade*(.52+phase*.95);
}
vec3 galaxy(vec2 p,float t){
  // Broad inclined galactic disk, stellar arms and luminous nucleus.
  vec2 q=rot(-.34)*(p-vec2(.12,-.10));
  q.y*=2.65;
  float r=length(q), a=atan(q.y,q.x+.00001);
  float arms=.5+.5*cos(2.*a-8.5*log(1.+r*5.)+t*.10);
  float arm=pow(arms,4.)*exp(-r*3.8)*smoothstep(.025,.13,r);
  float disk=exp(-r*6.5);
  vec2 g=q*170.; vec2 id=floor(g);
  vec2 f=fract(g)-.5;
  float grain=step(.70,hash(id))*exp(-dot(f,f)*44.);
  float dust=1.-.30*pow(.5+.5*cos(2.*a-8.5*log(1.+r*5.)+1.1+t*.10),5.);
  vec3 tint=mix(uB,uA,smoothstep(.04,.48,r));
  vec3 c=tint*(arm*.75+disk*.17)*dust;
  c+=mix(uC,vec3(1.),.65)*exp(-r*r*175.)*.58;
  c+=mix(tint,vec3(.9,.91,1.),.55)*grain*(arm*2.4+disk*.58);
  return c;
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  vec2 p=(uv-.5)*vec2(uSize.x/max(uSize.y,1.),1.);
  float t=uTime;
  vec3 c=vec3(.003,.004,.011);
  vec2 drift=vec2(.025*sin(t*.19),.018*cos(t*.16));
  c+=galaxy(p+drift,t);
  c+=starPlane(p+drift,t,0.);
  c+=starPlane(p+drift,t,1.);
  c+=starPlane(p+drift,t,2.);
  c*=1.+.10*clamp(uBass,0.,1.);
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.3),1.);
}
