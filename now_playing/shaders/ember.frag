#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
// Ember: ground-level radiant heat, upward ballistic cinders,
// individual glowing tails and drifting ash. No nebula or cloud contours.
vec3 sparks(vec2 p,float t,float layer){
  float scale=12.+layer*11.;
  // Continuous upward advection; staggered trajectories and curved wind.
  vec2 g=vec2(p.x*scale,p.y*scale+t*(2.7+layer*1.55));
  g.x+=.60*sin(g.y*.47+t*.72+layer*3.)+.25*sin(g.y*.91-t*.37);
  vec2 id=floor(g), f=fract(g)-.5;
  float h=hash(id+vec2(9.,layer*17.));
  vec2 o=(vec2(hash(id+3.),hash(id+7.))-.5)*.56;
  vec2 d=f-o;
  float flicker=.55+.45*sin(t*(2.1+hash(id+15.)*4.)+h*43.);
  float head=exp(-dot(d,d)*160.);
  float tail=exp(-d.x*d.x*230.)*exp(-max(d.y,0.)*10.)*smoothstep(-.035,.025,d.y)*(1.-smoothstep(.23,.39,d.y));
  float halo=exp(-dot(d,d)*24.)*.18;
  float alive=step(.80+layer*.025,h);
  vec3 tint=mix(uA,uC,hash(id+18.)*.65);
  float brightness=(1.35-layer*.24)*flicker;
  return (tint*(head+tail*.58+halo)+mix(tint,vec3(1.),.72)*head*.55)*alive*brightness;
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  vec2 p=(uv-.5)*vec2(uSize.x/max(uSize.y,1.),1.);
  float t=uTime;
  float ground=exp(-(1.-uv.y)*9.);
  float heat=.72+.15*sin(t*1.4+p.x*6.)+.13*sin(t*2.2-p.x*13.);
  vec3 c=vec3(.007,.005,.009)+mix(uB,uA,.55)*ground*heat*.46;
  // Warm diffuse heat at the base only; upper field stays clear and dark.
  c+=uB*exp(-(1.-uv.y)*19.)*(.18+.12*sin(p.x*18.+t*1.1));
  vec2 warped=p;
  warped.x+=.008*sin(p.y*29.+t*3.1)*ground;
  float density=.20+.80*smoothstep(.02,.64,uv.y);
  c+=(sparks(warped,t,0.)+sparks(warped,t,1.)+sparks(warped,t,2.))*density;
  vec2 ash=vec2(p.x*39.+.34*sin(t*.67+p.y*13.),p.y*39.+t*2.4);
  vec2 id=floor(ash), d=fract(ash)-.5;
  c+=vec3(.28,.26,.25)*step(.91,hash(id+39.))*exp(-dot(d,d)*55.)*.40;
  c*=1.+.18*clamp(uBass,0.,1.);
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.45),1.);
}
