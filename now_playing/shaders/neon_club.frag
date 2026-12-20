#include <flutter/runtime_effect.glsl>

// Neon Club: architectural light installation inside a reflective, black
// glass nightclub. All fixtures are in room space; light moves through
// their geometry and is reflected on the dance floor.
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
const float PI=3.14159265;
const float TAU=6.2831853;
const float ROOM_W=6.5;
const float ROOM_H=4.65;
const float ROOM_Z=16.8;
float pulse(float x){return .5+.5*sin(x);}
float bell(float x,float w){float d=x/max(w,.0001);return exp(-d*d);}
float beat(float x){return pow(pulse(x),4.);}
float hash(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 p){
  vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
  return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),
             mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
vec3 hue(vec3 c){float v=max(c.r,max(c.g,c.b));return v>.045?c/max(v,.30):vec3(.48);}
vec3 pal(float x){
  vec3 a=hue(uA),b=hue(uB),c=hue(uC);x=fract(x);
  return x<.3333?mix(a,b,3.*x):x<.6667?mix(b,c,3.*x-1.):mix(c,a,3.*x-2.);
}
vec3 core(vec3 c){return mix(c,vec3(1.),.24);}
float boxHit(vec3 o,vec3 d,vec3 lo,vec3 hi){
  // Slab intersection gives furniture a real silhouette/volume.
  vec3 inv=mix(vec3(-1.),vec3(1.),step(vec3(0.),d))/max(abs(d),vec3(.00001));
  vec3 a=(lo-o)*inv,b=(hi-o)*inv;
  vec3 nearP=min(a,b),farP=max(a,b);
  float n=max(nearP.x,max(nearP.y,nearP.z));
  float f=min(farP.x,min(farP.y,farP.z));
  return f>=max(n,.001)?max(n,.001):1000.;
}
vec3 roomHit(vec3 o,vec3 d){
  // x = distance, y = surface identifier. All geometry is relative to
  // the same room, including reflections and the moving heads.
  float best=1000.,face=0.,k;
  if(d.y<-.0001){k=-o.y/d.y;if(k>.001&&k<best){best=k;face=1.;}}
  if(d.y>.0001){k=(ROOM_H-o.y)/d.y;if(k>.001&&k<best){best=k;face=2.;}}
  if(d.x<-.0001){k=(-ROOM_W-o.x)/d.x;if(k>.001&&k<best){best=k;face=3.;}}
  if(d.x>.0001){k=(ROOM_W-o.x)/d.x;if(k>.001&&k<best){best=k;face=4.;}}
  if(d.z>.0001){k=(ROOM_Z-o.z)/d.z;if(k>.001&&k<best){best=k;face=5.;}}
  if(d.z<-.0001){k=(0.-o.z)/d.z;if(k>.001&&k<best){best=k;face=6.;}}
  // Dark upholstered benches on raised side platforms, and a low
  // back counter. The main dance floor remains wide and unobstructed.
  for(int k=0;k<2;k++){
    float side=k==0?-1.:1.;
    vec3 lo=vec3(min(side*4.78,side*6.42),0.,3.0);
    vec3 hi=vec3(max(side*4.78,side*6.42),.17,15.8);
    float dist=boxHit(o,d,lo,hi);
    if(dist<best){best=dist;face=10.;}
    lo=vec3(min(side*5.03,side*6.38),.17,3.7);
    hi=vec3(max(side*5.03,side*6.38),.70,15.1);
    dist=boxHit(o,d,lo,hi);
    if(dist<best){best=dist;face=7.;}
    lo=vec3(min(side*6.05,side*6.39),.70,3.7);
    hi=vec3(max(side*6.05,side*6.39),1.12,15.1);
    dist=boxHit(o,d,lo,hi);
    if(dist<best){best=dist;face=8.;}
  }
  float counter=boxHit(o,d,vec3(-4.0,0.,15.30),vec3(4.0,1.09,16.1));
  if(counter<best){best=counter;face=9.;}
  return vec3(best,face,0.);
}

