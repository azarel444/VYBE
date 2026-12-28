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
// The original palette is the marker also used by the offline loop renderer.
bool albumMode(){
  return distance(uA,vec3(56.,255.,38.)/255.)+
         distance(uB,vec3(8.,125.,38.)/255.)+
         distance(uC,vec3(183.,255.,188.)/255.)>.002;
}
vec3 lampColor(vec3 c){
  return c/max(.01,max(c.r,max(c.g,c.b)));
}
vec3 sceneGrade(vec3 c){
  return clamp(c*(1.+.10*clamp(uBass,0.,1.)),0.,1.);
}
const float PI=3.14159265359;
const float APEX=1.50;
const float FLOOR=-1.18;
const float PITCH=5.00;
const float WALL_X=5.35;
const float WALL_Y=4.65;
const float FAR=40.;
float sat(float x){return clamp(x,0.,1.);}
float hash(vec2 p){return fract(sin(dot(p,vec2(131.7,279.3)))*43758.5453);}
float g(float x,float w){return exp(-x*x/max(w*w,.000001));}
float phase(){return uTime/12.;}
float travel(){return phase()*PITCH*4.;}
float idAt(float z){return floor((z+travel()-1.9)/PITCH+.5);}
float zAt(float z){return z+travel()-1.9-PITCH*idAt(z);}
vec3 hue(float h){
 return clamp(abs(fract(h+vec3(0.,.6666667,.3333333))*6.-3.)-1.,0.,1.);
}
vec3 tint(float t){
 // A twelve second continuous hue wheel, saturated at the diode edges.
 if(albumMode())return lampColor(uA);
 float h=.84+phase()+t;
 return mix(vec3(.045,.025,.07),hue(h),.97);
}
vec2 side(vec3 p){
 vec2 d=vec2(abs(p.x),p.y-APEX);
 return vec2(dot(d,vec2(.60,-.80)),dot(d,vec2(.80,.60)));
}
float rb(vec3 p,vec3 b,float r){
 vec3 q=abs(p)-b+r;
 return length(max(q,0.))+min(max(q.x,max(q.y,q.z)),0.)-r;
}
float panel(vec3 p){
 vec2 sn=side(p);
 return rb(vec3(sn.x-1.70,sn.y-.092,zAt(p.z)),vec3(1.75,.112,1.32),.034);
}
float wallD(vec3 p){
 // Independent elliptical barrel vault, several metres behind the triangles.
 vec2 q=vec2(p.x/WALL_X,(p.y-FLOOR)/WALL_Y);
 return (1.-length(q))*WALL_Y;
}
float scene(vec3 p){
 return min(min(p.y-FLOOR,wallD(p)),panel(p));
}
float trace(vec3 ro,vec3 rd,float limit){
 float t=.016;
 for(int i=0;i<112;i++){
   float d=scene(ro+rd*t);
   if(d<.0012)return t;
   t+=max(.002,d*.87);
   if(t>limit)break;
 }
 return limit;
}
vec3 normal(vec3 p){
 vec2 e=vec2(.0024,0.);
 return normalize(vec3(scene(p+e.xyy)-scene(p-e.xyy),scene(p+e.yxy)-scene(p-e.yxy),scene(p+e.yyx)-scene(p-e.yyx)));
}
float wave(vec2 a,float z){
 float r=length(a*vec2(1.,1.18));
 float theta=atan(a.y,a.x);
 // Outward travelling concentric bands, broken by a subtle spiral phase.
 float v=cos(r*10.2-2.*PI*phase()*4.+.26*sin(theta*3.+phase()*2.*PI));
 float rings=smoothstep(-.12,.66,v);
 float rim=smoothstep(1.05,1.65,r);
 return mix(rings,.23,rim*.11);
}
vec3 face(vec3 p,vec3 n,vec3 rd,float dist,float reflection){
 vec2 sn=side(p);
 float z=zAt(p.z);
 float i=idAt(p.z);
 vec2 uv=vec2(sn.x,z);
 vec3 col=vec3(.0013,.0017,.0023);
 vec3 c=tint(.018*sin(phase()*2.*PI+uv.x*.45));
 float front=1.-smoothstep(.015,.055,abs(sn.y+.020));
 float panelEdge=min(1.32-abs(z),min(sn.x+.035,3.45-sn.x));
 float interior=smoothstep(.045,.095,panelEdge);
 float rim=exp(-abs(panelEdge-.045)*85.);
 float fres=pow(1.-max(dot(n,-rd),0.),3.);
 // Black anodized aluminum, curved bevel highlights and fine tile seams.
 float tile=abs(fract((uv.x+.06)*3.)-.5);
 col+=vec3(.007,.009,.014)*(1.-smoothstep(.02,.065,tile))*.4;
 col+=c*(.014+.06*fres)*rim+vec3(.015,.018,.027)*rim*.4;
 col+=c*.016*(1.-front)*exp(-pow(z/1.5,2.));
 // Staggered, inset circular LED packages. Cell coordinates are in world units.
 float spacing=.142;
 vec2 cells=uv/spacing;
 float row=floor(cells.x);
 cells.y+=.50*mod(row,2.);
 vec2 cell=floor(cells);
 vec2 q=fract(cells)-.5;
 vec2 center=(cell+.5)*spacing;
 center.y-=.5*mod(row,2.)*spacing;
 float envelope=wave(vec2(center.x-1.70,center.y),i);
 float strength=.006+1.48*pow(envelope,1.55);
 float broad=.55+.45*cos(2.*PI*phase()*2.-center.x*2.5);
 strength*=.72+.28*broad;
 // Finite projected diode footprint; softened reflections mimic a polished floor.
 float aa=clamp(dist/uSize.y/spacing*1.30/sqrt(max(.16,abs(dot(n,-rd)))),.020,.40)+reflection*.09;
 float r=length(q);
 float socket=1.-smoothstep(.44-aa,.45+aa,r);
 float radius=.22+.145*pow(envelope,.65);
 float disk=1.-smoothstep(radius-aa,radius+aa,r);
 float housing=(1.-smoothstep(.43-aa,.44+aa,r))-disk;
 float lip=g(r-radius-.055,.030+aa*.4);
 float core=1.-smoothstep(.15-aa,.35+aa,r);
 float shade=max(0.,.44+.56*(1.-r*.85)+.15*q.x-.13*q.y);
 float glass=.12*g(length(q-vec2(-.08,.10)),.13);
 vec3 diode=c*disk*strength*3.1*shade;
 diode+=mix(c,vec3(1.),albumMode()?.48:.78)*core*strength*1.8;
 diode+=c*glass*strength;
 vec3 pkg=c*housing*(.028+.09*strength)*lip;
 vec3 glow=c*strength*(.075*g(r,.59)+.19*g(r,.39))*(1.-smoothstep(.38,.50,max(abs(q.x),abs(q.y))));
 col=mix(col,col*.24,socket*front*interior);
 col+=(diode+pkg+glow)*front*interior;
 // Individual LEDs merge into their panel's mean radiance at subpixel distance.
 float farBlend=smoothstep(.22,.46,aa);
 col=mix(col,col*.35+c*strength*.67*front*interior,farBlend);
 return col;
}
vec3 backdrop(vec3 p,float d){
 // Unwrapped arc length of the much wider cylindrical LED wall.
 float arc=atan(p.x/WALL_X,(p.y-FLOOR)/WALL_Y);
 float s=arc*WALL_X;
 float vz=p.z+travel()*.25;
 vec2 uv=vec2(s*2.90,vz*3.6);
 vec2 cell=floor(uv);
 vec2 q=fract(uv)-.5;
 float r=length(q);
 float seed=hash(vec2(cell.x,mod(cell.y,18.)));
 vec2 block=floor(cell/3.);
 float cluster=hash(vec2(block.x,mod(block.y,6.)));
 // Groups of diode clusters move along the curved wall as luminous packets.
 float spatial=.5+.5*cos(cell.x*.77+sin(cell.y*2.*PI/18.)*2.+cell.y*2.*PI*2./18.);
 float run=.5+.5*cos(cell.y*2.*PI*2./18.-2.*PI*phase()+cluster*3.);
 float power=(.04+.78*pow(spatial,2.)+.27*run)*smoothstep(.22,.68,cluster)*smoothstep(.12,.65,seed);
 // Optical defocus is confined to this background, not the foreground arches.
 float spread=clamp(.218+.0038*d,.235,.36);
 float spot=exp(-r*r/(spread*spread));
 float center=exp(-r*r/(spread*spread*.48));
 vec3 c=albumMode()?lampColor(uB):tint(0.);
 // Long delicate fiber lines follow the actual world-space vault toward the horizon.
 float line=g(q.x,.035+.023*sat(d/12.));
 float lineLevel=.022+.13*pow(.5+.5*cos(cell.x*.81+uv.y*2.*PI/18.-phase()*2.*PI),3.);
 float trails=line*lineLevel*(.24+.76*pow(.5+.5*cos(uv.y*2.*PI*2./18.-2.*PI*phase()+s*.35),.7));
 float cellFade=1.-smoothstep(.38,.50,max(abs(q.x),abs(q.y)));
 float aura=exp(-r*r/.22)*power*.12*cellFade;
 float nearFloor=smoothstep(0.,.16,p.y-FLOOR);
 return vec3(.0005,.001,.0014)+nearFloor*(c*(power*(spot*2.05*cellFade+center*.62)+aura+trails)+c*.013*(.5+.5*cos(arc*5.+vz*2.*PI/5.)));
}
vec3 shade(vec3 p,vec3 n,vec3 rd,float dist,float ref){
 if(wallD(p)<.025){
  vec3 bg=backdrop(p,dist);
  // The outer lightwall is physically distant and its reflection is faint;
  // the mirror floor primarily displays the nearer triangular panels.
  return bg*mix(1.,.045,step(.2,ref));
 }
 return face(p,n,rd,dist,ref);
}
// Periodic texture noise, anchored in the floor rather than in screen space.
float tileNoise(vec2 p,float period){
 vec2 i=floor(p),f=fract(p);
 f=f*f*(3.-2.*f);
 float a=hash(vec2(i.x,mod(i.y,period)));
 float b=hash(vec2(i.x+1.,mod(i.y,period)));
 float c=hash(vec2(i.x,mod(i.y+1.,period)));
 float d=hash(vec2(i.x+1.,mod(i.y+1.,period)));
 return mix(mix(a,b,f.x),mix(c,d,f.x),f.y);
}
vec4 floorMaterial(vec3 p,float dist){
 vec2 q=vec2(p.x,p.z+travel());
 float stone=tileNoise(q*2.,40.);
 float pores=tileNoise(q*9.,180.);
 float micro=tileNoise(q*41.,820.);
 float fp=dist/uSize.y;
 micro=mix(micro,.5,smoothstep(.009,.032,fp));
 pores=mix(pores,.5,smoothstep(.035,.09,fp));
 vec2 tile=q/vec2(1.10,1.25);
 // Offset the tile joints by half a row on every other tile.
 tile.x+=mod(floor(tile.y),2.)*.5;
 vec2 edge=min(fract(tile),1.-fract(tile))*vec2(1.10,1.25);
 float seam=1.-smoothstep(.005,.020+fp*.40,min(edge.x,edge.y));
 float rim=g(min(edge.x,edge.y)-.028,.011+fp*.30);
 float surface=.22+.56*stone+.33*pores+.40*micro;
 float mottling=.57+.36*tileNoise(q*5.,100.)+.21*pores;
 // Slightly visible graphite colored stone, not a bright tiled checkerboard.
 float albedo=(.006+.027*surface)*(1.-.52*seam)+.0028*rim;
 float reflectance=(.78+.24*stone+.14*pores)*(1.-.40*seam);
 float bumpX=tileNoise(q*9.+vec2(.22,0.),180.)-tileNoise(q*9.-vec2(.22,0.),180.);
 float bumpZ=tileNoise(q*9.+vec2(0.,.22),180.)-tileNoise(q*9.-vec2(0.,.22),180.);
 return vec4(albedo*mottling,reflectance,bumpX,bumpZ);
}
// Low-frequency three-dimensional rolling fog, drifting independently of the set.
float fogField(vec3 p){
 float t=phase()*2.*PI;
 vec3 q=p+vec3(.20*sin(t),.11*cos(t),.32*sin(t+.8));
 float a=sin(q.x*1.13+sin(q.z*.71+.55*sin(t))*1.3+q.y*1.2);
 float b=cos(q.z*1.31+q.x*.72+sin(q.y*2.3-t)*.7);
 float c=sin(q.x*2.88+q.z*2.06+q.y*2.2+.42*cos(t));
 return sat(.50+.23*a+.18*b+.09*c);
}
vec4 volume(vec3 ro,vec3 rd,float d){
 // Integrate extinction and light scattering through true world-space haze.
 vec3 sum=vec3(0.);
 float trans=1.;
 float ds=d/24.;
 for(int j=0;j<24;j++){
   float t=ds*(float(j)+.5);
   vec3 p=ro+rd*t;
   vec2 sn=side(p);
   float z=zAt(p.z);
   float field=fogField(p);
   float low=exp(-max(0.,p.y-FLOOR)*1.85);
   float edge=g(sn.y+.12,.79);
   float band=g(z,1.16);
   float outside=g(wallD(p),1.4);
   float density=.010+.019*field+.058*low*(.20+.80*field);
   vec3 light=albumMode() ? vec3(.010,.012,.016)+tint(0.)*(.020+.23*edge*band)+lampColor(uB)*.11*outside : vec3(.015,.020,.026)+tint(0.)*(.036+.23*edge*band+.11*outside);
   // The drifting floor fog catches panel light and the slow curved wall's glow.
   light+= albumMode()?mix(lampColor(uB),lampColor(uC),.40)*low*(.075+.20*field):mix(tint(.025),vec3(.20,.26,.32),.35)*low*(.095+.25*field);
   float absorb=exp(-density*ds);
   sum+=trans*(1.-absorb)*light;
   trans*=absorb;
 }
 return vec4(sum,trans);
}
// Real 3D moving-head and laser fixtures live in the gaps between arches.
// Intersect the outer wall so beams terminate on geometry rather than the screen edge.
float beamLimit(vec3 o,vec3 dir){
 vec2 q=vec2(o.x/WALL_X,(o.y-FLOOR)/WALL_Y);
 vec2 v=vec2(dir.x/WALL_X,dir.y/WALL_Y);
 float A=max(dot(v,v),.00001);
 float B=dot(q,v);
 float C=dot(q,q)-1.;
 return max(.05,(-B+sqrt(max(0.,B*B-A*C)))/A);
}
vec3 emitterDot(vec3 ro,vec3 rd,float maxD,vec3 p,vec3 c,float size,float gain){
 float t=dot(p-ro,rd);
 if(t<=.06||t>=maxD+.04)return vec3(0.);
 float r=length(ro+rd*t-p);
 float pix=t/uSize.y;
 float w=max(size,pix);
 float energy=min(1.,size/max(pix,.0001));
 return (mix(c,vec3(1.),.47)*g(r,w)*gain+c*g(r,w*2.8)*gain*.27)*energy*exp(-t*.058);
}
vec3 shaft(vec3 ro,vec3 rd,float maxD,vec3 a,vec3 dir,float len,vec3 c,float radius,float divergence,float gain,float spot){
 vec3 w=ro-a;
 float k=dot(rd,dir);
 float along=clamp((dot(w,dir)-k*dot(w,rd))/max(.0001,1.-k*k),0.,len);
 vec3 center=a+dir*along;
 float viewT=dot(center-ro,rd);
 if(viewT<.045 || viewT>maxD+.6)return vec3(0.);
 float physical=radius+divergence*along;
 float pix=max(.001,viewT/uSize.y*.85);
 float width=max(physical,pix);
 float t=clamp(viewT,.045,maxD);
 float dist=length(ro+rd*t-center);
 float fade=smoothstep(0.,.10,along)*(1.-smoothstep(len-.20,len,along));
 float optical=exp(-t*.047)*exp(-along*.12);
 float vis=1.-smoothstep(maxD-.016,maxD+width*1.2,viewT);
 float core=g(dist,width*.50);
 float haze=g(dist,width*1.13);
 float halo=g(dist,width*2.25);
 float path=min(2.,1./sqrt(max(.15,1.-k*k)));
 float aa=min(1.,physical/pix);
 vec3 result;
 if(spot>.5){
   // Soft conical shafts: air scattering broadens with distance from the lens.
   result=(mix(c,vec3(1.),.36)*core*.29+c*haze*.32+c*halo*.055)*path*(.80+.48*fogField(center));
 }else{
   // Collimated laser core with visible atmospheric halo.
   result=(mix(c,vec3(1.),.36)*core*.92+c*haze*.44+c*halo*.14)*aa;
 }
 return result*gain*fade*optical*vis;
}
vec3 showLights(vec3 ro,vec3 rd,float maxD,float reflected){
 vec3 result=vec3(0.);
 float ph=2.*PI*phase();
 float gapCenter=1.9+PITCH*.5-travel();
 float id=floor((ro.z-gapCenter)/PITCH);
 for(int j=0;j<4;j++){
   float z=gapCenter+(id+float(j))*PITCH;
   if(z<-.6 || z>maxD+7.)continue;
   // Two floor-mounted wash fixtures and two separate laser heads per module.
   for(int sideIndex=0;sideIndex<2;sideIndex++){
      float signX=float(sideIndex)*2.-1.;
      float sweep=sin(ph*2.+signX*.8+z*2.*PI/PITCH);
      float sweep2=cos(ph*3.+signX*1.3);
      vec3 pos=vec3(signX*1.62,FLOOR+.14,z+.63);
      vec3 aim=vec3(signX*(.10+1.48*sweep),3.35,z+.71+.19*sweep2);
      vec3 dir=normalize(aim-pos);
      float len=beamLimit(pos,dir);
      float pulse=.72+.28*cos(ph*3.+signX+z*2.*PI/PITCH);
      vec3 spotTint=albumMode()?lampColor(uB):mix(tint(.035),vec3(.82,.91,1.),.67);
      result+=shaft(ro,rd,maxD,pos,dir,len,spotTint,.045,.095,1.74*pulse,1.);
      result+=emitterDot(ro,rd,maxD,pos,spotTint,.052,1.50*pulse);
      vec3 laser=vec3(signX*2.72,FLOOR+.22,z+.38);
      vec3 laserTint=albumMode()?lampColor(uC):mix(tint(-.07),vec3(.08,.68,1.),.23);
      float fan=.5+.5*sin(ph*2.+signX);
      for(int l=0;l<3;l++){
         float f=float(l)-1.;
         vec3 target=vec3(-signX*(1.8+.48*sweep2),1.75+f*(.47+.28*fan)+.72*sweep,z+.47+f*.29);
         vec3 ld=normalize(target-laser);
         float ll=beamLimit(laser,ld);
         result+=shaft(ro,rd,maxD,laser,ld,ll,laserTint,.010,.0012,(.48+.18*fan)*pulse,0.);
      }
      result+=emitterDot(ro,rd,maxD,laser,laserTint,.035,1.18);
   }
 }
 return result*mix(1.,.23,reflected);
}
void render(vec2 uv){
 float phi=2.*PI*phase();
 // Eye-level tracking camera, low enough for a long mirror-floor perspective.
 vec3 ro=vec3(.028*sin(phi),-.34+.018*sin(phi*2.),0.);
 vec3 rd=normalize(vec3(uv.x*.92,uv.y*.92+.05,1.));
 float d=trace(ro,rd,FAR);
 vec3 col=vec3(.0008,.001,.002);
 if(d<FAR-.05){
    vec3 p=ro+rd*d;
    vec3 n=normal(p);
    if(n.y>.85 && p.y<FLOOR+.018){
      // Reflect the physical LED geometry, not a mirrored 2D image.
      vec4 mat=floorMaterial(p,d);
      float bumpFade=1.-smoothstep(1.5,4.8,d);
      vec3 floorN=normalize(vec3(mat.z*.006*bumpFade,1.,mat.w*.006*bumpFade));
      vec3 rr=reflect(rd,floorN);
      rr.y=max(.003,rr.y);
      rr=normalize(rr);
      vec3 start=p+vec3(0.,.008,0.);
      float dr=trace(start,rr,FAR);
      vec3 refl=vec3(0.);
      if(dr<FAR-.05){
         vec3 hit=start+rr*dr;
         refl=shade(hit,normal(hit),rr,d+dr,1.2);
         refl*=exp(-dr*.065);
         refl+=showLights(start,rr,dr,1.);
      }
      float fres=.11+.63*pow(1.-abs(rd.y),3.2);
      float lc=zAt(p.z);
      float wet=1.;
      float edge=abs(side(p).y);
      vec3 spill=tint(0.)*.052*g(lc,1.16)*g(edge,.6);
      // A lightly honed stone surface catches the surrounding lights.
      float gap=zAt(p.z-PITCH*.5);
      float poolRadius=length(vec2(abs(p.x)-1.62,gap-.63));
      float pool=.13*g(poolRadius,.53);
      vec3 wash=albumMode()?lampColor(uB):mix(tint(.035),vec3(.82,.91,1.),.55);
      // The floor is black unless reached by light. Stone exists as a light-
      // gated overlay on reflected emitters and nearby illuminated pools.
      vec3 floorLight=refl*fres*wet+spill+wash*pool*.76;
      float brightness=max(floorLight.r,max(floorLight.g,floorLight.b));
      float lightMask=smoothstep(.018,.15,brightness);
      float distanceMask=1.-smoothstep(1.8,7.5,d);
      float overlayMask=lightMask*distanceMask;
      // A centered tonal overlay brings out grain, pores and seams only
      // within brighter light. It cannot add any light to a black pixel.
      float texture=clamp((mat.x/.020-.86)*.66+(mat.y-.88)*.53,-.67,.45);
      col=floorLight*(1.+overlayMask*texture);

    }else{
      col=shade(p,n,rd,d,0.);
    }
    col*=exp(-d*.031);
 }
 vec4 atmosphere=volume(ro,rd,min(d,26.));
 col=col*atmosphere.a+atmosphere.rgb;
 col+=showLights(ro,rd,d,0.);
 // Filmic response; preserve saturated diode fringes and white-hot cores.
 if(albumMode()){
    // Compress only intensity. Per-channel clipping turns hot LEDs white.
    float peak=max(col.r,max(col.g,col.b));
    if(abs(uA.r-uA.g)+abs(uA.g-uA.b)+abs(uB.r-uB.g)+abs(uB.g-uB.b)+
       abs(uC.r-uC.g)+abs(uC.g-uC.b)<.001)col=vec3(peak);
    col*= (1.-exp(-peak*1.65))/max(peak,.00001);
 }else{
    col=1.-exp(-col*1.30);
 }
 // Keep black separation in album mode; intensity is compressed before gamma.
 col=pow(max(col,0.),vec3(albumMode()?.92:.80));
 fragColor=vec4(sceneGrade(col),1.);
}
void main(){
 vec2 uv=(2.*scenePixel()-uSize)/uSize.y;
 render(uv);
}
