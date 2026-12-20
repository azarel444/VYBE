#include <flutter/runtime_effect.glsl>

// Club Stage: a photographic festival venue with live, fixture-anchored
// lasers, animated LED chases and moving atmospheric illumination.
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
uniform sampler2D uStagePlate;
out vec4 fragColor;

const float ASPECT = 1.777;
const float TAU = 6.2831853;

vec2 metric(vec2 p) { return vec2(p.x * ASPECT, p.y); }
float glow(float d, float w) {
    float x = d / max(w, .0001);
    return exp(-x*x);
}
vec3 lightColor(vec3 c) {
    // Preserve the album hue but give every light a usable highlight level.
    float peak = max(c.r, max(c.g,c.b));
    return peak > .045 ? c / max(peak,.30) : vec3(.48);
}
vec3 luminous(vec3 c) {
    return mix(c,vec3(1.),.37);
}

// Distance AND cumulative path coordinate along a physical LED truss.
vec2 segment(vec2 p, vec2 a, vec2 b, float offset) {
    vec2 v=b-a;
    float q=clamp(dot(p-a,v)/dot(v,v),0.,1.);
    return vec2(length(p-a-q*v),offset+q*length(v));
}
vec3 triangularTruss(vec2 p, vec2 top, vec2 left, vec2 right,
                     vec3 hue, float time, float phase, float bass) {
    top=metric(top);left=metric(left);right=metric(right);
    float side=length(left-top), bottom=length(right-left);
    vec2 s=segment(p,top,left,0.);
    vec2 test=segment(p,left,right,side);
    if(test.x<s.x) s=test;
    test=segment(p,right,top,side+bottom);
    if(test.x<s.x) s=test;
    float walk=s.y*TAU/(side*2.+bottom);
    // Two independent bands of light chase around the fixed truss.
    float wave=.5+.5*sin(3.*walk-time*2.9+phase);
    float chase=pow(wave,6.);
    float fill=.48+.60*chase+.11*sin(walk+time*1.3+phase)+.18*bass;
    float core=glow(s.x,.0028);
    float border=glow(s.x,.0078);
    float mist=glow(s.x,.024);
    return (luminous(hue)*core*.94+hue*(border*.43+mist*.17))*fill;
}

// An actual fan of three laser rays, not screen-space streaks. They always
// pivot around the same rig fixture and illuminate airborne haze.
vec3 laserFan(vec2 p, vec2 origin, float angle, float spread,
              vec3 hue, float energy, float time, float seed) {
    vec2 v=p-metric(origin);
    float cone=0.,core=0.,haze=0.;
    for(int j=0;j<3;j++){
        float a=angle+(float(j)-1.)*spread;
        vec2 dir=vec2(cos(a),sin(a));
        float along=dot(v,dir);
        float dist=abs(v.x*dir.y-v.y*dir.x);
        float valid=smoothstep(-.006,.012,along)*(1.-smoothstep(1.05,1.85,along));
        float shimmer=.82+.18*sin(along*14.-time*3.1+seed+float(j)*1.9);
        core+=glow(dist,.00135+.0008*max(along,0.))*valid*shimmer;
        cone+=glow(dist,.005+max(along,0.)*.007)*valid;
        haze+=glow(dist,.017+max(along,0.)*.027)*valid;
    }
    float lamp=glow(length(v),.006);
    return energy*(luminous(hue)*(core*.62+lamp*.8)+hue*(cone*.22+haze*.059));
}