// Thin, black suspended trusses with 13 individually controlled linear
// light modules in each row. Their vertical positions are animated as
// a traveling 3D sculpture; the ceiling itself does not move.
vec3 kineticCeiling(vec3 ro,vec3 rd,float stop,float t,float bass){
  vec3 result=vec3(0.);
  if(rd.z<=.001)return result;
  for(int i=0;i<10;i++){
    float fi=float(i),z=3.65+fi*1.35;
    float d=(z-ro.z)/rd.z;
    if(d>0.&&d<stop){
      vec3 p=ro+rd*d;
      float x=p.x/.88;
      float cell=floor(x+.5),local=x-cell;
      float wave=sin(cell*.64-fi*.57+t*1.76);
      float ripple=sin(cell*.36+fi*.93-t*1.23);
      float y=3.66+.48*wave+.175*ripple;
      float distY=abs(p.y-y);
      float endMask=1.-smoothstep(5.35,5.63,abs(p.x));
      float segment=1.-smoothstep(.380,.49,abs(local));
      float haloX=1.-smoothstep(.42,.62,abs(local));
      float falloff=1./(1.+d*.042);
      float chase=beat(cell*.82+fi*.60-t*4.3);
      float pass=beat(fi*.80-cell*.39+t*2.85);
      float brightness=.36+.89*chase+.60*pass+.26*bass;
      vec3 ink=pal(cell*.054+fi*.081+t*.10);
      // Dark housing and fine suspension wire catch neighboring LEDs.
      float metal=bell(p.y-y-.080,.048+d*.0013)*segment;
      float cable=bell(abs(local)-.30,.012+d*.0009)*
         smoothstep(y+.065,y+.11,p.y)*(1.-smoothstep(ROOM_H-.16,ROOM_H,p.y));
      float lens=bell(distY,.029+d*.0010)*segment;
      float edgeLight=bell(distY,.071+d*.003)*haloX;
      float glow=bell(distY,.18+d*.005)*haloX;
      result+=(vec3(.085,.090,.112)*metal+ink*cable*.11+
        (core(ink)*lens*1.38+ink*(edgeLight*.54+glow*.19))*brightness)*endMask*falloff;
    }
  }
  return result;
}

vec3 ceilingMaterial(vec3 p,float t){
  vec2 tile=vec2(p.x*.83,p.z*.68);
  vec2 uv=abs(fract(tile)-.5);
  float seam=smoothstep(.455,.49,max(uv.x,uv.y));
  float ribs=bell(fract(p.z*.69)-.5,.035);
  float detail=.004+.014*noise(p.xz*2.7);
  vec3 ink=pal(p.z*.042+t*.07);
  vec3 base=vec3(.023,.026,.035)*(1.-.70*seam)+detail;
  base+=vec3(.026,.033,.047)*ribs;
  float edge=bell(abs(p.x)-5.83,.054);
  base+=ink*edge*(.24+.43*beat(p.z*.89-t*3.4));
  // Recessed strips and alternating tiny downlights between kinetic rows.
  float down=bell(abs(fract(p.x*.39)-.5),.035)*bell(fract(p.z*.69)-.5,.055);
  base+=core(ink)*down*.29;
  return base;
}

// Side-wall video processing. Large, architecturally integrated panels
// animate with moving waveform ribbons, flowing vertical colour bars, and
// sweeps of organic luminance. No static club tunnel motif.
vec3 wallVideo(vec2 local,float t,float offset){
  float x=local.x, y=local.y;
  float ribbon1=bell(y-.50-.25*sin(x*1.16-t*1.8+offset)-.11*sin(x*2.1+t*.95),.078);
  float ribbon2=bell(y-.50-.33*cos(x*.94+t*1.28+offset)-.08*sin(x*2.34-t*1.5),.065);
  float bands=pow(pulse(x*2.2-t*3.2+sin(y*8.+t*.8)*1.55),5.);
  float contours=pow(pulse(y*TAU*3.+x*1.14+t*2.8),6.);
  float cue=pulse(t*.39+offset);
  // A separate pixel-block programme scrolls across the wall, in
  // contrast to the flowing ribbons. Blend the programmes continuously.
  float column=floor(x*3.2);
  float peaks=.30+.65*pulse(column*.64-t*2.8+offset);
  float level=1.-smoothstep(peaks-.04,peaks+.04,y);
  float slot=(1.-smoothstep(.40,.48,abs(fract(x*3.2)-.5)))*
      (1.-smoothstep(.38,.48,abs(fract(y*16.)-.5)));
  float digit=slot*level*(.32+.68*beat(column*.44-y*11.+t*3.2));
  float change=pow(pulse(t*.36+offset*.92+1.4),3.);
  float art=mix(mix(ribbon1+ribbon2*.65,(bands*.73+contours*.27),cue),digit,change*.92);
  float texture=.90+.10*pulse(y*TAU*46.);
  vec3 ink=pal(x*.093+y*.32+t*.13+offset*.09);
  return (ink*(.035+art*.95)+core(ink)*pow(clamp(art,0.,1.),3.)*.24)*texture;
}

