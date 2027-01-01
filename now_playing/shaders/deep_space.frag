#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;


const float TAU=6.283185307;
float sat(float v){return clamp(v,0.,1.);}
float bell(float v,float s){return exp(-v*v/(s*s));}
float hash(vec2 p){
 vec3 q=fract(vec3(p.xyx)*vec3(.1031,.1030,.0973));
 q+=dot(q,q.yzx+33.33);
 return fract((q.x+q.y)*q.z);
}
float noise(vec2 p){
 vec2 a=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(hash(a),hash(a+vec2(1.,0.)),f.x),mix(hash(a+vec2(0.,1.)),hash(a+1.),f.x),f.y);
}
mat2 rot(float a){return mat2(cos(a),sin(a),-sin(a),cos(a));}
float turbulence(vec2 p){
 float a=.54,sum=0.;
 for(int i=0;i<6;i++){
  sum+=noise(p)*a;
  a*=.49;p=mat2(1.57,1.31,-1.31,1.57)*p+13.7;
 }
 return sum;
}
vec3 light(vec3 c){return c/max(.01,max(c.r,max(c.g,c.b)));}
vec3 stars(vec2 p,float seed,float t,float focus){
 vec2 id=floor(p),f=fract(p)-.5;
 float value=hash(id+seed);
 vec2 d=f-.8*(vec2(hash(id+27.),hash(id+14.))-.5);
 float r=length(d);
 float amp=pow(value,9.)*(.55+.45*pow(.5+.5*cos(t*6.+seed+value*1793.),2.));
 float hot=smoothstep(.991,1.,value);
 float w=.038+.022*hot+focus*.057;
 float glow=bell(r,w)*2.2+bell(r,w*3.)*.096;
 glow+=hot*(bell(d.x,.014)*bell(d.y,.23)+bell(d.y,.012)*bell(d.x,.29))*.69;
 return mix(light(uB),vec3(1.),.28+.67*hash(id+81.))*amp*glow;
}
// Perspective slices of a stellar nursery. Recycle only in darkness.
// The cavity opens toward the distant source behind the wave.
vec3 nursery(vec3 sky,vec2 uv,float t, float kick, vec3 ribbon,float dim){
 vec3 a=light(uA),b=light(uB),c=light(uC);
 vec2 camera=vec2(.46*sin(t),.28*cos(t*2.));
 for(int i=0;i<12;i++){

    float j=float(i);
    float cycle=fract(t/TAU*12.);
    float z=12.5-j-cycle;
    float blend=smoothstep(0.,1.,cycle);
    if(i==7)sky=sky*mix(1.,dim,blend)+ribbon*blend;
    if(i==8)sky=sky*mix(dim,1.,blend)+ribbon*(1.-blend);
    float key=mod(j+floor(t/TAU*12.)*-1.+12.,6.);
    float fade=smoothstep(1.5,2.65,z)*(1.-smoothstep(10.8,12.5,z));
    vec2 world=uv*z*.54+camera*(1.-z/13.);
    vec2 p=rot(.48*key+.12*sin(t+key))*world;
    vec2 seed=vec2(12.6*key,8.7*key);
    vec2 q=p*.78+seed;
    vec2 warp=vec2(turbulence(q*.94+.11*sin(t)),turbulence(q*.94+21.8+.10*cos(t)))-.48;
    float gas=turbulence(q*1.75+warp*1.31);
    float fine=turbulence(q*5.3+warp*2.1);
    float detail=1.-abs(2.*fine-1.);
    float r=length(p*vec2(.84,1.15)+warp*1.67);
    float field=r-1.9+.42*sin(p.x*1.8+key)+.34*cos(p.y*2.7+t)+.98*(gas-.5);
    float bank=bell(field,.69);
    float depth=sat((10.-z)/8.);
    float arc=smoothstep(-.66,.85,cos(key*2.1+p.y*1.4)+warp.x);
    float m=bank*(.39+.61*arc)*fade;
    float edge=bell(field+.32,.13)*(.35+.65*detail);
    float density=smoothstep(.27,.74,gas+.16*warp.x+.15*(detail-.56));
    float filament=bell(gas+.1*warp.y-.52,.033)*pow(detail,3.);
    vec3 tint=mix(a,b,smoothstep(-.83,.83,world.x+warp.y*1.2+.4*sin(key)));
    vec3 color=mix(tint,c,smoothstep(.31,.66,gas+.23*warp.x)*.51);
    float spark=pow(.5+.5*sin(key*9.+p.y*1.7-t*2.),6.);
    float scatter=(.92+.42*spark+.25*kick)*(1.-depth*.55);
    float absorb=fade*bell(field-.31,1.01)*smoothstep(.22,.66,1.-gas+.37*warp.y)*(.49+.50*depth);
    sky*=1.-.94*absorb;
    sky+=color*(m*(.008+.53*density*density+.32*filament)+edge*m*.58)*scatter;
    sky+=mix(color,vec3(1.),.48)*pow(m*density,3.)*1.3;
    // Embedded bright points and clusters in separate focal planes.
    float defocus=1.-smoothstep(1.1,3.5,z);
    sky+=stars(world*4.6+seed,key+81.,t,defocus)*fade*(.21+bank*.95);
    vec2 d=p-vec2(1.74*cos(key*2.7),1.68*sin(key*2.7));
    float h=length(d);
    float hot=fade*smoothstep(1.4,3.7,z)*(.57+.32*sin(t*4.+key*3.)+.29*kick);
    sky+=hot*(color*(.42*bell(h,.35)+1.21*bell(h,.095))+
        (color+.89)*(bell(h,.027)*3.4+bell(d.x,.006)*bell(d.y,.24)*.54+bell(d.y,.006)*bell(d.x,.42)*.86));
 }
 return sky;
}
void main(){
 vec2 px=FlutterFragCoord().xy;
 vec2 uv=vec2(2.*px.x-uSize.x,uSize.y-2.*px.y)/uSize.y;
 float t=TAU*uTime/19.5;
 float kick=sat(uBass);
 vec2 drift=vec2(sin(t),cos(t));
 vec3 a=light(uA),b=light(uB),c=light(uC);
 vec3 col=vec3(.001);
 col+=stars(uv*43.+drift*.72,3.,t,0.)*.78;
 col+=stars(uv*17.+drift*.81,49.,t,0.);
 vec2 v=uv*vec2(.89,1.);
 col+=c*bell(length(v),.39)*.42;
 vec3 farSky=col;
 col=vec3(0.);
 float x=uv.x*mix(1.46,1.,smoothstep(.54,1.42,uSize.x/uSize.y));
 float y=uv.y-.048*sin(2.9*x+t*2.);
 float radius=abs(x);
 float crest=bell(fract(radius*.52-t*12./TAU)-.46,.14);
 float env=(.081+.21*bell(radius-.69,.41)+.12*bell(radius-1.39,.27))*(.85+.43*crest+.29*kick);
 vec3 wave=vec3(0.);
 float unit=1.75/uSize.y;
 for(int i=0;i<20;i++){
    float k=float(i)/19.;
    float f=k-.5;
    float carrier=sin(x*7.3-t*5.+f*3.5+.7*sin(x*3.+t*3.));
    float modulator=sin(x*3.21+t*3.+f*4.);
    float h=env*(carrier*.73+.53*modulator+.48*f+.17*sin(x*13.-t*8.+f*2.));
    float dist=y-h;
    vec3 tone=mix(a,b,smoothstep(.29,.71,k));
    tone=mix(tone,c,.79*smoothstep(.22,.48,abs(f)));
    float edge=pow(abs(2.*f),9.);
    float intensity=(.19+.74*edge)*(.61+.39*cos(x*5.+t*3.+f*6.))+.083;
    wave+=tone*intensity*(bell(dist,unit+.0007)+.17*bell(dist,.017)+.062*bell(dist,.071));
 }
 float dim=1.-.68*bell(y,.24);
 col+=wave*(1.23+crest*1.74+kick*.88);
 col+=mix(a,b,.5+.5*sin(x*3.+t*2.))*bell(y,.12)*(.13+.36*crest);
 col+=(c+.58)*bell(y,.004)*bell(x,.46)*(.77+kick);
 col+=(b+.66)*bell(uv.y-.048*sin(t*2.),.0035)*bell(x,.46)*(.69+kick);
 col+=mix(a,b,step(0.,x))*bell(y,.071)*pow(crest,9.)*.45;
 col+=(c+.63)*bell(length(vec2(x,y)),.045+.04*kick)*2.;
 // Backlit motes caught in the pressure wave.
 vec2 dust=vec2(x,y)*vec2(1.,1.6);
 col+=stars(dust*63.+vec2(3.*sin(t),cos(t)),22.,t,0.)*bell(y,.31)*1.38;
 col=nursery(farSky,v,t,kick,col,dim);
 col+=stars(uv*6.4+drift*1.16,91.,t,.35)*.77;
 // Soft foreground dust advancing past the camera.
 for(int i=0;i<5;i++){
    float u=fract(float(i)*.2-t*3./TAU);
    float z=.44+u*3.1;
    vec2 q=uv*z+drift*.37+float(i)*17.;
    vec2 id=floor(q);
    float seed=hash(id+97.);
    vec2 d=fract(q)-.5+.52*(vec2(hash(id),hash(id+6.))-.5);
    float width=.009+.061*pow(1.-u,3.);
    float r=length(d);
    float falloff=smoothstep(.0,.24,u)*(1.-smoothstep(.68,1.,u));
    vec3 tint=mix(a,b,seed);
    float speck=bell(r,width)*.54+bell(r,width*2.5)*.09;
    col+=mix(tint,vec3(1.),.29)*speck*step(.44,hash(id+12.))*falloff;
 }
 col*=1.-.49*smoothstep(.55,1.34,length(uv*vec2(.55,.96)));
 fragColor=vec4(pow(1.-exp(-col*1.36),vec3(.91)),1.);
}

