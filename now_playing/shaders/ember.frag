#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;

// A bed of rolling fire, hot flame tongues and rising cinders.
// Combustion has a distinct bottom-to-top direction and temperature gradient.
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float noise2(vec2 p){
  vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
  return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float turbulence(vec2 p){
  return .50*noise2(p)+.27*noise2(p*2.05+vec2(5.,3.))+.14*noise2(p*4.1+vec2(6.,9.))+.07*noise2(p*8.2+vec2(2.,7.));
}
vec3 fire(vec2 p,float h,float t,float scale,float seed){
  // A rising flow with constricting tongues, bent by a turbulent wind.
  float bend=(noise2(vec2(p.x*2.+seed,h*3.+t*.72))-.5)*.37*h;
  vec2 q=vec2((p.x+bend)*scale+seed,h*3.0-t*1.28);
  float n=turbulence(q);
  q.x+=(n-.5)*1.6;
  float churn=turbulence(q*1.45+vec2(4.,7.));
  float crest=.28+.36*noise2(vec2(p.x*3.3+seed,-t*.51))+.18*noise2(vec2(p.x*7.7+seed,t*.91));
  float tongue=crest-h+(n-.47)*.65+(churn-.48)*.24;
  float outer=smoothstep(-.065,.09,tongue);
  float inner=smoothstep(.06,.29,tongue);
  float core=smoothstep(.25,.59,tongue)*exp(-h*2.1);
  float detail=.55+.45*churn;
  // Thermal gradient: deep color at the cool tip, luminous warm/neutral core.
  vec3 cool=mix(vec3(.30,.032,.018),uA,.72);
  vec3 hot=mix(vec3(1.,.27,.052),uB,.68);
  vec3 light=mix(vec3(1.,.88,.62),uC,.32);
  vec3 c=cool*outer*.60*detail;
  c+=hot*inner*(.60+.68*churn);
  c+=light*core*.77;
  // Dark wisps inside the moving hot gas provide depth, no outlined contour.
  c*=1.-.42*smoothstep(.55,.79,churn)*smoothstep(.07,.31,h);
  return c;
}
vec3 cinders(vec2 p,float t,float depth){
  float scale=19.+depth*16.;
  vec2 g=vec2(p.x*scale,p.y*scale+t*(3.1+depth*2.1));
  g.x+=.5*sin(g.y*.38+t*.93+depth*2.3);
  vec2 id=floor(g),f=fract(g)-.5;
  float h=hash(id+depth*13.);
  vec2 d=f-(vec2(hash(id+7.),hash(id+21.))-.5)*.57;
  float spark=exp(-dot(d,d)*205.);
  float tail=exp(-d.x*d.x*230.)*exp(-max(d.y,0.)*14.)*smoothstep(-.01,.04,d.y)*(1.-smoothstep(.20,.37,d.y));
  float flicker=.56+.44*sin(t*3.1+h*31.);
  return mix(uC,vec3(1.,.72,.37),.62)*(spark+tail*.65)*step(.87,h)*flicker*(1.2-depth*.21);
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  vec2 p=(uv-.5)*vec2(uSize.x/max(uSize.y,1.),1.);
  float h=1.-uv.y,t=uTime;
  // Two flame banks move independently; foreground tongues are larger
  // and cast a radiant glow onto the dark air above.
  vec3 c=vec3(.011,.006,.009);
  float base=exp(-h*5.4);
  c+=mix(vec3(.23,.043,.012),uA,.57)*base*.42;
  vec3 rear=fire(p,h*1.18,t*.81,5.2,13.5);
  vec3 front=fire(p+vec2(.10,0.),h*1.54,t,7.1,27.);
  c+=rear*.48;
  c+=front*.79;
  // Heat shimmer and thin grey smoke above the flame tips.
  float ash=turbulence(vec2(p.x*3.5+.16*sin(t+h*7.),h*4.-t*.44));
  float haze=smoothstep(.42,.75,ash)*exp(-pow((h-.53)/.30,2.));
  c+=mix(vec3(.10,.075,.07),uB,.25)*haze*.44;
  c+=(cinders(p,t,0.)+cinders(p,t,1.))*(.28+.72*exp(-h*1.6));
  c*=1.+.16*clamp(uBass,0.,1.);
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.10),1.);
}
