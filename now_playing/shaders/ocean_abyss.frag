#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
// The approved 3-D camera is authored in bottom-left GL coordinates.
vec2 scenePixel(){
    vec2 p=FlutterFragCoord().xy;
    return vec2(p.x,uSize.y-p.y);
}
// Preserve the approved lighting exactly in Original Colors mode.
vec3 sceneGrade(vec3 c){
  vec3 delta=(uA-vec3(1.00000000,0.70196078,0.25882353))*.45+(uB-vec3(1.00000000,0.38431373,0.06274510))*.32+(uC-vec3(1.00000000,0.92549020,0.81568627))*.23;
  float change=clamp(length(delta)*1.6,0.,1.);
  vec3 desired=mix(uA,mix(uB,uC,.42),.5);
  float brightness=max(c.r,max(c.g,c.b));
  float neutral=min(c.r,min(c.g,c.b));
  vec3 target=vec3(neutral)+(brightness-neutral)*desired/max(max(desired.r,max(desired.g,desired.b)),.12);
  return clamp(mix(c,target,change)* (1.+.10*clamp(uBass,0.,1.)),0.,1.);
}
const float PI=3.14159265359;
const float CYCLE=10.;
float sat(float x){return clamp(x,0.,1.);}
float gauss(float x,float w){return exp(-x*x/max(w*w,.000001));}
float hash(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+vec2(1,1)),f.x),f.y);}
vec3 amber(float seed){return mix(vec3(1.,.20,.008),vec3(1.,.58,.075),seed);}
vec3 core(float seed){return mix(vec3(1.,.43,.035),vec3(1.,.79,.29),seed);}
struct Hit{float d;float path;vec3 p;float floorPart;};
Hit surfaceHit(vec3 ro,vec3 rd,float back,float r,float base){
  Hit h;h.d=200.;h.p=vec3(0.);h.path=0.;h.floorPart=0.;
  // Upright face of the optical curtain.
  float d=(back-ro.z)/rd.z;
  vec3 q=ro+rd*d;
  if(d>0. && q.y>=base+r){h.d=d;h.p=q;h.path=base+r-q.y;}
  // Quarter cylindrical waterfall bend: tangent to both floor and wall.
  vec2 o=ro.yz-vec2(base+r,back-r);
  vec2 v=rd.yz;
  float a=dot(v,v),b=dot(o,v),c=dot(o,o)-r*r;
  float dd=b*b-a*c;
  if(dd>0.){
    float root=sqrt(dd);
    for(int j=0;j<2;j++){
      float tt=(-b+(j==0?-root:root))/a;
      vec3 p=ro+rd*tt;
      if(tt>.0 && tt<h.d && p.y<=base+r && p.y>=base && p.z>=back-r){
        h.d=tt;h.p=p;
        h.path=r*atan(base+r-p.y,p.z-back+r);
        h.floorPart=smoothstep(0.,1.,h.path/(.5*PI*r))*.75;
      }
    }
  }
  // Horizontal strands continue unbroken toward the camera across the deck.
  if(rd.y<-.0001){
    float tt=(base-ro.y)/rd.y;
    vec3 p=ro+rd*tt;
    if(tt>.0 && tt<h.d && p.z<=back-r){
      h.d=tt;h.p=p;h.path=.5*PI*r+(back-r-p.z);h.floorPart=1.;
    }
  }
  return h;
}
vec3 fiberLayer(Hit hit,float layer,float time){
  if(hit.d>=199.)return vec3(0.);
  float dist=hit.d, s=hit.path, x=hit.p.x;
  float density=7.7+layer*.88;
  // A continuously varying density creates organic groups of strands.
  float warp=.55*sin(x*.85+layer*1.67)+.31*sin(x*2.8-layer*2.2)
             +.070*sin(s*.85+x*.68+layer*.7)+.033*sin(s*2.7+x*2.4+layer);
  float X=x*density+warp+layer*1.577+hash(vec2(layer,44.))*11.;
  float id=floor(X);
  float seed=hash(vec2(id,layer+3.));
  float seed2=hash(vec2(id+9.,layer+23.));
  float dx=abs(fract(X)-.5);
  float enabled=smoothstep(.08,.32,seed);
  // Focus plane lies on the curved foot of the waterfall. Foreground
  // fibers become larger and softly defocused and distant ones get finer.
  float pixel=dist*density*1.26/uSize.y;
  float nearBlur=(1.-smoothstep(1.1,6.7,dist))*hit.floorPart;
  float farBlur=smoothstep(14.,23.,dist);
  float focusBlur=.003+nearBlur*.37+farBlur*.035+hit.floorPart*.075;
  float width=.018+.040*pow(seed2,2.);
  float w=sqrt(width*width+pixel*pixel+focusBlur*focusBlur);
  float strength=min(1.,(width+.010)/max(w,.001));
  float filament=gauss(dx,w);
  float glow=gauss(dx,w*2.9+.07);
  float aura=gauss(dx,w*5.+.19);
  // Each thin fiber carries a moving brightness envelope. Time loops since
  // every rate is an integer number of cycles over the 10-second animation.
  float rate=2.+floor(seed2*3.);
  float chase=.50+.50*sin(2.*PI*(s*.37-time*rate+seed));
  float bright=.62+1.12*chase*chase;
  float fiberPatch=.50+.50*sin(x*.79+layer*1.6+s*.16);
  float cluster=.38+.62*noise(vec2(x*.83,layer*1.7));
  float attenuation=exp(-max(0.,dist-3.)*.045)*exp(-layer*.17);
  float energy=enabled*(.36+.79*seed)*(.67+.59*fiberPatch)*attenuation*cluster;
  vec3 tint=amber(.22+.72*seed2);
  vec3 col=(tint*(filament*3.05+glow*.74+aura*.11)+core(seed2)*gauss(dx,w*.38)*1.9)
             *strength*energy*bright;
  // Bright dots ride the strands around the curve and onto the ground.
  // Differing frequencies, phase and sizes create organic spacing.
  float period=2.5+seed*2.1;
  float pathCoord=s/period-time*(2.+floor(seed2*3.))+seed2*12.7;
  float along=abs(fract(pathCoord+.5)-.5)*period;
  float beadSize=.010+.023*pow(seed2,2.);
  float blurWorld=nearBlur*.037+farBlur*.009;
  float radius=beadSize+blurWorld+dist*.65/uSize.y;
  float transverse=dx/density;
  float radial=length(vec2(transverse,along));
  float bead=gauss(radial,radius);
  float halo=gauss(radial,radius*2.4);
  float beadGate=step(.48,hash(vec2(id+41.,layer+29.)));
  col+=(vec3(1.,.96,.79)*bead*2.1+tint*halo*.43)*enabled*attenuation*(.46+.54*seed)*beadGate*mix(1.,.12,hit.floorPart);
  // Streaks of gold reflect and illuminate the dark deck immediately
  // beneath the fibers, preserving the perspective at the front edge.
  col+=tint*aura*hit.floorPart*.10*energy;
  col*=1.+1.15*gauss(s-.85,.52);
  return col;
}
vec3 render(vec2 uv){
  float t=uTime/CYCLE;
  float a=t*2.*PI;
  vec2 p=uv;
  // Low camera creates long perspective trails and lets the curtain rise
  // beyond the top of the frame. Only an extremely subtle orbital drift.
  vec3 ro=vec3(.05*sin(a),1.05+.025*cos(a),-2.9+.08*sin(a));
  vec3 rd=normalize(vec3(p.x*.63,p.y*.63+.205,1.));
  vec3 col=vec3(.003,.0013,.0004);
  // Depth-staggered curtains, drawn back to front, with nested curved
  // paths. Dense middle fibers overlap sparse foreground strands.
  for(int i=0;i<5;i++){
    float layer=float(i);
    float z=4.9+layer*1.05;
    float rad=.82+.11*layer;
    float base=.025+layer*.012;
    Hit h=surfaceHit(ro,rd,z,rad,base);
    vec3 c=fiberLayer(h,layer,t);
    col+=c;
  }
  // A low luminous mist follows the curve. It is lit by the fibers, not
  // a decorative horizontal bar: the falloff is in world space.
  Hit deck=surfaceHit(ro,rd,6.4,.78,.008);
  if(deck.d<199.){
    float atBend=gauss(deck.path-.94,.86);
    col+=vec3(.39,.14,.016)*atBend*(.64+.36*noise(vec2(deck.p.x*.87,deck.path*1.2)));
    float floorMask=deck.floorPart;
    float axisLight=.4+.6*noise(deck.p.xz*vec2(.70,.9));
    col+=vec3(.070,.025,.004)*floorMask*axisLight*exp(-deck.d*.045);
  }
  // Floating, independent glowing particles are placed throughout the
  // 3D volume; near ones remain larger and softly blurred.
  for(int j=0;j<112;j++){
    float k=float(j);
    float seed=hash(vec2(k,45.)),s2=hash(vec2(k,5.)),s3=hash(vec2(k,94.));
    float f=fract(seed+t*(1.+floor(s2*2.99)));
    float z=3.9+s3*5.7;
    float x=(s2-.5)*14.;
    float path=-5.4+f*14.;
    float r=.64+s3*.50;
    vec3 pos;
    if(path<0.)pos=vec3(x,r-path,z);
    else if(path<r*PI*.5){
      float th=path/r;
      pos=vec3(x,r-r*sin(th),z-r+r*cos(th));
    }else{pos=vec3(x,.08,z-r-(path-r*PI*.5));}
    pos.y+=.02;pos.x+=.05*sin(a+k);
    vec3 delta=pos-ro;
    float rayt=dot(delta,rd);
    if(rayt>.1){
      float d=length(delta-rd*rayt);
      float near=1.-smoothstep(1.4,7.2,delta.z);
      float defocus=.235*max(0.,1.-delta.z/7.6)*(1.-smoothstep(.10,.20,pos.y));
      float baseSize=.011+.038*pow(s3,2.);
      float size=sqrt(baseSize*baseSize+defocus*defocus);
      float visibility=smoothstep(0.,.06,f)*(1.-smoothstep(.94,1.,f));
      float twinkle=.65+.70*pow(.5+.5*cos(a*(2.+floor(seed*3.))+k*4.1),3.);
      float intensity=visibility*exp(-rayt*.030)*twinkle;
      float spot=gauss(d,size)*mix(1.,.62,near*(1.-smoothstep(.10,.20,pos.y)));
      float halo=gauss(d,size*2.3);
      col+=(vec3(1.,.98,.85)*spot*(2.1+2.1*seed)+vec3(1.,.43,.08)*halo*.32)*intensity;
    }
  }
  // Concentrated luminous beads descend through the bend, casting a
  // warm bank of reflected glow at the base of the curtain.
  for(int j=0;j<56;j++){
    float k=float(j);
    float seed=hash(vec2(k,112.)),s2=hash(vec2(k,13.)),s3=hash(vec2(k,57.));
    float f=fract(seed+t*(2.+floor(s2*2.)));
    float path=-.6+f*3.6;
    float back=4.8+s3*1.5;
    float radius=.82+.12*s3;
    float x=(s2-.5)*14.;
    vec3 pos;
    if(path<0.)pos=vec3(x,radius-path,back);
    else if(path<radius*PI*.5){
      float ang=path/radius;
      pos=vec3(x,radius-radius*sin(ang),back-radius+radius*cos(ang));
    }else{pos=vec3(x,.027,back-radius-(path-radius*PI*.5));}
    pos.y+=.018;
    vec3 delta=pos-ro;
    float rayt=dot(delta,rd);
    if(rayt>.1){
      float d=length(delta-rayt*rd);
      float sz=.017+.021*s3;
      float v=smoothstep(0.,.10,f)*(1.-smoothstep(.90,1.,f));
      col+=(vec3(1.,.98,.80)*gauss(d,sz)*3.7+
             vec3(1.,.60,.12)*gauss(d,sz*3.0)*.85)*v;
    }
  }
  for(int j=0;j<36;j++){
    float k=float(j);
    float seed=hash(vec2(k,101.)),s2=hash(vec2(k,29.));
    float f=fract(seed+t*(1.+floor(s2*2.)));
    float z=mix(6.5,-2.35,f);
    float x=(hash(vec2(k,77.))-.5)*12.4;
    vec3 delta=vec3(x,.048+.07*s2,z)-ro;
    float rayt=dot(delta,rd);
    if(rayt>.15){
      float d=length(delta-rd*rayt);
      // Physical circle of confusion grows as a bead moves away from
      // the focus plane toward the lens. Far beads keep a tight core.
      float axial=max(.15,delta.z);
      float near=1.-smoothstep(1.4,7.2,axial);
      float radius=.014+.024*s2;
      float coc=.285*max(0.,1.-axial/7.4)*(.74+.38*s2);
      float sz=sqrt(radius*radius+coc*coc);
      float visible=smoothstep(.0,.08,f)*(1.-smoothstep(.89,1.,f));
      float sharp=1.-smoothstep(radius*.72,radius*1.13,d);
      float soft=1.-smoothstep(sz*.13,sz*1.22,d);
      float optical=mix(sharp,soft,near);
      float halo=gauss(d,sz*1.9);
      col+=(vec3(1.,.97,.82)*optical*mix(3.1,1.65,near)+
             vec3(1.,.49,.07)*halo*mix(.55,.31,near))*visible*exp(-rayt*.025);
    }
  }
  col*=1.-.34*smoothstep(.65,1.9,length(p));
  return pow(1.-exp(-max(col,vec3(0.))*1.27),vec3(.87));
}
void main(){
  vec2 uv=(2.*scenePixel()-uSize)/uSize.y;
  fragColor=vec4(sceneGrade(render(uv)),1.);
}
