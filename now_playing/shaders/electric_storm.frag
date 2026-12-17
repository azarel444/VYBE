#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;

// Roiling thunderclouds and brief, complete branching discharges. No stroke
// reveal, progressive reach, constant rain-like lines, or screen-wide flashes.
float hash(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
float noise2(vec2 p){
  vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
  return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
float cloud(vec2 p){
  float v=.55*noise2(p);
  p=mat2(.92,.39,-.39,.92)*p*2.07+vec2(3.4,7.2);
  v+=.27*noise2(p);
  p=mat2(.83,-.56,.56,.83)*p*2.13+vec2(5.2,2.4);
  v+=.13*noise2(p);
  return v+.055*noise2(p*2.03+8.4);
}
vec2 jag(float f,float seed,float len){
  float segments=clamp(len*21.,4.,17.);
  float x=f*segments,y=f*segments*3.;
  float h0=hash(vec2(floor(x),seed)),h1=hash(vec2(floor(x)+1.,seed));
  float j0=hash(vec2(floor(y),seed+8.)),j1=hash(vec2(floor(y)+1.,seed+8.));
  float h=mix(h0,h1,fract(x))-.5;
  float h2=mix(j0,j1,fract(y))-.5;
  float a=clamp(len*1.8,.28,1.);
  float window=sin(3.141593*clamp(f,0.,1.));
  float slope=((h1-h0)*segments*.18+(j1-j0)*segments*3.*.040)*a*window/max(len,.01);
  return vec2((h*.18+h2*.040)*a*window,slope);
}
// Return sharp channel and local scattered light. Both endpoints always
// exist, so the whole forked channel appears simultaneously.
vec3 bolt(vec2 p,vec2 a,vec2 b,float seed,float width){
  vec2 d=b-a;
  float f=dot(p-a,d)/max(dot(d,d),.0001);
  vec2 n=normalize(vec2(-d.y,d.x));
  vec2 channel=jag(f,seed,length(d));
  float r=abs(dot(p-a,n)-channel.x)/sqrt(1.+channel.y*channel.y);
  float mask=smoothstep(-.014,.014,f)*(1.-smoothstep(.985,1.018,f));
  return vec3(exp(-r/max(width,.0008)),exp(-r/.014),exp(-r/.084))*mask;
}
vec2 pulse(float age,float seed){
  // Two rapid return strokes, separated by a dim interval. Clouds retain
  // diffuse illumination after the core has vanished. Nothing is drawn.
  float core=exp(-age*20.)*smoothstep(0.,.018,age);
  float echo=exp(-pow((age-.14)/.035,2.))*(.25+.35*hash(vec2(seed,51.)));
  float cloudLight=exp(-age*4.5)*smoothstep(0.,.025,age);
  return vec2(core+echo,cloudLight);
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  float aspect=uSize.x/max(uSize.y,1.);
  vec2 p=(uv-.5)*vec2(aspect,1.);
  float t=uTime;
  // Independently advect the distant bank and closer billowing structures.
  vec2 backQ=p*vec2(2.2,3.6)+vec2(-t*.13,t*.045);
  float back=cloud(backQ+8.);
  vec2 q=p*vec2(3.8,4.9)+vec2(-t*.36,t*.10);
  vec2 warp=vec2(cloud(q*.77+vec2(7.,2.)+vec2(t*.07,0.)),
                 cloud(q*.81+vec2(11.,8.)-vec2(0.,t*.06)));
  q+=(warp-.5)*1.9;
  float n=cloud(q), shade=cloud(q+vec2(-.21,-.16));
  float texture=cloud(q*2.0+vec2(5.,7.));
  float bank=smoothstep(.25,.76,n+.12*(.55-uv.y));
  float relief=clamp(.46+3.2*(n-shade),0.,1.);
  vec2 frontQ=p*vec2(5.2,6.0)+vec2(-t*.48,-t*.065)+vec2(3.,11.);
  float front=smoothstep(.43,.78,cloud(frontQ))*
              (.40+.60*smoothstep(.18,.86,uv.y));
  vec3 neutral=vec3(.012,.018,.030);
  vec3 cloudTint=mix(vec3(.18,.23,.31),uA,.30);
  vec3 c=neutral+mix(vec3(.10,.14,.22),uB,.33)*back*.50;
  c+=cloudTint*bank*(.14+.64*relief)*(.70+.30*texture);
  c=mix(c,c*.31,front*.70);

  // Every event is isolated and its geometry remains coherent through the
  // return strokes. Vary the start, orientation, and fork topology.
  float cycle=floor(t/2.65), phase=mod(t,2.65);
  float seed=cycle+63.;
  float age=phase-(.30+.72*hash(vec2(seed,71.)));
  if(age>=0. && age<1.35){
    vec2 e=pulse(age,seed);
    float span=min(1.,aspect);
    float x=(hash(vec2(seed,2.))-.5)*aspect*.86;
    float side=2.*step(.5,hash(vec2(seed,3.)))-1.;
    float lateral=step(.54,hash(vec2(seed,4.)));
    vec2 a=vec2(x-side*.18*span,-.34-.18*hash(vec2(seed,5.)));
    vec2 b=vec2(x+side*.10*span,-.18+.13*hash(vec2(seed,6.)));
    vec2 k=vec2(x-side*.16*span,.04+.12*hash(vec2(seed,7.)));
    vec2 end=vec2(x+side*.08*span,.31+.17*hash(vec2(seed,8.)));
    // Sometimes a discharge stays within the cloud bank instead of extending
    // toward the bottom of the scene.
    a=mix(a,vec2(-side*aspect*.47,-.26),lateral);
    b=mix(b,vec2(-side*aspect*.09,-.16),lateral);
    k=mix(k,vec2(side*aspect*.17,-.25),lateral);
    end=mix(end,vec2(side*aspect*.48,-.05),lateral);
    float pixel=1./max(uSize.y,1.);
    float width=max(.0019,pixel*.88);
    vec3 l=bolt(p,a,b,seed,width);
    l+=bolt(p,b,k,seed+4.,width*.90);
    l+=bolt(p,k,end,seed+9.,width*.72);
    vec2 fork=b+vec2(side*(.13+.20*hash(vec2(seed,11.)))*span,.19);
    vec2 fork2=k+vec2(-side*(.16+.16*hash(vec2(seed,12.)))*span,.08);
    l+=bolt(p,b,fork,seed+13.,width*.63)*.80;
    l+=bolt(p,fork,fork+vec2(side*.13*span,.12),seed+17.,width*.39)*.65;
    l+=bolt(p,k,fork2,seed+19.,width*.55)*.68;
    l+=bolt(p,fork2,fork2+vec2(-side*.11*span,.15),seed+23.,width*.35)*.48;
    l+=bolt(p,b,b+vec2(-side*.10*span,.075),seed+29.,width*.35)*.48;
    l+=bolt(p,k,k+vec2(side*.09*span,-.12),seed+31.,width*.36)*.50;
    // Cloud illumination follows the actual discharge path and surfaces,
    // with foreground shadowing. Core stays narrow and nearly white.
    float throughCloud=(.13+.87*bank)*(.35+.65*relief);
    vec3 scatter=mix(vec3(.48,.62,.89),uB,.33);
    c+=scatter*min(l.z,1.5)*e.y*throughCloud*.87*(1.-front*.49);
    c+=mix(vec3(.78,.87,1.),uC,.28)*min(l.y,1.)*e.x*.42;
    c+=mix(vec3(1.),uC,.13)*min(l.x,1.)*e.x*2.8*(1.-front*.64);
  }
  c*=1.+.06*clamp(uBass,0.,1.);
  fragColor=vec4(1.-exp(-max(c,vec3(0.))*1.38),1.);
}