// A slower stage wash has a much wider volume than a laser. It lights
// the smoke, crowd and booth from fixed fixtures in the real photograph.
float wash(vec2 p,vec2 origin,vec2 target,float width){
    vec2 v=p-metric(origin),ray=metric(target-origin);
    float len=length(ray);
    vec2 dir=ray/max(len,.001);
    float along=dot(v,dir);
    float d=abs(v.x*dir.y-v.y*dir.x);
    return glow(d,.02+max(along,0.)*width)*
        smoothstep(0.,.04,along)*(1.-smoothstep(len*.65,len*1.25,along));
}
void main(){
    vec2 screen=FlutterFragCoord().xy/max(uSize,vec2(1.));
    float aspect=uSize.x/max(uSize.y,1.);
    // A true cover composition reframes the stage in portrait. The lit
    // trusses, haze and beams share the same photographic coordinates.
    vec2 crop=vec2(min(1.,aspect/ASPECT),min(1.,ASPECT/aspect));
    float t=uTime;
    float bass=clamp(uBass,0.,1.);
    float zoom=1.016+.008*sin(t*.24);
    vec2 uv=.5+(screen-.5)*crop/zoom;
    uv+=vec2(.003*sin(t*.31),.002*cos(t*.27));
    vec2 p=metric(uv);
    vec3 a=lightColor(uA), b=lightColor(uB), c=lightColor(uC);

    // Local airflow displaces the photographed smoke, not the architecture
    // or crowd. Alpha is driven by its position and the slow haze roll.
    float leftFog=(1.-smoothstep(.07,.19,uv.x));
    float rightFog=smoothstep(.81,.94,uv.x);
    float fogBand=smoothstep(.23,.40,uv.y)*(1.-smoothstep(.60,.69,uv.y));
    float fogMask=(leftFog+rightFog)*fogBand;
    vec2 drift=vec2(sin(uv.y*19.-t*.7)+.45*sin(uv.y*37.+t*.36),
                    cos(uv.x*27.+t*.42)-.4*sin(uv.y*22.-t*.55));
    vec3 photo=texture(uStagePlate,clamp(uv+drift*fogMask*.009,vec2(0.),vec2(1.))).rgb;
    float luma=dot(photo,vec3(.2126,.7152,.0722));
    float peak=max(photo.r,max(photo.g,photo.b));
    float chroma=peak-min(photo.r,min(photo.g,photo.b));
    float magentaWeight=smoothstep(-.025,.13,photo.r-photo.g);
    vec3 tinted=mix(a,b,magentaWeight);
    // Real detail and black levels remain intact; only the blue/purple
    // venue illumination is recolored by the selected palette.
    vec3 base=vec3(luma*.60)+tinted*chroma*.87;
    base*=.94+.10*sin(t*.62)+.11*bass;
    vec3 col=base;

    // Each animated line follows the actual metal structure in the plate.
    // They light in place, with travelling chases and overlapping halos.
    col+=triangularTruss(p,vec2(.500,.094),vec2(.291,.599),vec2(.710,.599),a,t,0.,bass);
    col+=triangularTruss(p,vec2(.501,.270),vec2(.376,.591),vec2(.625,.591),b,t,2.1,bass);
    col+=triangularTruss(p,vec2(.501,.407),vec2(.433,.586),vec2(.568,.586),c,t,4.2,bass);

    // Upper fixtures scan across the room. Stage-floor fixtures throw
    // their fans upward and outward, creating intersecting perspectives.
    float pulse=.75+.15*sin(t*1.24)+.17*bass;
    vec3 lasers=laserFan(p,vec2(.242,.080),1.18+.52*sin(t*.69),.062,a,pulse,t,.8);
    lasers+=laserFan(p,vec2(.736,.089),1.94+.51*sin(t*.65+1.7),.061,b,pulse,t,1.7);
    lasers+=laserFan(p,vec2(.307,.596),-1.93+.54*sin(t*.78+2.1),.068,b,.88+.12*sin(t*1.32)+.15*bass,t,2.7);
    lasers+=laserFan(p,vec2(.696,.596),-1.22+.53*sin(t*.74+4.),.068,a,.88+.12*cos(t*1.27)+.15*bass,t,3.7);
    lasers+=laserFan(p,vec2(.072,.262),.30+.41*sin(t*.58+1.2),.05,c,.58+.18*sin(t*.95),t,5.2);
    lasers+=laserFan(p,vec2(.928,.264),2.87+.42*sin(t*.61+3.2),.05,b,.58+.18*cos(t*1.03),t,6.2);

    // Keep the lasers in the air above the audience, rather than
    // projecting brightly through solid bodies and the foreground booth.
    col+=lasers*(1.-smoothstep(.59,.75,uv.y));

    // Broad moving shafts and volumetric wash bridge the lasers, real
    // smoke and audience. Mask beneath stage level to avoid drawing rays
    // over the foreground equipment.
    float upperWash=wash(p,vec2(.38,.071),vec2(.29+.25*sin(t*.52),.65),.14);
    float sideWash=wash(p,vec2(.66,.079),vec2(.70+.24*sin(t*.47+1.3),.65),.16);
    float hazeRoll=.67+.33*sin(uv.y*18.+uv.x*8.-t*.76);
    float stageLeft=wash(p,vec2(.174,.610),vec2(.102+.095*sin(t*.58),.10),.14);
    float stageRight=wash(p,vec2(.826,.610),vec2(.898+.095*cos(t*.57),.10),.14);
    float floorPulse=.62+.32*sin(t*1.13)+.20*bass;
    col+=(a*upperWash+b*sideWash)*(.14+.065*bass);
    col+=(b*stageLeft+a*stageRight)*floorPulse*.27;
    col+=(b*glow(length(p-metric(vec2(.174,.610))),.018)
         +a*glow(length(p-metric(vec2(.826,.610))),.018))*floorPulse*.72;
    col+=mix(a,b,smoothstep(.24,.78,uv.x))*fogMask*hazeRoll*(.13+.045*bass);

    // The audience and booth receive reflected moving light, never
    // opaque overlaid shapes. The foreground stays sharp and dimensional.
    float crowd=smoothstep(.60,.65,uv.y)*(1.-smoothstep(.76,.80,uv.y));
    float sweep=glow(uv.x-(.50+.43*sin(t*.46)),.18);
    col+=base*crowd*(a*sweep+b*(1.-sweep))*(.55+.45*bass);
    float deck=smoothstep(.80,.96,uv.y);
    float deckSweep=.5+.5*sin(uv.x*11.+t*1.35);
    col+=base*deck*mix(b,a,deckSweep)*(.29+.20*bass);

    // A soft highlight shoulder retains color and crisp cores. Light
    // intensity never washes out the dark booth or the stage depth.
    col=col/(1.+.22*col);
    float vignette=1.-.17*dot(screen-.5,screen-.5);
    fragColor=vec4(clamp(col*vignette,0.,1.),1.);
}
