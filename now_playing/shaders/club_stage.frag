#include <flutter/runtime_effect.glsl>

// Club Stage: projection-mapped triangle tunnel, video walls, choreographed
// moving heads, laser scanners and active fixture banks. The photo supplies
// the real architectural depth; every part of the show is animated.
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
uniform sampler2D uStagePlate;
out vec4 fragColor;
const float ASPECT=1.777;
const float TAU=6.2831853;
vec2 mt(vec2 p){return vec2(p.x*ASPECT,p.y);}
float bell(float d,float width){float x=d/max(width,.0001);return exp(-x*x);}
float pulse(float x){return .5+.5*sin(x);}
float beat(float x){return pow(pulse(x),3.);}
vec3 colorLight(vec3 c){
    float peak=max(c.r,max(c.g,c.b));
    return peak>.045?c/max(peak,.30):vec3(.48);
}
vec3 whiteCore(vec3 c){return mix(c,vec3(1.),.27);}
vec3 hueAt(vec3 a,vec3 b,vec3 c,float phase){
    float u=fract(phase);
    return u<.3333?mix(a,b,u*3.):
        u<.6667?mix(b,c,(u-.3333)*3.):mix(c,a,(u-.6667)*3.);
}

// Truss coordinates: LED pixels actually race along the photographed
// metalwork, with independently gated banks and alternating bursts.
vec2 seg(vec2 p,vec2 a,vec2 b,float offset){
    vec2 v=b-a;
    float x=clamp(dot(p-a,v)/max(dot(v,v),.00001),0.,1.);
    return vec2(length(p-a-x*v),offset+x*length(v));
}
vec3 truss(vec2 p,vec2 top,vec2 left,vec2 right,
           vec3 a,vec3 b,float t,float id,float bass){
    top=mt(top);left=mt(left);right=mt(right);
    float side=length(left-top), base=length(right-left);
    vec2 s=seg(p,top,left,0.);
    vec2 v=seg(p,left,right,side);
    if(v.x<s.x)s=v;
    v=seg(p,right,top,side+base);
    if(v.x<s.x)s=v;
    float path=s.y/(side*2.+base);
    float fast=beat(path*TAU*3.-t*6.6+id*1.7);
    float chase=beat(path*TAU-t*3.2+id*2.3);
    float bank=.12+.88*beat(t*2.1-id*1.4);
    float pixels=.45+.55*pow(pulse(path*TAU*40.),2.);
    vec3 hue=mix(a,b,pulse(path*TAU*2.-t*1.6+id));
    float gain=(.06+.40*fast+.71*chase+.50*bank+.24*bass)*pixels;
    return gain*(whiteCore(hue)*bell(s.x,.0027)*.94+
           hue*(bell(s.x,.008)*.55+bell(s.x,.026)*.20));
}

