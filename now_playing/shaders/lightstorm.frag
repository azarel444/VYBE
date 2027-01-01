#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
uniform float uAlbumColors;
out vec4 fragColor;
// The approved 3-D camera is authored in bottom-left GL coordinates.
vec2 scenePixel(){
    vec2 p=FlutterFragCoord().xy;
    return vec2(p.x,uSize.y-p.y);
}
// In album mode the renderer accumulates independent intensities for
// each gate, streak and accent. Apply the actual hues AFTER exposure so
// bright reflections can't bleach a saturated cover into pastel white.
vec3 lamp(vec3 rgb){
  float peak=max(rgb.r,max(rgb.g,rgb.b));
  return peak>.001 ? rgb*((.70+.27*peak)/peak) : vec3(.70);
}
vec3 sceneGrade(vec3 c){
  float pulse=1.+.10*clamp(uBass,0.,1.);
  if(uAlbumColors<.5) return clamp(c*pulse,0.,1.);
  vec3 lit=c.r*lamp(uA)+c.b*lamp(uB)+c.g*lamp(uC);
  return lit*min(pulse,1./max(1.,max(lit.r,max(lit.g,lit.b))));
}
const float PI=3.14159265359;
const float WALL=1.36;
const float PITCH=2.0;
const float OFFSET=1.58;
const float FAR=32.;
float sat(float x){return clamp(x,0.,1.);}
float g(float x,float w){return exp(-x*x/max(w*w,.000001));}
float h(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+vec2(1,1)),f.x),f.y);}
float roundBox(vec2 p,vec2 b,float r){vec2 q=abs(p)-b+r;return length(max(q,0.))+min(max(q.x,q.y),0.)-r;}
float crossR(vec3 p){return max(abs(p.x),abs(p.y));}
float section(float z){return floor((z-OFFSET)/PITCH+.5);}
float localZ(float z){return z-(OFFSET+section(z)*PITCH);}
float wave(float id){return id*1.13+uTime*4.*PI/6.66666667;}
float level(float id){return .005+2.15*pow(.5+.5*cos(wave(id)),3.6);}
float gateMix(float id){return smoothstep(-.24,.24,cos(wave(id)*.5));}
vec3 hue(float id){
  float k=gateMix(id);
  if(uAlbumColors>.5)return vec3(1.-k,0.,k);
  return mix(vec3(1.,.010,.005),vec3(.10,.50,1.),k);
}
vec3 core(float id){
  if(uAlbumColors>.5)return hue(id);
  return mix(vec3(1.,.085,.012),vec3(.84,.96,1.),gateMix(id));
}
vec2 wallUV(vec3 p){return abs(p.x)>abs(p.y)?vec2(p.y,p.z):vec2(p.x,p.z);}
vec3 planeNormal(vec3 p){return abs(p.x)>abs(p.y)?vec3(-sign(p.x),0,0):vec3(0,-sign(p.y),0);}
float wallPattern(vec2 q){
  // Differently sized, moulded metal cavities. This is a continuous height field.
  vec2 a=q*vec2(7.9,7.1);
  a.x+=.75*sin(q.y*2.15+q.x*1.9)+.34*sin(q.y*8.9);
  a.y+=.68*sin(q.x*5.9-q.y*1.6)+.24*sin(q.x*15.);
  float f=sin(a.x)*cos(a.y)+.35*sin(a.x*.58+a.y*.62)+.19*cos(a.x*1.65-a.y*.41);
  return .027*smoothstep(-.18,.5,f)+.008*sin(q.x*16.+q.y*11.)*cos(q.y*19.-q.x*6.);
}
float map(vec3 p){
  float r=crossR(p);
  float z=localZ(p.z);
  // Thick physical bulkhead with rounded cross-section.
  float frame=roundBox(vec2(r-1.265,z),vec2(.158,.108),.032);
  // Floor/wall/ceiling are continuous, with two raised longitudinal corner rails.
  vec2 corner=abs(abs(p.xy)-vec2(1.30));
  float rail=length(corner)-.048;
  float wallDist=WALL-r;
  if(wallDist<.095){
    float relief=wallPattern(wallUV(p))-.009;
    wallDist=(wallDist+relief)*.76;
  }
  return min(min(wallDist,frame),rail);
}
// Sphere tracing returns physically occluding geometry, not nested 2D outlines.
float march(vec3 ro,vec3 rd,float maxD){
  float t=.020;
  for(int i=0;i<96;i++){
    vec3 p=ro+rd*t;
    float d=map(p);
    if(d<.0010)return t;
    t+=max(.0015,d*.91);
    if(t>maxD)break;
  }
  return maxD;
}
vec3 normalAt(vec3 p){
  const vec2 e=vec2(.002,0.);
  return normalize(vec3(map(p+e.xyy)-map(p-e.xyy),map(p+e.yxy)-map(p-e.yxy),map(p+e.yyx)-map(p-e.yyx)));
}
float portalSDF(vec3 p){return roundBox(vec2(crossR(p)-1.265,localZ(p.z)),vec2(.158,.108),.032);}
float emitter(vec3 p,vec3 n,float footprint){
  float r=crossR(p),z=localZ(p.z);
  // Luminous strips are recessed in actual front and inside faces of the gantry.
  float edge=smoothstep(.02,.08,abs(n.z));
  float front=1.-smoothstep(.016,.032+footprint,abs(r-1.18));
  float front2=1.-smoothstep(.004,.014+footprint,abs(r-1.265));
  float inside=1.-smoothstep(.022,.044+footprint,abs(z));
  return max(edge*max(front,.48*front2),(1.-edge)*inside*.94);
}
vec3 portalEmission(vec3 p,vec3 n,float fp){
  float id=section(p.z);
  float e=emitter(p,n,fp);
  return (2.0*core(id)+1.1*hue(id))*level(id)*e;
}
vec3 bumped(vec3 p,vec3 n){
  vec2 q=wallUV(p);
  float ep=.005;
  float a=(wallPattern(q+vec2(ep,0))-wallPattern(q-vec2(ep,0)))/(2.*ep);
  float b=(wallPattern(q+vec2(0,ep))-wallPattern(q-vec2(0,ep)))/(2.*ep);
  vec3 tangent=abs(p.x)>abs(p.y)?vec3(0,1,0):vec3(1,0,0);
  return normalize(n+a*tangent+b*vec3(0,0,1));
}
vec3 directLight(vec3 p,vec3 n,vec3 v,float rough){
  float id=section(p.z);
  vec3 result=vec3(0.);
  for(int j=-1;j<=1;j++){
    float i=id+float(j);
    float z=OFFSET+i*PITCH;
    // Each bulkhead contains four real linear fixtures; light falls onto
    // the surface from a position on the gantry, not from the camera.
    vec3 a=vec3(p.x*.59,p.y*.59,z);
    if(abs(p.x)>abs(p.y))a.x=sign(p.x)*1.105;
    else a.y=sign(p.y)*1.105;
    vec3 lp=a-p;
    float d2=dot(lp,lp);
    vec3 l=normalize(lp);
    float ndl=max(dot(n,l),0.);
    vec3 halfv=normalize(l+v);
    float ndh=max(dot(n,halfv),0.);
    float diffuse=ndl/(.15+d2);
    float spec=pow(ndh,mix(70.,15.,rough))/(.13+d2);
    vec3 tint=hue(i);
    result+=(tint*diffuse*.095+mix(tint,core(i),.28)*spec*.46)*level(i);
  }
  return result;
}
vec3 traceReflection(vec3 p,vec3 n,vec3 rd,float rough){
  vec3 r=reflect(rd,n);
  vec3 start=p+n*.020;
  float t=march(start,r,21.);
  vec3 reflection=vec3(0.);
  // Integrated glossy area-light reflections: use the actual reflected ray
  // direction but spread the reflected lamp over a roughness-dependent lobe.
  // Unlike a single hard mirror sample, this avoids sparkling aliasing.
  float base=section(start.z);
  float signZ=r.z>0.?1.:-1.;
  for(int j=-1;j<6;j++){
    float i=base+float(j)*signZ;
    float z=OFFSET+i*PITCH;
    float lt=(z-start.z)/r.z;
    if(lt>.005 && lt<t+.65 && lt<21.){
      vec3 q=start+r*lt;
      float dist=abs(crossR(q)-1.145);
      float w=.038+.058*sqrt(lt)+rough*.18;
      float visibility=1.-smoothstep(t-.04,t+.65,lt);
      reflection+= (hue(i)*g(dist,w*2.6)*.74+core(i)*g(dist,w)*1.22)*level(i)*visibility*exp(-lt*.12);
    }
  }
  if(t<20.99){
    vec3 q=start+r*t;
    float j=section(q.z);
    float dz=localZ(q.z);
    reflection+=hue(j)*level(j)*(.14*g(dz,.27)+.040*g(dz,.85))*exp(-t*.12);
  }
  return reflection;
}
// Light Storm's original energy field, rebuilt in corridor world space.
// Analytic closest approach to a finite 3D segment; geometry depth occludes it.
vec3 segmentLight(vec3 ro,vec3 rd,float surfaceD,vec3 a,vec3 b,
                  vec3 tint,float radius,float power,float taper){
  vec3 delta=b-a;
  float len=max(length(delta),.001);
  vec3 ax=delta/len;
  vec3 w=ro-a;
  float k=dot(rd,ax);
  float along=clamp((dot(w,ax)-k*dot(w,rd))/max(.0001,1.-k*k),0.,len);
  vec3 c=a+ax*along;
  float t=dot(c-ro,rd);
  if(t<.05 || t>surfaceD+.10)return vec3(0.);
  float rad=length(ro+rd*t-c);
  float pos=along/len;
  float fade=smoothstep(0.,.14,pos)*(1.-smoothstep(.86,1.,pos));
  float sz=mix(radius*.38,radius,pos);
  float pix=t/uSize.y*.9;
  float width=max(sz,pix);
  float visibility=(1.-smoothstep(surfaceD-.035,surfaceD+.08,t))*exp(-t*.055);
  float conserve=min(1.,sz/max(pix,.0001));
  float e=g(rad,width)*1.2+g(rad,width*2.9)*.38+g(rad,width*7.)*.08;
  vec3 white=uAlbumColors>.5?tint:mix(tint,vec3(.88,.94,1.),.43);
  return (tint*e+white*g(rad,width*.43)*.57)*power*visibility*conserve*mix(1.,fade,taper);
}
vec3 flowFX(vec3 ro,vec3 rd,float surfaceD,float t){
  vec3 col=vec3(0.);
  // Long, sparse luminous streams. Each has a distinct radial lane and
  // smoothly flowing packet. They shrink naturally as they move away.
  for(int i=0;i<17;i++){
    float fi=float(i);
    float seed=h(vec2(fi+5.,17.));
    float phase=fract(fi*.6180339+t*(1.+step(.70,seed)));
    float z=.45+phase*9.0+phase*phase*9.0;
    float angle=fi*2.399963+sin(t*2.*PI+fi*1.3)*.13;
    float radial=.52+.52*h(vec2(fi,8.));
    vec2 xy=vec2(cos(angle),sin(angle))*radial;
    // Slight 3D bends rather than rigid screen-space radial lines.
    float lengthZ=.90+2.45*h(vec2(fi,24.));
    vec2 bend=vec2(-sin(angle),cos(angle))*.09*sin(t*2.*PI+fi*.83);
    vec3 a=vec3(xy-bend,max(.22,z-lengthZ));
    vec3 b=vec3(xy+bend,z);
    float lifecycle=smoothstep(0.,.075,phase)*(1.-smoothstep(.76,1.,phase));
    vec3 cool=vec3(.19,.53,1.);
    vec3 hot=vec3(1.,.035,.009);
    vec3 tint=uAlbumColors>.5?vec3(0,1,0):mix(hot,cool,step(.47,seed));
    float power=(.40+.88*seed)*lifecycle;
    float radius=.005+.009*h(vec2(fi,31.));
    col+=segmentLight(ro,rd,surfaceD,a,b,tint,radius,power,1.);
  }
  // Smaller interleaved sparks with true 3D spacing, varied lengths,
  // different travel speeds and a very small orbital drift.
  for(int i=0;i<96;i++){
    float fi=float(i);
    float s=h(vec2(fi,11.));
    float s2=h(vec2(fi,23.));
    float phase=fract(fi*.754877666+t*(1.+floor(s*2.99)));
    float z=.42+phase*10.+phase*phase*9.;
    float angle=fi*2.399963+.08*sin(t*2.*PI+fi);
    float radial=.22+.80*sqrt(s2);
    vec2 xy=vec2(cos(angle),sin(angle))*radial;
    float tail=mix(.002,.025+.20*pow(s,2.),step(.44,s));
    float life=smoothstep(0.,.045,phase)*(1.-smoothstep(.80,1.,phase));
    vec3 tint=uAlbumColors>.5?mix(vec3(1,0,0),vec3(0,0,1),step(.54,s2)):mix(vec3(1.,.095,.018),vec3(.28,.63,1.),step(.54,s2));
    float width=.004+.011*pow(s,2.)+.003*step(s,.44);
    col+=segmentLight(ro,rd,surfaceD,vec3(xy,max(.18,z-tail)),
                       vec3(xy,z),tint,width,(.38+.90*s)*life,.2);
  }
  return col;
}
vec3 render(vec2 p){
  float time=uTime*2.*PI/6.66666667;
  // Very slight optical float, rather than flat screen-axis movement.
  vec3 ro=vec3(.070*sin(time),.045*sin(time*2.),.20*cos(time));
  float tilt=.012*sin(time);
  p=mat2(cos(tilt),sin(tilt),-sin(tilt),cos(tilt))*p;
  vec3 rd=normalize(vec3(p*.84,1.));
  float d=march(ro,rd,FAR);
  vec3 col=vec3(.0006,.001,.002);
  if(d>=FAR-.01)return col+flowFX(ro,rd,d,uTime/6.66666667);
  vec3 hit=ro+rd*d;
  vec3 n=normalAt(hit);
  float pf=abs(portalSDF(hit));
  float frame=1.-smoothstep(.004,.025,pf);
  float wall=smoothstep(1.327,1.349,crossR(hit))*(1.-frame);
  float depth=hit.z;
  vec2 uv=wallUV(hit);
  float fp=clamp(d/uSize.y*1.6,.001,.065);
  vec3 surfN=normalize(mix(n,bumped(hit,planeNormal(hit)),wall*.52));
  float pat=wallPattern(uv);
  float grime=noise(uv*vec2(25.,30.));
  float rough=mix(.26,.22+.21*grime,wall);
  // Raised, solid graphite frame and dark chrome wall material.
  float seam=1.-smoothstep(.008,.016,abs(fract(uv.x*1.6+.5)-.5));
  float base=.002+.004*grime+.009*pat/.035;
  vec3 material=mix(vec3(.005,.007,.011),vec3(base*.69,base*.8,base),wall);
  material*=1.-.8*seam*wall;
  float facing=sat(dot(surfN,-rd));
  float fresnel=.23+.77*pow(1.-facing,3.);
  vec3 reflected=traceReflection(hit,surfN,rd,rough);
  vec3 direct=directLight(hit,surfN,-rd,rough);
  float cr=1.-smoothstep(.03,.15,abs(abs(uv.x)-1.27));
  float ao=1.-wall*(.40*g(localZ(depth),.17)+.32*cr);
  col=material*ao+(direct*mix(.40,.72,wall))*ao;
  float metalCavity=mix(.42,1.,smoothstep(-.002,.019,pat));
  col+=reflected*(.49+.48*fresnel)*mix(.39,.86*metalCavity,wall)*ao;
  // Broad reflected energy wraps around the embossed surface; lit bevels
  // retain visible modeling even between direct reflected highlights.
  float ji=section(depth);
  float zloc=localZ(depth);
  float neighbor=ji+sign(zloc);
  float waveSpill=g(zloc,.76);
  float spill2=g(depth-OFFSET-neighbor*PITCH,.76);
  float relief=wallPattern(uv);
  float accent=.055+.30*pow(sat(relief/.030),1.4);
  col+=wall*accent*ao*(hue(ji)*level(ji)*waveSpill+hue(neighbor)*level(neighbor)*spill2);
  col+=portalEmission(hit,n,fp)*frame;
  // Small embedded diode indicator chips with tiny hot cores.
  vec2 dc=fract(uv*vec2(4.0,2.7))-.5;
  float enabled=step(.74,h(floor(uv*vec2(4.,2.7))));
  col+=(uAlbumColors>.5?vec3(0,1,0):vec3(1.,.018,.004))*wall*enabled*(g(dc.x,.028)*g(dc.y,.028)*2.1+g(dc.x,.065)*g(dc.y,.065)*.1);
  // Atmospheric extinction isolates foreground, middle, and distant geometry.
  col*=exp(-d*.045);
  // Integrate directional glow through thin air along the view ray at
  // consecutive light gates, giving visible halos in front of solid objects.
  for(int j=0;j<9;j++){
    float id=float(j);
    float z=OFFSET+id*PITCH;
    float lt=(z-ro.z)/rd.z;
    vec3 s=ro+rd*lt;
    float r=crossR(s);
    float dist=abs(r-1.112);
    float occl=1.-smoothstep(d-.13,d+.65,lt);
    float haze=.70*g(dist,.07)+.40*g(dist,.22)+.10*g(dist,.55);
    col+=hue(id)*level(id)*haze*.49*occl*exp(-lt*.07);
  }
  // Local optical glow at the nearest illuminated frame, softened at depth.
  float iz=section(depth);
  float outGlow=g(localZ(depth),.16);
  col+=hue(iz)*level(iz)*outGlow*.14*exp(-d*.08);
  col+=flowFX(ro,rd,d,uTime/6.66666667);
  return col;
}
void main(){
  vec2 p=(2.*scenePixel()-uSize)/uSize.y;
  // Photographic exposure and edge rolloff; center remains crisp.
  vec3 c=render(p);
  float vign=1.-.31*smoothstep(.52,2.,length(p));
  c*=vign;
  c=1.-exp(-max(c,vec3(0.))*1.24);
  c=pow(c,vec3(.87));
  fragColor=vec4(sceneGrade(c),1.);
}
