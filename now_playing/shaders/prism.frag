#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;
const float TAU=6.283185307;
float phase(){return TAU*uTime/19.5;}
float sat(float x){return clamp(x,0.,1.);}
float hash(vec2 p){p=fract(p*vec2(.1031,.11369));p+=dot(p,p.yx+19.19);return fract((p.x+p.y)*p.x);}
float g(float d,float w){return exp(-d*d/(w*w));}
mat2 turn(float a){return mat2(cos(a),sin(a),-sin(a),cos(a));}
vec3 lamp(float h){
 bool original=distance(uA,vec3(69.,207.,255.)/255.)+distance(uB,vec3(183.,104.,255.)/255.)+distance(uC,vec3(255.,179.,76.)/255.)<.001;
 vec3 a=original?vec3(.018,.73,1.):uA;
 vec3 b=original?vec3(.31,.036,1.):uB;
 vec3 c=original?vec3(1.,.008,.23):uC;
 return mix(mix(a,b,smoothstep(.22,.36,h)),c,smoothstep(.63,.78,h));
}
// A family of triangular optical planes sharing a bright vertex.
// Warp the stage inside the planes, then disperse its edges.
void prism(vec2 p,vec2 node,float a,float power,float size,vec3 tint,
           inout vec3 radiance,inout vec2 delta,inout float density){
 vec2 r=(p-node)/size;
 float d=length(r);
 vec2 axis=vec2(cos(a),sin(a));
 vec2 normal=vec2(-axis.y,axis.x);
 float x=dot(r,axis);
 float y=dot(r,normal);
 float z=abs(x);
 float side=sign(x);
 float width=.0016+.014*(1.-exp(-2.4*z));
 float spectral=y*side/width;
 float gate=exp(-z*1.38)*smoothstep(.0,.022,z);
 vec3 rainbow=vec3(g(spectral-1.,.85),g(spectral,.78),g(spectral+1.,.92));
 vec3 spill=vec3(g(spectral-1.5,2.5),g(spectral,2.4),g(spectral+1.5,2.5));
 radiance+=power*gate*(.62+.38*cos(5.*x+phase()*3.+a*7.))*(rainbow*3.2+spill*.12);
 float u=y/(.002+z*.43);
 float facet=smoothstep(-.025,.025,u)*(1.-smoothstep(.99,1.04,u));
 float v=(x+.41*y)/(.002+abs(y)*.61);
 float crossFace=smoothstep(-.03,.03,v)*(1.-smoothstep(.97,1.04,v));
 float coverage=(facet+.7*crossFace)*exp(-d*.86);
 density+=coverage;
 delta+=coverage*(.15*normal*side+.13*axis*sign(y)-.26*r)*size;
 float flare=exp(-d*6.);
 float shine=g(u-.12,.65)*facet;
 float caustic=y+.69*x;
 vec3 fringe=vec3(g(caustic-.018*x,.009+.015*z),g(caustic,.01+.014*z),g(caustic+.018*x,.012+.014*z));
 radiance+=power*fringe*exp(-d*2.85)*.67;
 vec3 light=mix(tint,vec3(.51,.51,1.),.28);
 radiance+=power*(light*(.94*shine+.31*crossFace+.14*facet)*exp(-d*2.4)
   +(.13+light)*flare*.68+vec3(1.,.87,1.)*(3.4*g(d,.041)+.22*g(d,.13)));
 vec2 secondary=vec2(x+.38,y-.095);
 float glint=.5+.5*sin(phase()*4.+a*7.);
 radiance+=power*light*(1.13*g(y-.095,.088)*g(x+.29,.24)+
    glint*(g(length(secondary),.09)+3.2*g(length(secondary),.019)));
 float border=g(x+.41*y,.003+.009*abs(y));
 radiance+=power*exp(-d*1.8)*(vec3(.49,.31,1.)*border*.72+
    vec3(.24,.31,.7)*g(u-1.,.052)*.52);
}
vec3 club(vec2 ray,vec3 eye){
 float t=phase();
 float kick=sat(uBass);
 float floorD=eye.y/max(.0001,-ray.y);
 float wallD=(6.-sign(ray.x)*eye.x)/max(.0001,abs(ray.x));
 float limit=min(31.-eye.z,min((6.7-eye.y)/max(.0001,ray.y),wallD));
 float mirror=1.-step(limit,floorD);
 vec2 fp=eye.xz+vec2(ray.x,1.)*floorD;
 float grain=hash(floor(fp*vec2(64.,310.)));
 if(mirror>.5){
    eye.y=-eye.y;ray.y=-ray.y+.0016*(grain-.5);
    limit=min(31.-eye.z,min((6.7-eye.y)/max(.0001,ray.y),wallD));
 }
 vec3 hit=eye+vec3(ray,1.)*limit;
 vec3 c=vec3(.001,.001,.004);
 float z=hit.z;
 // Traveling light strips on stationary walls and ceiling.
 float run=z/5.+t*13./TAU;
 float stripe=fract(run)-.5;
 vec3 glow=lamp(.5+.5*sin(z*.24+t*2.));
 if(z>30.99){
    vec2 p=hit.xy-vec2(0.,2.65);
    // Backstage video wall with animated chevrons, fine LED pitch and vertical breaks.
    vec2 pix=p*13.;
    float grid=.23+.77*g(length(fract(pix)-.5),.34);
    float col=floor(abs(p.x)*2.);
    float r=abs(p.x)*.57+abs(p.y)*.84;
    float pat=fract(r*.74-t*6./TAU);
    float pattern=g(pat-.5,.082)+.18*g(pat-.68,.02);
    float bars=step(.09,fract(abs(p.x)*1.5));
    c+=lamp(.5+.48*sin(col*.38+t*2.))*bars*grid*(.12+pattern*2.1+.58*kick);
    c+=lamp(.5)*.09;
 }else{
    bool roof=hit.y>6.69;
    float a=roof?hit.x:hit.y;
    float id=floor(z/3.);
    float u=fract(z/3.);
    float f=fract(a*.64);
    float h=hash(vec2(id,floor(a*.64)));
    float b=.14+.86*pow(.5+.5*cos(t*8.+id*1.4+h*2.),3.);
    vec3 tint=lamp(.5+.5*cos(t*2.+id*.66));
    float black=step(.07,f)*step(.07,u);
    float line=g(abs(u-.5)-.38,.009)+.08*g(abs(u-.5)-.38,.05);
    float tile=g(f-.5,.033)*step(.18,u)*step(u,.82);
    c+=tint*(line*(.12+.62*b)+tile*b*.77+black*.06*b);
    c+=glow*(1.8*g(stripe,.012+.0007*z)+.22*g(stripe,.083))*(1.-smoothstep(24.,31.,z));
    if(!roof){
      float dots=g(length(fract(vec2(z*4.,a*4.))-.5),.23);
      c+=tint*black*dots*b*.54;
      c+=lamp(.0)*(g(a-.18,.021)+.15*g(a-.18,.11));
    }
 }
 c*=exp(-limit*.025);
 // Each truss occupies its own world depth. Fans intersect in the fog.
 for(int i=0;i<8;i++){
   float j=float(i);
   float dz=32.*fract((j+.68)/8.-2.*t/TAU);
   if(dz>limit+.14||dz<.01)continue;
   vec2 q=eye.xy+ray*dz;
   float aa=dz*.74/uSize.y;
   float fade=exp(-.066*dz)*smoothstep(.3,3.3,dz)*(1.-smoothstep(26.,31.,dz))*(1.-smoothstep(limit-.45,limit+.14,dz));
   float sweep=sin(t*3.+j*.83);
   float speed=cos(t*5.-j*.63);
   float beat=.50+.44*cos(t*8.-j*1.63)+kick*.78;
   float side=sign(q.x);
   vec3 tint=lamp(.5+.49*sin(t*2.+j*1.25+side*.61));
   // Backlit gantries and small suspended moving heads.
   float rack=g(q.y-6.16,.025+aa)+g(q.y-6.37,.018+aa);
   c+=tint*rack*.23*fade;
   for(int k=0;k<2;k++){
     float s=float(k)*2.-1.;
     vec2 head=vec2(s*(3.8+.54*sin(j*2.)),5.92);
     vec2 v=q-head;
     float d=length(v);
     vec3 wash=lamp(.5+.49*sin(t*2.+j*.7+s*1.4));
     float aim=s*(.78+.78*sweep)+.33*speed;
     float y=max(0.,-v.y);
     float dist=abs(v.x+aim*y)/sqrt(1.+aim*aim);
     float w=.064+y*(.084+.047*speed);
     float cone=g(dist,w)+.31*g(dist,w*2.3);
     float haze=.75+.19*sin(q.x*2.+t*3.+j)+.11*cos(q.y*4.-t*4.);
     float beam=cone*haze*step(v.y,.02)*exp(-.29*y);
     c+=fade*(wash*(beam*2.15+g(d,.54)*1.55+g(d,1.4)*.18)
          +(wash+.8)*g(d,.115)*4.1)*(.36+beat);
     // Compact banks of razor-thin scanners on both sides.
     vec2 laser=vec2(5.54*s,1.05+2.45*mod(j,2.));
     vec2 l=q-laser;
     float x=max(.0,-s*l.x);
     float pitch=.10+.30*sin(3.*t+j*.58+s*.62);
     float sep=.029+.052*(.5+.5*cos(t*3.+s+j));
     float unit=max(.018,x*sep);
     float slot=(l.y-x*pitch)/unit;
     float line=abs(fract(slot+.5)-.5)*unit;
     float bank=.05+.95*smoothstep(.13,.67,sin(j*2.3+t*4.+s*.35));
     float strength=bank*(1.-smoothstep(2.49,3.2,abs(slot)))*exp(-.16*x);
     vec3 lc=lamp(.5+.49*cos(j*1.42+s*1.8+t*2.));
     c+=lc*fade*(strength*(g(line,.008+aa)*1.95+.18*g(line,.05)+.061)
          +g(length(l),.21)*2.)*(.74+.46*beat);
   }
   // Footlights, halos and a horizontal anamorphic flare.
   float gap=abs(fract(q.x/1.4+.5)-.5)*1.4;
   float spot=length(vec2(gap,q.y-.14));
   c+=tint*fade*(.32+beat)*(g(spot,.05+aa)*3.+g(spot,.29)*.53+.12*g(q.y-.14,.027));
 }
 if(mirror>.5){
    float seam=g(fract(fp.x*.5)-.5,.003)+g(fract(fp.y*.5)-.5,.003);
    c*= (.23+.62*exp(-2.5*ray.y))*(.86+.22*grain)*(1.-.52*seam);
 }
 return c;
}
vec3 joiningFace(vec2 ray,vec2 a,vec2 b,vec3 tint){
 vec2 ab=b-a;
 vec2 n=normalize(vec2(-ab.y,ab.x));
 float along=dot(ray-a,ab)/max(.0001,dot(ab,ab));
 float h=dot(ray-a,n);
 float mask=smoothstep(-.015,.015,along)*(1.-smoothstep(.985,1.015,along));
 float width=max(.001,min(along,1.-along)*.34);
 return mask*(tint*(.72*g(h,.0035)+.32*g(h,.034))+
   (tint+.23)*smoothstep(-.002,.002,h)*g(h,width)*.56);
}
void main(){
 vec2 p=FlutterFragCoord().xy;
 vec2 uv=vec2(2.*p.x-uSize.x,uSize.y-2.*p.y)/uSize.y;
 float t=phase();
 float aspect=uSize.x/uSize.y;
 float scale=mix(1.14,.64,smoothstep(.45,1.5,aspect));
 vec3 eye=vec3(0.,1.68,0.);
 vec2 ray=uv*scale+vec2(0.,.041);
 vec2 delta=vec2(0.);
 float layers=0.;
 vec3 light=vec3(0.);
 float span=min(1.,aspect*.81);
 vec2 left=vec2(span*(-.56+.24*sin(2.*t)),.22+.22*cos(3.*t));
 vec2 mid=vec2(span*(.02+.27*cos(2.*t+.9)),.18*sin(t*3.+2.));
 vec2 right=vec2(span*(.64+.19*sin(3.*t+1.)),-.37+.27*cos(t*2.));
 float k=.98+.25*uBass;
 prism(ray,left,.83+.24*sin(3.*t),k,1.,lamp(.1),light,delta,layers);
 prism(ray,mid,.39+.22*sin(2.*t+.1),.68*k,.83,lamp(.55),light,delta,layers);
 prism(ray,right,1.04+.15*cos(2.*t),k,1.06,lamp(.89),light,delta,layers);
 prism(ray,mid+vec2(-.22*span,-.13),1.48+.21*sin(t*2.),.35,.63,lamp(.2),light,delta,layers);
 vec2 joint=mid+vec2(-.22*span,-.13);
 light+=joiningFace(ray,left,joint,lamp(.075));
 light+=joiningFace(ray,joint,mid,lamp(.42));
 light+=joiningFace(ray,mid,right,lamp(.87))*.76;
 vec2 dir=ray+delta/(1.+.37*layers);
 float overlap=smoothstep(.72,1.7,layers);
 dir=mix(dir,mid+(dir-mid)*.55,.92*overlap);
 vec3 c=club(dir,eye);
 if(layers>.001){
    vec2 split=delta*.085;
    vec3 red=club(dir+split,eye);
    vec3 blue=club(dir-split,eye);
    c=.17*c+.83*vec3(red.r,c.g,blue.b);
 }
 c=c*(.72-.29*sat(layers))+light; c*=1.-.42*smoothstep(.5,1.9,length(uv));
 c=1.-exp(-max(c,vec3(0.))*1.14);
 fragColor=vec4(pow(c,vec3(.93)),1.);
}