// Triangle radius for a 3D triangular tunnel viewed down its axis. Equal
// changes in depth produce accelerating expansion toward the camera.
float triRadius(vec2 q){
    return max(q.y/.192,(abs(q.x)*2.43-q.y)/.317);
}
vec3 tunnel(vec2 uv,vec3 a,vec3 b,vec3 c,float t,float bass){
    vec2 q=uv-vec2(.5,.410);
    // Log-spaced frames advance toward the camera. Slow acceleration
    // and a little rotation per individual hoop form a genuine 3D
    // projection tunnel, while its edges remain straight.
    float rough=max(.001,triRadius(q));
    // Nearly halve the number of visible hoops. Scaling advance by the
    // same density ratio preserves the existing forward travel speed.
    const float density=1.35;
    float advance=(t*1.61+.20*sin(t*1.6)+.22*sin(t*.49))*(density/2.65);
    float index=floor(log2(rough)*density-advance+.5);
    float ringRadius=exp2((index+advance)/density);
    float roll=.045*sin(t*.76)+.058*sin(log2(ringRadius)*1.18-t*.86);
    vec2 physical=mt(q);
    physical=mat2(cos(roll),sin(roll),-sin(roll),cos(roll))*physical;
    q=vec2(physical.x/ASPECT,physical.y);
    float radius=max(.0008,triRadius(q));
    float z=log2(radius);
    float phase=z*density-advance-index;
    float width=(.026+.024*min(radius,1.6))*(density/2.65);
    float ring=bell(phase,width);
    float bloom=bell(phase,width*3.5);
    float halo=bell(phase,width*7.6);
    float visible=smoothstep(.065,.15,radius)*(1.-smoothstep(1.75,2.9,radius));
    float ceiling=(1.-smoothstep(.67,.83,uv.y));
    float az=atan(q.y,q.x+.000001);
    float runner=.48+.52*beat(az*3.+t*4.5-index*.73);
    float energy=.74+.39*pulse(t*.88)+.22*bass;
    // Alternate rings slide through the palette. Segment chases travel
    // around their angular perimeter while the entire ring expands.
    vec3 hue=hueAt(a,b,c,index*.27+t*.085+az*.11);
    vec3 lines=whiteCore(hue)*ring*(.76+.32*runner)+
          hue*(bloom*.40+halo*.09)*runner;
    // The physical display also shows moving field detail between hoops.
    float inWall=1.-smoothstep(.96,1.01,radius);
    float ribbons=beat(az*7.+z*8.-t*3.);
    float field=beat(z*4.6-t*2.4+sin(az*5.+t)*1.4);
    vec3 surface=hue*(ribbons*.07+field*.11)*inWall;
    return (lines*visible*ceiling+surface)*energy;
}

// Active side video walls: full-screen LED content changes continuously
// between diagonal ribbons, geometric waves, and radial-outward patterns.
// Local screen coordinates preserve the shape and pixel grid of each panel.
vec3 videoWall(vec2 uv,vec2 center,vec2 halfSize,vec3 a,vec3 b,vec3 c,float t,float side,float bass){
    vec2 w=(uv-center)/halfSize;
    float edge=max(abs(w.x),abs(w.y));
    float mask=1.-smoothstep(.965,1.,edge);
    if(edge>1.04)return vec3(0.);
    vec2 p=w;
    p.x*=.8;
    float travel=p.y*5.5+abs(p.x)*3.6-t*4.6*side;
    float wave=pow(pulse(travel+sin(p.y*3.-t)*1.2),4.);
    float bars=pow(pulse(p.x*9.+p.y*3.+t*5.2),5.);
    float radial=pow(pulse(length(p*vec2(1.,.73))*15.-t*5.6),5.);
    float geom=pow(pulse(max(abs(p.x),abs(p.y))*17.-t*5.2),5.);
    float cue=pulse(t*.42+side*.7);
    float cue2=pulse(t*.32+2.);
    float display=mix(mix(wave,radial,cue),mix(bars,geom,cue2),.36+.28*sin(t*.29));
    float pixels=.76+.24*pulse(p.y*TAU*47.);
    float vertical=pulse(p.y*6.-t*2.);
    vec3 ink=hueAt(a,b,c,p.y*.27+p.x*.15+t*.14+side*.2);
    float gain=.65+.38*beat(t*2.4+side)+.18*bass;
    vec3 art=ink*(.09+display*1.28+vertical*.11)+whiteCore(ink)*pow(display,4.)*.75;
    // LED content is bounded by the screen, not drawn across the crowd.
    float border=bell(abs(edge-.95),.025);
    return art*mask*gain*pixels+ink*border*.12;
}