vec3 walls(vec3 p,float face,float t,float bass){
  bool side=face==3.||face==4.;
  float x=side?p.z:p.x;
  float bank=side?float(face):6.;
  vec3 ink=pal(x*.054+t*.093+bank*.23);
  float vertical=abs(fract(x*.67)-.5);
  float panelSeam=smoothstep(.456,.494,vertical);
  float grain=noise(vec2(x*4.9,p.y*5.6));
  float steel=.015+.021*grain+.019*bell(vertical,.18);
  vec3 col=vec3(steel*.72,steel*.85,steel)*(.94-.66*panelSeam);
  // Low, upholstered-looking dark alcoves and handrails. Distinct
  // materials break up the room and make the light feel architectural.
  float lower=1.-smoothstep(.76,1.03,p.y);
  float pad=1.-smoothstep(.39,.49,vertical);
  col=mix(col,vec3(.010,.012,.019)+vec3(.020,.018,.027)*pad,lower);
  col+=vec3(.055,.058,.072)*bell(p.y-.92,.023);
  float baseStrip=bell(p.y-.24,.022)+bell(p.y-.82,.012);
  col+=ink*baseStrip*(.34+.57*beat(x*1.16-t*3.2+bank));
  col+=ink*bell(p.y-.27,.12)*.06;
  float upperStrip=bell(p.y-4.17,.022)+bell(p.y-4.30,.015);
  col+=core(ink)*upperStrip*(.46+.38*beat(x*.65+t*3.5+bank));
  // Recessed black LED wall, split by brushed-metal framing.
  float y=(p.y-1.30)/2.10;
  float heightMask=smoothstep(-.025,.018,y)*(1.-smoothstep(.982,1.02,y));
  float screenEdge=bell(p.y-1.28,.025)+bell(p.y-3.42,.023);
  if(side){
    // Wide screen panels separated by substantial architectural pillars.
    float section=abs(fract((x-1.6)/4.15)-.5);
    float mask=(1.-smoothstep(.378,.402,section))*heightMask;
    vec3 content=wallVideo(vec2(x,y),t,bank)*(.93+.25*bass);
    col=mix(col,content,mask);
    float frame=bell(section-.407,.010)*heightMask;
    col+=ink*(frame*.54+screenEdge*(1.-smoothstep(.39,.45,section))*.40);
    // Pixel-controlled pillar LEDs travel vertically in groups.
    float pillar=bell(section-.463,.015);
    float chased=beat(p.y*4.8-x*.49-t*4.9+bank);
    col+=ink*pillar*(.29+.54*chased);
  }else{
    // Panoramic display at the far end, not a performance stage.
    float widthMask=1.-smoothstep(4.65,4.78,abs(p.x));
    float tall=smoothstep(1.43,1.49,p.y)*(1.-smoothstep(3.88,3.95,p.y));
    vec3 content=wallVideo(vec2(x*1.35+7.,(p.y-1.49)/2.39),t+.71,1.3)*(.93+.25*bass);
    col=mix(col,content*.9,widthMask*tall);
    col+=ink*(bell(abs(p.x)-4.79,.035)*tall+bell(p.y-3.94,.03)*widthMask)*.56;
  }
  return col;
}

