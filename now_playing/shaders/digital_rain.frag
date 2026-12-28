#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;

// VYBE Mirrorball (legacy asset ID digital_rain). Analytic
// intersections give real 3-D parallax, reflections and occlusion without
// the cost of marching dozens of samples per pixel.
// 19.5 shader seconds = one 30-second Android video fallback at .65x.
const float PI=3.14159265359;
const float TAU=6.28318530718;
const float CYCLE=19.5;
const float FLOOR_Y=-2.30;
const float CEIL_Y=3.55;
const float WALL_X=3.65;
const float FAR_Z=24.;
const float CORE_R=1.44;
float sat(float x){return clamp(x,0.,1.);}
float hash(vec2 q){
    q=fract(q*vec2(.1031,.11369));
    q+=dot(q,q.yx+19.19);
    return fract((q.x+q.y)*q.x);
}
float bell(float x,float w){return exp(-x*x/max(w*w,.000001));}
mat2 spin(float a){float s=sin(a),c=cos(a);return mat2(c,s,-s,c);}
float ph(){return TAU*uTime/CYCLE;}
vec3 signalColor(float h){
    vec3 c=mix(vec3(.025,.24,1.),vec3(.02,.91,1.),smoothstep(.0,.36,h));
    c=mix(c,vec3(.48,.075,1.),smoothstep(.35,.58,h));
    c=mix(c,vec3(1.,.035,.47),smoothstep(.58,.83,h));
    return mix(c,vec3(1.,.53,.12),smoothstep(.91,1.,h));
}
vec3 lightColor(vec3 rgb){
    return rgb/max(.01,max(rgb.r,max(rgb.g,rgb.b)));
}
vec3 grade(vec3 c){
    // Original Colors and the video encoder both supply this legacy sentinel.
    if(distance(uA,vec3(33.,245.,160.)/255.)+
       distance(uB,vec3(0.,143.,155.)/255.)+
       distance(uC,vec3(140.,255.,230.)/255.)<.002)return c;
    // The room has three lighting families: violet, magenta and cyan.
    // Recover them separately, including bounced light on the ball and floor.
    float peak=max(c.r,max(c.g,c.b));
    float low=min(c.r,min(c.g,c.b));
    vec3 bands=max(vec3(c.b-.64*c.r-.80*c.g,c.r-.36*c.b,c.g-.23*c.b),0.);
    bands*=bands;
    float total=dot(bands,vec3(1.));
    vec3 hue=(lightColor(uA)*bands.x+lightColor(uB)*bands.y+
              lightColor(uC)*bands.z)/max(.000001,total);
    // Keep true white glints and dark metal neutral.
    float chroma=smoothstep(.04,.42,(peak-low)/max(.001,peak));
    return mix(vec3(peak),lightColor(hue)*peak,chroma);
}
struct RoomHit {float d;float face;vec3 pos;vec3 normal;};
void plane(inout RoomHit hit,vec3 ro,vec3 rd,vec3 n,float k,float face){
    float denom=dot(n,rd);
    if(denom>.0001){
        float d=(k-dot(n,ro))/denom;
        if(d>.002 && d<hit.d){hit.d=d;hit.face=face;hit.pos=ro+rd*d;hit.normal=-normalize(n);}
    }
}
RoomHit roomHit(vec3 ro,vec3 rd){
    RoomHit h;h.d=80.;h.face=4.;h.pos=ro+rd*h.d;h.normal=vec3(0.,0.,-1.);
    plane(h,ro,rd,vec3( 1.,0.,0.),WALL_X,0.);
    plane(h,ro,rd,vec3(-1.,0.,0.),WALL_X,1.);
    plane(h,ro,rd,vec3(0.,-1.,0.),-FLOOR_Y,2.);
    plane(h,ro,rd,vec3(0.,1.,0.),CEIL_Y,3.);
    plane(h,ro,rd,vec3(0.,0.,1.),FAR_Z,4.);
    plane(h,ro,rd,vec3(0.,0.,-1.),7.,4.);
    // Recessed chamfered sections make an octagonal chamber, instead of
    // four flat LED screenshots. The upper and lower banks have rails.
    plane(h,ro,rd,vec3( 1.,.83,0.),WALL_X+.83*2.50,5.);
    plane(h,ro,rd,vec3(-1.,.83,0.),WALL_X+.83*2.50,5.);
    plane(h,ro,rd,vec3( 1.,-.90,0.),WALL_X+.90*1.78,6.);
    plane(h,ro,rd,vec3(-1.,-.90,0.),WALL_X+.90*1.78,6.);
    return h;
}
vec3 panelBank(vec2 xy,float d,float seed,float reflected){
    // Tall banks of beveled rectangular pixels, assembled in repeating
    // bays with hollow black-metal seams. Columns travel independently.
    vec2 g=xy*vec2(2.65,4.6);
    vec2 cell=floor(g),f=fract(g)-.5;
    float bank=floor(cell.x/9.);
    float column=mod(cell.x,9.);
    float h=hash(vec2(cell.x+seed,seed+2.4));
    float h2=hash(cell+vec2(seed,11.));
    float intensity=hash(vec2(cell.x+seed,bank+13.));
    float flow=fract(cell.y*.065+(1.+floor(h*3.))*uTime/CYCLE+h);
    // Bright heads followed by long fading rows of light.
    float head=1.-smoothstep(.0,.16,flow);
    float tail=exp(-flow*(2.65+1.5*h));
    float secondary=.5+.5*cos(TAU*(cell.y*.095+uTime/CYCLE*2.+h));
    float blink=.67+.33*sin(ph()*(2.+floor(h2*5.))+h2*TAU);
    float amp=(.028+tail*1.55+head*1.6+secondary*.055)*(.36+.64*h2)*blink;
    float occupied=step(.075,h2)*(.42+.58*step(.17,intensity));
    float joint=1.-step(8.,column);
    float fa=min(.18,.0035*d*d+.007+reflected*.032);
    float tile=(1.-smoothstep(.408-fa,.448+fa,abs(f.x)))*
               (1.-smoothstep(.345-fa,.405+fa,abs(f.y)));
    float panelBevel=(1.-smoothstep(.438-fa,.473+fa,abs(f.x)))*
                     (1.-smoothstep(.400-fa,.465+fa,abs(f.y)));
    float rim=max(0.,panelBevel-tile);
    float glass=.72+.28*smoothstep(-.39,.33,f.y);
    float lamp=amp*occupied*joint;
    vec3 tint=signalColor(fract(h*.53+h2*.90+.15*sin(ph()*2.+bank*.8)));
    vec3 col=vec3(.0025,.004,.013)+tint*(.008+rim*lamp*.075);
    col+=tint*lamp*tile*glass*2.18;
    col+=vec3(.55,.76,1.)*tile*head*head*lamp*.43;
    // Integrate over subpixel panels in the far field rather than sparkling.
    float minified=smoothstep(10.,23.,d);
    col=mix(col,tint*(.12+lamp*.12)*joint,minified*.72);
    // Very soft light spill beyond the diode face.
    col+=tint*lamp*bell(f.x,.50)*bell(f.y,.55)*.25*joint;
    float stream=bell(f.x,.07)*bell(flow-.05,.11)*joint;
    col+=tint*stream*.29;
    float seam=step(8.,column);
    col+=vec3(.012,.025,.065)*seam*bell(f.x,.12);
    return col;
}
vec3 roomSurface(RoomHit hit,vec3 rd,float extra,float reflected){
    vec3 p=hit.pos;float d=hit.d+extra;
    vec3 c=vec3(.004,.006,.015);
    float zfade=exp(-max(p.z,0.)*.028);
    if(hit.face<1.5){
        c=panelBank(vec2(p.z,p.y+2.05),d,hit.face*51.7,reflected)*zfade;
        // Interrupted bright vertical rails highlight each physical bay.
        float rail=bell(fract(p.z/3.396+.015)-.94,.024);
        c+=vec3(.19,.025,.32)*rail*(.25+.75*bell(p.y-.44,1.9))*zfade;
        c+=vec3(.015,.075,.16)*bell(p.y+1.37,.035);
    }else if(hit.face<2.5){
        // The floor base is matte black; only reflected emitters illuminate it.
        c=vec3(.002,.003,.008);
        float inlay=bell(abs(p.x)-2.65,.013)*(.35+.65*bell(fract(p.z*.33-uTime/CYCLE*2.)-.3,.28));
        c+=vec3(.04,.22,.58)*inlay;
    }else if(hit.face<3.5){
        float beam=bell(abs(p.x)-.80,.025)+bell(abs(p.x)-2.61,.035);
        float module=bell(fract(p.z*.33-uTime/CYCLE*3.)-.5,.39);
        c+=vec3(.12,.045,.58)*beam+vec3(.25,.055,1.)*module*beam*1.3;
        // Recessed overhead matrix, its own spatial plane rather than a black lid.
        float pocket=.55+.45*bell(p.x,.62);
        vec3 overhead=panelBank(vec2(p.x*1.3,p.z*.72),d,181.,reflected);
        c+=overhead*pocket*.67;
        c+=vec3(.24,.035,.6)*bell(length(vec2(p.x,(p.z-5.1)*.78)),.95)*.48;
        c+=vec3(.012,.022,.052)*bell(fract(p.z/3.4)-.5,.036);
    }else if(hit.face<4.5){
        // Remote vertical data facade is a separate plane beyond the core.
        c=panelBank(vec2(p.x*.9,p.y+2.05),d,104.6,reflected)*.48;
        float arch=bell(length(vec2(p.x,p.y-.28))-2.05,.055);
        c+=vec3(.13,.025,.60)*arch*.7;
    }else{
        // Chamfered aluminum light coves bridge the wall, roof and floor.
        float rail=bell(fract(p.z*.294)-.5,.15);
        float strip=bell(abs(p.x)-(hit.face<5.5?3.12:3.36),.027);
        c+=vec3(.022,.035,.09)*rail;
        c+=vec3(.075,.33,.88)*strip*(.42+.58*rail);
        c+=vec3(.06,.013,.12)*bell(abs(p.x)-3.35,.29)*zfade;
    }
    // A fine atmospheric veil gradually conceals distant panels.
    vec3 fog=vec3(.023,.008,.072)+vec3(.008,.028,.055)*bell(p.y-.3,2.2);
    return mix(c,fog,1.-exp(-d*.026));
}
vec3 coreCenter(){
    return vec3(.10*sin(ph()),-.04+.06*sin(ph()*2.),4.42+.09*cos(ph()));
}
float sphereHit(vec3 ro,vec3 rd,vec3 center,float radius){
    vec3 oc=ro-center;float b=dot(oc,rd),c=dot(oc,oc)-radius*radius;
    float disc=b*b-c;
    if(disc<=0.)return 80.;
    float t=-b-sqrt(disc);return t>.002?t:80.;
}
vec3 orient(vec3 n,float a){
    n.xy=spin(-.21)*n.xy;n.xz=spin(a)*n.xz;return n;
}
vec3 unorient(vec3 n,float a){
    n.xz=spin(-a)*n.xz;n.xy=spin(.21)*n.xy;return n;
}
vec3 coreSurface(vec3 ro,vec3 rd,float dist,vec3 center,float extra){
    vec3 p=ro+rd*dist,n=normalize(p-center);
    float a=ph()*2.;
    vec3 rn=orient(n,a);
    // Separate polished rectangular / slanted facets, each with a constant
    // geometric normal. Reflections really come from the chamber walls.
    float theta=atan(rn.z,rn.x);
    float lat=asin(clamp(rn.y,-.9999,.9999));
    vec2 grid=vec2(theta/TAU*52.,lat/PI*27.);
    grid.x+=mod(floor(grid.y),2.)*.5;
    vec2 cid=floor(grid),ff=fract(grid)-.5;
    float ctheta=(cid.x+.5-mod(cid.y,2.)*.5)*TAU/52.;
    float clat=(cid.y+.5)*PI/27.;
    vec3 tileN=vec3(cos(clat)*cos(ctheta),sin(clat),cos(clat)*sin(ctheta));
    vec3 nn=normalize(mix(n,unorient(tileN,a),.87));
    vec3 rr=reflect(rd,nn);
    RoomHit ref=roomHit(p+nn*.01,rr);
    vec3 reflection=roomSurface(ref,rr,dist+extra,.48);
    if(ref.face>1.5 && ref.face<2.5){
        vec3 bounceDir=reflect(rr,vec3(0.,1.,0.));
        RoomHit bounceHit=roomHit(ref.pos+vec3(0.,.004,0.),bounceDir);
        reflection+=roomSurface(bounceHit,bounceDir,dist+extra,.78)*.55;
    }
    float h=hash(cid+vec2(73.,32.));
    float cellEdge=max(abs(ff.x),abs(ff.y));
    float tile=1.-smoothstep(.43,.49,cellEdge);
    float frame=1.-smoothstep(.465,.50,cellEdge);
    float fres=.18+.82*pow(1.-sat(dot(n,-rd)),2.45);
    float metallic=.40+.60*h;
    float lightPulse=pow(.5+.5*sin(ph()*3.+cid.x*.7+cid.y*.32),9.);
    vec3 internal=signalColor(fract(h+.10*sin(ph()*2.)))*step(.86,h)*lightPulse;
    vec3 c=reflection*(1.20+1.40*metallic)*tile;
    c+=vec3(.005,.004,.013)*tile+internal*1.28*tile;
    float bounce=.046+.08*pow(.5+.5*sin(ctheta*2.+ph()),2.);
    c+=signalColor(hash(cid+84.))*bounce*(.35+.65*h)*tile;
    // Individual data facets catch bright, independently varying glints.
    float pin=pow(.5+.5*cos(ph()*8.+h*TAU+cid.y*.31),24.);
    vec3 spark=signalColor(hash(cid+32.));
    c+=spark*step(.60,h)*pin*2.25*tile;
    c+=vec3(.74,.91,1.)*step(.975,h)*pin*.98*tile;
    c+=vec3(.035,.10,.23)*(frame-tile)*fres;
    // Broad varicolored softbox reflections plus sharp, crystalline glints.
    vec3 lamp=normalize(vec3(-.58,.78,-.9));
    float spec=pow(sat(dot(reflect(-lamp,nn),-rd)),48.);
    float spec2=pow(sat(dot(reflect(-normalize(vec3(.78,.15,-.66)),nn),-rd)),31.);
    c+=vec3(.62,.84,1.)*spec*3.2*tile;
    c+=vec3(.77,.09,.6)*spec2*1.82*tile;
    c+=mix(vec3(.24,.045,.72),vec3(.015,.50,.79),.5+.5*n.x)*fres*.85;
    c*=exp(-extra*.065);
    return c;
}
// Closest visible point between a sightline and a finite illuminated shaft.
float shaft(vec3 ro,vec3 rd,float limit,vec3 src,vec3 axis,float len,float radius,float spread){
    vec3 v=src-ro;
    float k=dot(rd,axis);
    float along=clamp((k*dot(v,rd)-dot(v,axis))/max(.0001,1.-k*k),0.,len);
    vec3 q=v+axis*along;
    float depth=clamp(dot(q,rd),0.,limit);
    float r=length(q-rd*depth);
    float w=radius+along*spread+.56*depth/uSize.y;
    return (bell(r,w)+.18*bell(r,w*3.8))*exp(-.16*along);
}
vec3 lightShow(vec3 ro,vec3 rd,float limit,vec3 center){
    vec3 c=vec3(0.);
    float t=ph();
    for(int i=0;i<10;i++){
        float j=float(i);
        float a=j*2.4+t*(1.+mod(j,2.));
        vec3 n=normalize(vec3(cos(a),sin(a),-.33+.30*sin(t*3.+j)));
        vec3 src=center+CORE_R*n;
        vec3 hue=signalColor(fract(.21+j*.38197));
        float flash=pow(.5+.5*sin(t*9.+j*3.1),5.);
        float intensity=(.08+flash)*(1.+sat(uBass)*.6);
        vec3 axis=normalize(n+vec3(.26*sin(j+t*4.),.27*cos(t*3.+j),-.42));
        c+=hue*intensity*shaft(ro,rd,limit,src,axis,7.,.028,.046)*1.9;
        vec3 q=src-ro;
        float r=length(q-rd*clamp(dot(q,rd),0.,limit));
        c+=(hue+.35)*intensity*(bell(r,.08)*3.+bell(r,.31)*.55);
        // Stagger emitters along the walls, sweeping across the dance floor.
        float side=mod(j,2.)*2.-1.;
        vec3 start=vec3(side*3.54,-1.76+4.84*fract(j*.618),3.5+floor(j*.5)*2.45);
        vec3 end=vec3(-side*3.52,.53+2.7*sin(t*(2.+mod(j,3.))+j*1.62),
                      start.z+2.25*cos(t*2.+j));
        vec3 path=end-start;
        c+=hue*shaft(ro,rd,limit,start,normalize(path),length(path),.009,.0007)
             *(.62+.42*cos(t*5.+j))*1.75;
    }
    return c;
}
vec3 atmosphere(vec3 ro,vec3 rd,float maxD,vec3 center){
    vec3 c=vec3(0.);
    // Diffuse overhead shafts from two independent ceiling light wells.
    // A small fixed sample count is sufficient for soft, broad scattering.
    for(int i=0;i<7;i++){
        float k=(float(i)+.5)/7.;
        float d=min(maxD,23.)*k;
        vec3 p=ro+rd*d;
        float z=p.z;
        float width=.20+.26*(CEIL_Y-p.y);
        float cone=bell(p.x+.74-.22*(CEIL_Y-p.y),width)*bell(z-5.0,1.45);
        float cone2=bell(p.x-1.10+.28*(CEIL_Y-p.y),width*.92)*bell(z-12.6,2.0);
        float dust=.65+.35*sin(p.x*2.+p.z*.83+ph());
        float sweep=.75+.25*cos(ph()*2.+z*.14);
        c+=(vec3(.78,.045,.84)*cone+vec3(.065,.43,.86)*cone2)*dust*sweep*.085*min(maxD,23.);
    }
    // Ceiling spots bloom into the airborne haze.
    for(int j=0;j<3;j++){
        float z=4.8+float(j)*3.25;
        vec3 v=vec3(0.,3.35,z)-ro;
        float r=length(v-rd*clamp(dot(v,rd),0.,maxD));
        vec3 lamp=mix(vec3(.95,.035,.72),vec3(.08,.63,1.),.5+.5*sin(ph()*4.+z));
        c+=(lamp+.54)*bell(r,.16)*2.8+lamp*bell(r,.87)*.75;
    }
    // Thin optical halo around the suspended object.
    vec3 oc=center-ro;float t=dot(oc,rd);
    if(t>0. && t<maxD+CORE_R){
        float r=length(oc-rd*t);
        c+=vec3(.14,.07,.55)*bell(r-CORE_R,.19)*.36;
    }
    return c;
}
vec3 particles(vec3 ro,vec3 rd,float maxD){
    vec3 c=vec3(0.);
    // Six independent depth planes: larger, defocused foreground particles
    // pass quickly; smaller midground and distance particles recede slowly.
    for(int i=0;i<6;i++){
        float j=float(i);
        float z=1.10+j*j*.57;
        float d=(z-ro.z)/rd.z;
        if(d<=0.||d>maxD)continue;
        vec3 p=ro+rd*d;
        float scale=1.30+j*.14;
        vec2 v=p.xy*scale;
        float colID=floor(v.x);
        float seed=hash(vec2(colID,j+97.));
        v.y+=uTime/CYCLE*(4.+floor(seed*3.)+floor(j*.5));
        vec2 id=floor(v),f=fract(v)-.5;
        // Repeat vertically so the native fallback loops at exactly 19.5.
        float speed=4.+floor(seed*3.)+floor(j*.5);
        float row=mod(id.y,speed);
        float h=hash(vec2(id.x+27.*j,row+67.));
        vec2 offset=(vec2(hash(vec2(id.x,row+11.)),hash(vec2(id.x,row+17.)))-.5)*.51;
        vec2 delta=f-offset;
        float exist=step(.83,h);
        float blur=mix(.069,.017,smoothstep(0.,4.,j));
        float stretch=.022+.029*h;
        float shape=bell(delta.x,blur)*bell(delta.y,blur+stretch);
        float halo=bell(delta.x,blur*2.5)*bell(delta.y,(blur+stretch)*2.);
        float amp=(.11+.36*smoothstep(1.,3.,j))*exist;
        float edge=(1.-smoothstep(.37,.49,abs(f.x)))*(1.-smoothstep(.37,.49,abs(f.y)));
        c+=signalColor(hash(vec2(id.x,j+row)))*(shape+halo*.14)*amp*edge;
    }
    return c;
}
vec3 scene(vec3 ro,vec3 rd){
    RoomHit hit=roomHit(ro,rd);
    vec3 center=coreCenter();
    float td=sphereHit(ro,rd,center,CORE_R);
    float sceneDepth=min(hit.d,td);
    vec3 c;
    if(td<hit.d){
        c=coreSurface(ro,rd,td,center,0.);
    }else if(hit.face>1.5 && hit.face<2.5){
        // The dark, slightly rough mirror floor reflects the actual chamber
        // and the suspended core with perspective-correct occlusion.
        vec3 p=hit.pos;
        vec3 rr=reflect(rd,vec3(0.,1.,0.));
        vec3 origin=p+vec3(0.,.004,0.);
        RoomHit rh=roomHit(origin,rr);
        float sd=sphereHit(origin,rr,center,CORE_R);
        float lim=min(sd,rh.d);
        vec3 rc=sd<rh.d?coreSurface(origin,rr,sd,center,hit.d):
            roomSurface(rh,rr,hit.d,.74);
        rc+=lightShow(origin,rr,lim,center);
        float fres=.34+.55*pow(1.-abs(rd.y),3.);
        float wet=exp(-lim*.036-hit.d*.028);
        float grain=hash(floor(p.xz*vec2(95.,38.)));
        float closeDetail=1.-smoothstep(3.7,9.8,hit.d);
        float stone=hash(floor(p.xz*vec2(28.,18.)));
        float illuminated=smoothstep(.035,.24,max(rc.r,max(rc.g,rc.b)));
        float tiles=bell(fract(p.z*.74)-.5,.012)+bell(fract(p.x*.48)-.5,.012);
        float rough=.89+closeDetail*illuminated*((grain-.5)*.22+(stone-.5)*.24-.25*sat(tiles));
        c=roomSurface(hit,rd,0.,0.)*.29+rc*fres*wet*rough;
        // Narrow illuminated seams and soft pools below the distant side walls.
        c+=vec3(.06,.017,.14)*bell(abs(p.x)-2.7,.46)*bell(p.z-6.,5.)*.52;
        c+=vec3(.012,.08,.19)*bell(abs(p.x)-2.95,.24)*.48;
    }else{
        c=roomSurface(hit,rd,0.,0.);
    }
    c+=lightShow(ro,rd,sceneDepth,center);
    c+=atmosphere(ro,rd,sceneDepth,center);
    c+=particles(ro,rd,sceneDepth);
    return c;
}
void main(){
    vec2 pixel=FlutterFragCoord().xy;
    vec2 uv=vec2((2.*pixel.x-uSize.x)/uSize.y,(uSize.y-2.*pixel.y)/uSize.y);
    // Portrait framing widens the lens just enough to preserve the side banks.
    float aspect=uSize.x/uSize.y;
    float lens=mix(1.03,.78,smoothstep(.6,1.5,aspect));
    vec3 ro=vec3(.17*sin(ph()),.20+.035*cos(ph()*2.),-.25+.08*cos(ph()));
    vec3 rd=normalize(vec3(uv.x*lens-.025*sin(ph()),uv.y*lens+.025,1.));
    vec3 c=scene(ro,rd);
    float vignette=1.-.18*smoothstep(.55,1.14,length(uv*vec2(.74,.82)));
    c*=vignette*(1.+.19*sat(uBass));
    c=1.-exp(-max(c,0.)*1.36);
    c=pow(c,vec3(.85));
    fragColor=vec4(clamp(grade(c),0.,1.),1.);
}