// Fixture head + broad projected theatrical shaft. The spot is attached
// to an actual rig position, pivots independently and fades in/out in
// the moving-head sequence. Shafts are much wider than laser cores.
vec3 headBeam(vec2 p,vec2 origin,float angle,float width,vec3 hue,float intensity,float t,float seed){
    vec2 v=p-mt(origin);
    vec2 dir=vec2(cos(angle),sin(angle));
    float along=dot(v,dir), d=abs(v.x*dir.y-v.y*dir.x);
    float gate=smoothstep(-.009,.018,along)*(1.-smoothstep(.72,1.27,along));
    float divergence=.005+max(along,0.)*width;
    float air=.63+.37*pulse(along*12.-t*2.6+seed);
    float beam=bell(d,divergence)*gate*air;
    float center=bell(d,divergence*.20)*gate;
    float lamp=bell(length(v),.006);
    float halo=bell(length(v),.020);
    return intensity*(hue*(beam*.48+halo*.25)+whiteCore(hue)*(lamp*.96+center*.14));
}
vec3 scanner(vec2 p,vec2 origin,float angle,float span,vec3 hue,float intensity,float t,float seed){
    vec2 v=p-mt(origin);
    float gl=0.,bloom=0.;
    // Five rays per scanning head produce expanding and contracting fans.
    for(int j=0;j<5;j++){
        float k=float(j)-2.;
        float x=angle+k*span;
        vec2 dir=vec2(cos(x),sin(x));
        float along=dot(v,dir),d=abs(v.x*dir.y-v.y*dir.x);
        float gate=smoothstep(-.004,.016,along)*(1.-smoothstep(1.15,1.95,along));
        float w=.0012+.0008*max(along,0.);
        float scan=.55+.45*pulse(float(j)*1.9-t*4.4+seed);
        gl+=bell(d,w)*gate*scan;
        bloom+=bell(d,w*5.2)*gate*scan;
    }
    return intensity*(whiteCore(hue)*gl*.78+hue*bloom*.26);
}

// Discrete light modules on the photographed upright scaffolding and top
// trusses. Moving bank chase makes the previously dead rig come alive.
vec3 lampBank(vec2 p,vec2 start,vec2 end,vec3 a,vec3 b,float time,float phase,float count,float bass){
    vec2 aa=mt(start), bb=mt(end);
    vec2 v=bb-aa;
    float pos=clamp(dot(p-aa,v)/dot(v,v),0.,1.)*(count-1.);
    float i=floor(pos+.5);
    vec2 center=mix(aa,bb,i/(count-1.));
    vec2 q=p-center;
    float chase=beat(i*.92-time*5.+phase);
    float pair=beat(i*1.57+time*3.2-phase);
    float bank=.08+.70*chase+.62*pair+.22*bass;
    vec3 hue=mix(a,b,pulse(i*.82+time*1.55+phase));
    float lens=bell(q.x,.006)*bell(q.y,.006);
    float wash=bell(length(q),.020);
    return bank*(whiteCore(hue)*lens*.98+hue*wash*.24);
}