// Real lounge furniture, dark leather, satin metal and under-seat accent
// lines. These silhouettes are also evaluated by the reflection ray.
vec3 furniture(vec3 p,float face,float t){
  vec3 ink=pal(p.z*.10+p.x*.12+t*.09);
  if(face==9.){
    // Broad black bar counter with a polished stone top, beveled bright
    // lip, and softly lit vertically ribbed fascia.
    float top=smoothstep(1.035,1.075,p.y);
    float rib=bell(fract(p.x*5.)-.5,.14);
    float strip=bell(p.y-.11,.020)+bell(p.y-1.025,.012);
    vec3 col=vec3(.022,.025,.033)+vec3(.033,.037,.047)*rib;
    col=mix(col,vec3(.065,.070,.090)+noise(p.xz*5.)*.028,top);
    col+=ink*strip*(.32+.55*beat(p.x*1.8-t*2.9));
    return col+ink*bell(p.y-.13,.13)*.055;
  }
  if(face==10.){
    float edge=bell(abs(p.x)-4.79,.045);
    return vec3(.028,.031,.040)+vec3(.015)*noise(p.xz*13.)+
      ink*edge*(.36+.40*beat(p.z*.88-t*2.9));
  }
  float seam=bell(fract(p.z*.93)-.5,.025);
  float cushion=.030+.035*bell(fract(p.z*.93)-.5,.35);
  float top=face==7.?smoothstep(.64,.698,p.y):smoothstep(1.06,1.12,p.y);
  vec3 leather=vec3(cushion*.72,cushion*.79,cushion)*(.98-.65*seam)+noise(p.xz*21.)*.004;
  return leather*(.6+.5*top)+ink*(bell(p.y-.205,.024)*.45+
     bell(p.y-.20,.18)*.09+bell(p.y-.68,.038)*.09);
}

// Glossy inlaid glass floor. A traveling light sweep animates individual
// physical panels, never a texture stuck to the camera.
vec3 danceFloor(vec3 p,float t,float bass){
  vec2 tile=p.xz/1.12;
  vec2 cell=floor(tile),uv=abs(fract(tile)-.5);
  float outer=max(uv.x,uv.y);
  float gap=smoothstep(.462,.496,outer);
  float bezel=bell(outer-.433,.016);
  float inner=1.-smoothstep(.386,.422,outer);
  float grain=noise(p.xz*21.);
  vec3 col=vec3(.018,.022,.029)*(1.-.83*gap)+vec3(.0045)*grain;
  float diagonals=beat(cell.x*.91+cell.y*.63-t*3.4);
  float cross=beat(cell.x*.54-cell.y*.83+t*2.7);
  float bank=beat(cell.y*.75-t*2.1);
  float lit=(.035+.75*diagonals+.38*cross)*(.60+.40*bank)+.11*bass;
  vec3 ink=pal(cell.x*.17+cell.y*.075+t*.115);
  // LEDs are recessed beneath dark, tinted glass. Luminous borders
  // and restrained surface spill leave room for ceiling reflections.
  col+=ink*(inner*.39+bezel*.83)*lit;
  col+=ink*bell(outer-.40,.16)*lit*.125;
  col+=vec3(.025,.032,.042)*bezel;
  return col;
}

// A moving head's light is calculated from its fixture and floor target.
// A broad cone, its central beam and the actual pool share one position.
vec3 movingHeads(vec3 ro,vec3 rd,float stop,vec3 hit,float face,float t,float bass){
  vec3 col=vec3(0.);
  for(int i=0;i<8;i++){
    float fi=float(i),side=i<4?-1.:1.,n=mod(fi,4.);
    vec3 origin=vec3(side*4.95,4.12,4.9+n*3.20);
    vec3 target=vec3(side*(.7+3.2*sin(t*.87+n*.94+side*.58)),.06,
                      5.8+n*2.8+2.2*cos(t*.61+fi*1.1));
    vec3 axis=normalize(target-origin),w=ro-origin;
    float ab=dot(rd,axis),den=max(.0004,1.-ab*ab);
    float dist=clamp((ab*dot(w,axis)-dot(w,rd))/den,0.,stop);
    vec3 p=ro+rd*dist;
    float along=dot(p-origin,axis),radial=length(p-origin-axis*along);
    float lengthBeam=length(target-origin);
    float spread=.050+max(along,0.)*.128;
    float cone=bell(radial,spread)*smoothstep(0.,.18,along)*
        (1.-smoothstep(lengthBeam*.80,lengthBeam+.55,along));
    float haze=.62+.38*pulse(p.z*.62+p.y*.81-t*1.5+fi);
    float level=.27+.85*beat(t*2.65-fi*.95)+.20*bass;
    vec3 ink=pal(fi*.21+t*.094);
    col+=ink*cone*haze*level*.72;
    col+=core(ink)*bell(radial,spread*.24)*cone*level*.115;
    float lens=bell(length(rd-normalize(origin-ro)),.012);
    col+=core(ink)*lens*level*1.24;
    if(face==1.){
      float pool=bell(length((hit-target).xz),.75);
      col+=ink*pool*level*.29;
    }
  }
  return col;
}

