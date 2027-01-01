#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
const float TAU=6.283185307;
float sat(float x){return clamp(x,0.,1.);}
float g(float x,float w){return exp(-x*x/(w*w));}
float hash(vec2 p){vec3 q=fract(vec3(p.xyx)*vec3(.1031,.103,.0973));q+=dot(q,q.yzx+33.33);return fract((q.x+q.y)*q.z);}
float noise(vec2 p){
 vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);
 return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y);
}
mat2 turn(float a){return mat2(cos(a),sin(a),-sin(a),cos(a));}
vec3 lamp(vec3 h){return h/max(.01,max(h.r,max(h.g,h.b)));}
vec3 plankton(vec2 p,float seed,float blur,float t){
 vec2 id=floor(p),f=fract(p)-.5;
 float h=hash(id+seed);
 float r=length(f+.55*(vec2(hash(id+8.),hash(id+23.))-.5)+.075*vec2(sin(t*3.+h*21.),cos(t*2.+h*51.)));
 float w=.023+blur*.096;
 float a=pow(h,6.)*(.14+.86*pow(.5+.5*sin(6.*t+h*512.),2.));
 return mix(lamp(uA),lamp(uC),hash(id-7.))*a*(g(r,w)+g(r,w*2.8)*.15);
}
vec3 jelly(vec2 p,float seed,float t,float k,float blur){
 float beat=t*6.+seed*13.;
 float pump=pow(.5+.5*cos(beat),3.);
 float flex=.83+.19*pump+.075*k;
 p.x/=1.-.14*pump-.048*k;
 p.y/=flex;
 float y=p.y;
 float x=p.x;
 vec3 cold=lamp(uB),hot=lamp(uA),pearl=lamp(uC);
 vec3 ink=mix(hot,cold,.5+.5*cos(seed*3.05));
 pearl=mix(pearl,ink,.38);
 float power=(.74+.39*pump+.51*k)*(1.-smoothstep(1.22,1.82,abs(p.x)));
 float aa=.007+blur*.035;
 vec3 c=ink*g(length(p),1.16)*.087;
 // Projected transparent bell with radial canals, pleated rim and oral lobes.
 if(y>-.42 && abs(x)<1.4){
   float theta=asin(clamp(x,-.999,.999));
   float scallop=.031*sin(theta*20.+.8*sin(beat))+.013*cos(theta*43.-beat);
   float bottom=-.19*sqrt(max(0.,1.-x*x))+scallop;
   float r=length(vec2(x,(y-.028)*1.24));
   float body=(1.-smoothstep(1.-aa,1.+aa,r))*smoothstep(bottom-aa,bottom+aa,y);
   float path=atan(x,max(.025,.89-y))+.034*sin(y*14.+beat+theta*4.);
   float ribs=pow(.5+.5*cos(path*21.+seed+sin(theta*2.)),12.);
   float veins=pow(.5+.5*cos(37.*theta+2.*sin(path*9.)+y*11.),9.);
   vec2 cells=vec2(path*16.,r*14.);
   float freckle=g(length(fract(cells)-.5),.19)*step(.62,hash(floor(cells)+seed));
   float crest=g(r-.98,.011+aa)+.27*g(r-.95,.079);
   float edge=g(y-bottom,.012+aa)+.26*g(y-bottom,.061);
   float ring=g(y-bottom-.068,.014+aa);
   float flash=g(r-fract(beat/TAU)*1.6,.13);
   c+=body*(cold*(.15+.48*r*r)+ink*(.14+.39*ribs+.18*veins+.81*freckle+.51*flash));
   c+=(ink+.28*pearl)*crest*smoothstep(-.06,.03,y);
   c+=(pearl+.5*ink)*(edge*(.68+.32*cos(theta*35.))+ring*.53)*(1.-smoothstep(.96,1.02,abs(x)));
   c+=pearl*g(length((p-vec2(-.27,.62))*vec2(.56,1.)),.11)*.56*body;
   for(int n=0;n<4;n++){
      float j=float(n);
      float a=j*1.5707963+seed+t;
      vec2 q=p-vec2(.29*cos(a),.15+.16*sin(a));
      float d=length(q*vec2(.91,1.38));
      c+=pearl*(.47*g(d-.14,.032+aa)+.18*g(d,.21))*body;
   }
 }
 float d=-y;
 if(d>-.1 && d<4.5){
   float sway=.105*d*sin(3.*t-1.9*d+seed)+.037*d*cos(d*3.-t*4.);
   for(int i=0;i<19;i++){
      float j=float(i),h=hash(vec2(seed,j));
      float u=j/18.-.5;
      float len=1.37+2.7*h;
      float w=.008+.007*h+blur*.023;
      float wiggle=sin(d*4.1-t*4.+j*.61+seed);
      float pos=u*(1.63-.34*sin(d*1.3))+sway+.096*d*wiggle+.035*sin(9.*d-beat+j);
      float dist=x-pos;
      float flicker=pow(.5+.5*sin(d*27.-t*14.+j*8.),6.);
      float travel=pow(.5+.5*cos(4.*d-beat+j*.33),5.);
      float light=(.15+.49*flicker+.65*travel)*smoothstep(-.08,.17,d)*(1.-smoothstep(len*.48,len,d));
      vec3 color=mix(cold,ink,h);
      c+=(color*(g(dist,w)+.14*g(dist,.072))+pearl*g(dist,w*.56)*flicker)*light;
      if(i>6 && i<12){
        float frill=dist+.061*sin(d*19.+j+t*6.)+.024*cos(d*43.+j);
        c+=mix(ink,pearl,.44)*(g(frill,.034+aa)+.32*g(dist,.139))*light*(1.-smoothstep(.55,2.2,d));
      }
   }
 }
 return c*power;
}
void main(){
 vec2 p=FlutterFragCoord().xy;
 vec2 uv=vec2(2.*p.x-uSize.x,uSize.y-2.*p.y)/uSize.y;
 float aspect=uSize.x/uSize.y;
 float t=TAU*uTime/19.5,k=sat(uBass);
 vec3 a=lamp(uA),b=lamp(uB),c=lamp(uC);
 float depth=1.17-uv.y;
 float x=uv.x/(1.+.62*depth);
 vec3 col=b*.034+a*.009;
 // Underwater caustics and shafts from the rippled surface.
 float shafts=0.;
 for(int i=0;i<4;i++){
   float j=float(i);
   float s=x*7.+j*11.+.35*sin(t*2.+j);
   float n=noise(vec2(s*1.8,2.*sin(t+j)))+.44*noise(vec2(s*6.,cos(t*2.+j)));
   shafts+=pow(sat(n*.83),5.)*(.52+.48*cos(s*1.5));
 }
 col+=(mix(a,b,.66)*(.24+.65*shafts)+c*.15)*exp(-depth*1.69);
 col+=c*.63*exp(-depth*4.)*noise(vec2(uv.x*12.,depth*72.+sin(t)))*shafts;
 col+=plankton(uv*26.+vec2(sin(t),cos(t)),19.,0.,t)*.6;
 float span=min(1.,aspect*.69);
 for(int i=0;i<6;i++){
    float j=float(i);
    vec2 center=vec2((j-2.5)*.62*span+.18*sin(t+j),.13+.37*cos(j*7.9+t)+.053*sin(t*6.+j));
    vec2 q=turn(.39*sin(j+t))*(uv-center)/(.073+.041*hash(vec2(j,91.)));
    col+=jelly(q,3.+j,t,k,.9)*.22;
 }
 // Rolling ranks of fiber-like anemones, each tip brightens as a pulse arrives.
 for(int i=0;i<9;i++){
   float j=float(i);
   float z=1.-j*.102;
   float vx=uv.x*z+.18*sin(t+j*.3);
   float line=-.43-.076*j+.062*sin(vx*5.+j*.35+t)+.045*cos(vx*8.+j*.72-t*2.);
   float h=uv.y-line;
   float pulse=pow(.5+.5*cos(6.*abs(vx)+j*.82-t*10.),5.);
   float band=1.26+1.04*pulse+.68*k;
   float grid=(vx-.012*sin(t*3.+h*13.+j))*98.;
   float id=floor(grid);
   float seed=hash(vec2(id,j));
   float height=(.018+.077*seed)*band*(1.+j*.15);
   float off=fract(grid)-.5;
   float tip=length(vec2(off,(h-height)*z*98.));
   vec3 tint=mix(a,b,.5+.5*sin(vx*3.+j*.45));
   col*=.15+.85*smoothstep(-.13,.005,h);
   col+=tint*(.14*g(off,.11)*smoothstep(.0,height,h)*(1.-smoothstep(height,height+.01,h))+.035*g(h-height,.055));
   col+=(tint+.41*c)*(.44+1.35*pulse)*seed*(g(tip,.19)+.24*g(tip,.46));
 }
 // A flowing school of luminous plankton. Bass pushes the crests outward.
 float waveX=uv.x*mix(1.55,1.,smoothstep(.55,1.55,aspect));
 float flash=pow(.5+.5*cos(abs(waveX)*6.-t*12.),5.);
 float env=(.049+.135*g(abs(waveX)-.64,.45)+.052*flash)*(.94+.43*k);
 for(int i=0;i<13;i++){
    float j=float(i)/12.;
    float f=j-.5;
    float mid=-.22+.037*sin(waveX*2.6+t*2.);
    float h=mid+env*(.65*sin(waveX*5.4+f*3.+t*4.)+.57*cos(waveX*3.7-f*3.-t*3.)+.23*f);
    float d=uv.y-h;
    float px=waveX*67.+j*27.+12.*t/TAU;
    float value=hash(vec2(mod(floor(px),12.),float(i)));
    float node=length(vec2((fract(px)-.5)*.0149,d));
    float shine=g(node,.0028+.0017*value)*(.28+.72*value)+.058*g(d,.009);
    vec3 hue=mix(a,b,smoothstep(.17,.81,j));
    col+=hue*(shine*(.53+.84*flash)+.014*g(d,.063))*(.63+.42*k);
 }
 col+=plankton(uv*12.+vec2(1.4*sin(t),1.7*cos(t)),91.,.15,t)*.85;
 vec2 l=vec2(-.89*span+.14*sin(t),.29+.23*sin(2.*t)+.042*sin(6.*t));
 vec2 r=vec2(.96*span+.19*cos(t),.04+.23*cos(t*2.)+.033*sin(6.*t+1.));
 col+=jelly(turn(-.29+.18*sin(t))*(uv-l)/.329,1.,t,k,0.)*.86;
 col+=jelly(turn(.37+.24*cos(t))*(uv-r)/.232,2.,t,k,.11)*.74;
 col+=plankton(uv*4.5+vec2(2.*sin(t),2.*cos(t)),51.,.94,t)*.51;
 col*=1.-.58*smoothstep(.47,1.42,length(uv*vec2(.62,1.)));
 fragColor=vec4(pow(1.-exp(-max(col,0.)*1.42),vec3(.94)),1.);
}