void main(){
    vec2 screen=FlutterFragCoord().xy/max(uSize,vec2(1.));
    float aspect=uSize.x/max(uSize.y,1.);
    // Portrait keeps the projection aperture and audience. Wide views show
    // the entire multi-bank festival rig and both video walls.
    vec2 crop=vec2(min(1.,aspect/ASPECT),min(1.,ASPECT/aspect));
    float t=uTime;
    float bass=clamp(uBass,0.,1.);
    float zoom=1.008+.009*sin(t*.27);
    vec2 uv=.5+(screen-.5)*crop/zoom+vec2(.002*sin(t*.28),.002*cos(t*.21));
    vec2 p=mt(uv);
    vec3 a=colorLight(uA),b=colorLight(uB),c=colorLight(uC);

    // Dynamic side CO2 / haze: localized movement leaves metal, audience
    // and decks unwarped. The light wash below animates the smoke volume.
    float outerFog=(1.-smoothstep(.09,.24,uv.x))+smoothstep(.76,.91,uv.x);
    float fogBand=smoothstep(.22,.38,uv.y)*(1.-smoothstep(.62,.73,uv.y));
    float fogMask=outerFog*fogBand;
    vec2 flow=vec2(sin(uv.y*21.-t*.85)+.4*sin(uv.y*41.+t*.38),
                    cos(uv.x*34.+t*.62)-.6*sin(uv.y*18.-t*.65));
    vec3 photo=texture(uStagePlate,clamp(uv+flow*fogMask*.014,vec2(0.),vec2(1.))).rgb;
    float lum=dot(photo,vec3(.2126,.7152,.0722));
    float high=max(photo.r,max(photo.g,photo.b));
    float chr=high-min(photo.r,min(photo.g,photo.b));
    vec3 ambient=mix(a,b,smoothstep(-.025,.12,photo.r-photo.g));
    vec3 base=vec3(lum*.65)+ambient*chr*.90;
    base*=.90+.17*pulse(t*.91)+.10*bass;
    vec3 col=base;

    // Black LED substrates give the video walls real contrast and weight.
    // The outermost displays sit deeper in the atmosphere of the wings.
    vec2 sidePanel=abs(uv-vec2(.5,.421));
    vec2 innerPanel=vec2(abs(sidePanel.x-.253)/.043,sidePanel.y/.166);
    float innerMask=1.-smoothstep(.96,1.04,max(innerPanel.x,innerPanel.y));
    vec2 outerPanel=vec2(abs(sidePanel.x-.413)/.048,abs(uv.y-.448)/.123);
    float outerMask=1.-smoothstep(.96,1.04,max(outerPanel.x,outerPanel.y));
    col*=1.-.87*innerMask-.58*outerMask;
    // 4 vertical wings show video visuals that are not hidden by album art.
    col+=videoWall(uv,vec2(.247,.421),vec2(.041,.163),a,b,c,t,-1.,bass);
    col+=videoWall(uv,vec2(.753,.421),vec2(.041,.163),b,a,c,t,1.,bass);
    col+=videoWall(uv,vec2(.087,.448),vec2(.046,.120),b,c,a,t+1.7,-1.,bass)*.54;
    col+=videoWall(uv,vec2(.913,.448),vec2(.046,.120),a,c,b,t+1.7,1.,bass)*.54;
    // A row of pixel-mapped stage risers moves across the base.
    col+=videoWall(uv,vec2(.5,.625),vec2(.30,.019),a,b,c,t*.92,1.,bass)*.76;

    // A genuine moving 3D projection tunnel is the centrepiece, with
    // separate chases on the actual three triangular metal frames.
    col+=tunnel(uv,a,b,c,t,bass);
    col+=truss(p,vec2(.500,.094),vec2(.291,.599),vec2(.710,.599),a,b,t,0.,bass)*.70;
    col+=truss(p,vec2(.501,.270),vec2(.376,.591),vec2(.625,.591),b,c,t,1.,bass)*.62;
    col+=truss(p,vec2(.501,.407),vec2(.433,.586),vec2(.568,.586),c,a,t,2.,bass)*.62;

    // Pixel-mapped banks across both towers, upper rig, and stage floor.
    col+=lampBank(p,vec2(.165,.075),vec2(.162,.606),a,b,t,0.,12.,bass);
    col+=lampBank(p,vec2(.821,.079),vec2(.827,.606),b,a,t,2.4,12.,bass);
    col+=lampBank(p,vec2(.224,.077),vec2(.390,.077),a,b,t,.7,7.,bass);
    col+=lampBank(p,vec2(.610,.077),vec2(.776,.077),b,a,t,2.,7.,bass);
    col+=lampBank(p,vec2(.218,.220),vec2(.375,.220),b,c,t,2.7,6.,bass);
    col+=lampBank(p,vec2(.625,.220),vec2(.782,.220),a,c,t,4.5,6.,bass);
    col+=lampBank(p,vec2(.185,.609),vec2(.815,.609),a,b,t,1.2,22.,bass);

    // Choreographed 12-head rig with alternating mirrored sweeps, fan-outs,
    // crossing passes and tempo-like intensity chases. All fixture lenses
    // are also emissive so the background lights themselves visibly move.
    vec3 beams=vec3(0.);
    float formation=pulse(t*.60);
    for(int j=0;j<6;j++){
        float k=float(j);
        float side=j<3?-1.:1.;
        float n=mod(k,3.);
        float x=.5+side*(.119+n*.072);
        float y=.075;
        float angle=1.5708+side*(.24+.72*sin(t*.88+formation*2.+n*.44));
        float on=.10+.90*beat(t*2.9-n*.95+side*.83);
        vec3 hue=hueAt(a,b,c,k*.17+t*.12);
        beams+=headBeam(p,vec2(x,y),angle,.055+.036*pulse(t*.77+k),hue,on*(.94+.22*bass),t,k);
        float x2=.5+side*(.14+n*.071);
        float angle2=-1.5708+side*(.27+.78*sin(t*.71-n*.39+formation*1.8));
        float on2=.12+.88*beat(t*2.5+n*1.1-side*1.1);
        vec3 hue2=hueAt(b,a,c,k*.19+t*.10+0.35);
        beams+=headBeam(p,vec2(x2,.607),angle2,.072+.04*pulse(t*.55+k),hue2,on2*(.93+.24*bass),t,k+7.);
    }
    // Tower heads independently pivot across the audience above the deck.
    for(int j=0;j<4;j++){
        float k=float(j);
        float side=j<2?-1.:1.;
        float n=mod(k,2.);
        vec2 origin=vec2(.5+side*.335,.27+n*.165);
        float angle=side<0.?(.14+.67*sin(t*.83+n*.8)):(3.0-.67*sin(t*.79+n*.8+1.));
        float on=.16+.84*beat(t*3.1-n*1.4+side*1.3);
        beams+=headBeam(p,origin,angle,.071,hueAt(a,b,c,k*.19+t*.16),on,t,k+14.);
    }

    // Laser banks sweep in and out of the same timed formations. Their
    // fan spread, hue, gate and angle all change, not only one spotlight.
    float fan=.047+.093*pulse(t*1.15);
    vec3 lasers=scanner(p,vec2(.22,.59),-1.73+.77*sin(t*.88),fan,b,.35+.65*beat(t*2.2),t,1.);
    lasers+=scanner(p,vec2(.78,.59),-1.41-.77*sin(t*.88),fan,a,.35+.65*beat(t*2.2),t,2.);
    lasers+=scanner(p,vec2(.36,.079),1.36+.56*cos(t*.94),fan*.75,c,.32+.68*beat(t*2.2+2.1),t,3.);
    lasers+=scanner(p,vec2(.64,.079),1.78-.56*cos(t*.94),fan*.75,b,.32+.68*beat(t*2.2+2.1),t,4.);
    float audienceMask=1.-smoothstep(.64,.79,uv.y);
    col+=(beams*1.10+lasers)*audienceMask;

    // Moving volumetric colour across side smoke and audience, lit by
    // the stage instead of static purple clouds. Bound the amplitude
    // smoothly: no full-frame white strobe.
    float hazeRoll=pulse(uv.y*21.+uv.x*9.-t*2.)*.6+.4;
    float hazeEnergy=.26+.33*beat(t*2.5)+.16*bass;
    col+=mix(a,b,pulse(uv.x*8.-t*.83))*fogMask*hazeRoll*hazeEnergy;
    float crowd=smoothstep(.60,.65,uv.y)*(1.-smoothstep(.76,.81,uv.y));
    float wash=bell(uv.x-(.5+.47*sin(t*1.22)),.19);
    float wash2=bell(uv.x-(.5-.47*sin(t*.91)),.14);
    col+=base*crowd*(a*wash+b*wash2)*(1.6+.8*bass);
    col+=(a*wash+b*wash2)*crowd*(.035+.035*bass);
    float deck=smoothstep(.80,.97,uv.y);
    col+=base*deck*mix(b,a,pulse(uv.x*11.+t*3.4))*(.55+.40*bass);

    // Preserve dramatic blacks and detail while allowing stage highlights
    // to survive VYBE's background dimming and album artwork overlay.
    col=vec3(1.)-exp(-max(col,vec3(0.))*1.30);
    float vignette=1.-.12*dot(screen-.5,screen-.5);
    fragColor=vec4(clamp(col*vignette,0.,1.),1.);
}