vec3 renderScene(vec2 uv){
  float t=uTime,bass=clamp(uBass,0.,1.);
  float aspect=uSize.x/max(1.,uSize.y);
  vec2 p=(uv-.5)*vec2(max(aspect,.68),1.);
  // Subtle camera movement preserves the physical room and screen
  // orientation. It is not an endlessly repeating forward tunnel.
  vec3 ro=vec3(.22*sin(t*.24),1.74+.055*sin(t*.43),2.40+.40*sin(t*.17));
  vec3 rd=normalize(vec3(p.x*1.47+.027*sin(t*.21),-p.y*1.42+.025,1.));
  vec3 wall=roomHit(ro,rd);
  float stop=wall.x,face=wall.y;
  vec3 hit=ro+rd*stop;
  float fog=.23+.77*exp(-stop*.034);
  vec3 col=vec3(.008,.009,.017);
  if(face==1.){
    col+=danceFloor(hit,t,bass);
    // A mirror ray from the floor sees the SAME moving fixtures and
    // video walls, so reflected patterns track their sources exactly.
    vec3 ref=reflect(rd,vec3(0.,1.,0.));
    vec3 floorOrigin=hit+vec3(0.,.005,0.);
    vec3 reflectionHit=roomHit(floorOrigin,ref);
    vec3 q=floorOrigin+ref*reflectionHit.x;
    vec3 reflected=kineticCeiling(floorOrigin,ref,reflectionHit.x,t,bass);
    if(reflectionHit.y==2.)reflected+=ceilingMaterial(q,t)*.78;
    else if(reflectionHit.y>=7.)reflected+=furniture(q,reflectionHit.y,t)*.65;
    else reflected+=walls(q,reflectionHit.y,t,bass)*.62;
    float fresnel=.24+.47*pow(1.-abs(rd.y),2.);
    float grout=smoothstep(.460,.498,max(abs(fract(hit.x/1.12)-.5),abs(fract(hit.z/1.12)-.5)));
    col+=reflected*fresnel*(1.-grout*.90)/(1.+reflectionHit.x*.025);
  }else if(face==2.){
    col+=ceilingMaterial(hit,t);
  }else if(face>=7.){
    col+=furniture(hit,face,t);
  }else{
    col+=walls(hit,face,t,bass);
  }
  col*=fog;
  col+=kineticCeiling(ro,rd,stop,t,bass);
  col+=movingHeads(ro,rd,stop,hit,face,t,bass);
  // Depth haze responds in colour to the visual programmes without
  // filling the black club with an unstructured bright fog.
  float hazeNoise=.35+.65*noise(vec2(p.x*3.4+t*.09,p.y*5.2-t*.11));
  vec3 air=pal(t*.067+p.x*.17);
  col+=air*(1.-exp(-stop*.033))*hazeNoise*.050;
  col*=1.-.16*dot(uv-.5,uv-.5);
  return clamp(vec3(1.)-exp(-max(col,vec3(0.))*1.30),0.,1.);
}

void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  // Keep the original Neon Club's optical edge effect but reduce its
  // strength. Only the fringe uses chromatic multi-sampling.
  vec2 q=(uv-.5)*2.;
  float radius=length(q),edge=smoothstep(.84,1.38,radius);
  float t=uTime;
  vec2 radial=normalize(q+vec2(.00001)),tangent=vec2(-radial.y,radial.x);
  float ang=atan(q.y,q.x+.00001);
  vec2 displacement=edge*edge*(radial*.017*sin(ang*7.+radius*13.-t*2.4)
      +tangent*.012*sin(ang*9.-radius*19.+t*2.0));
  vec2 warped=clamp(uv+displacement,vec2(0.),vec2(1.));
  vec3 col=renderScene(warped);
  float split=edge*edge*.0045;
  if(split>.0024){
    vec3 red=renderScene(clamp(warped+radial*split,vec2(0.),vec2(1.)));
    vec3 blue=renderScene(clamp(warped-radial*split,vec2(0.),vec2(1.)));
    col=vec3(red.r,col.g,blue.b);
  }
  fragColor=vec4(col,1.);
}
