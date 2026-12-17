#include <flutter/runtime_effect.glsl>
uniform vec2 uSize;
uniform float uTime;
uniform vec3 uA;
uniform vec3 uB;
uniform vec3 uC;
uniform float uBass;
out vec4 fragColor;

// A perspective flight THROUGH a stellar nursery. Sample coherent world-space
// density at multiple depths, composite front to back, and let dust occlude
// distant gas and stars. No moving screen-space cloud rectangles.
float hash3(vec3 p) {
  p=fract(p*.1031);
  p+=dot(p,p.yzx+33.33);
  return fract((p.x+p.y)*p.z);
}
float noise3(vec3 p) {
  vec3 i=floor(p), f=fract(p);
  f=f*f*(3.-2.*f);
  return mix(mix(mix(hash3(i),hash3(i+vec3(1.,0.,0.)),f.x),
                 mix(hash3(i+vec3(0.,1.,0.)),hash3(i+vec3(1.,1.,0.)),f.x),f.y),
             mix(mix(hash3(i+vec3(0.,0.,1.)),hash3(i+vec3(1.,0.,1.)),f.x),
                 mix(hash3(i+vec3(0.,1.,1.)),hash3(i+vec3(1.,1.,1.)),f.x),f.y),f.z);
}
float hash2(vec2 p){p=fract(p*vec2(123.34,456.21));p+=dot(p,p+45.32);return fract(p.x*p.y);}
vec3 stars(vec2 p,float z,float seed,float scale,float brightness){
  vec2 g=p*z*scale+seed;
  vec2 id=floor(g), f=fract(g)-.5;
  float h=hash2(id+seed);
  vec2 d=f-(vec2(hash2(id+4.),hash2(id+13.))-.5)*.70;
  float radius=mix(.045,.105,hash2(id+9.));
  float core=exp(-dot(d,d)/(radius*radius));
  float halo=exp(-dot(d,d)*24.)*.075;
  vec3 tint=mix(vec3(.77,.86,1.),vec3(1.,.88,.72),hash2(id+31.));
  return tint*(core+halo)*step(.945,h)*brightness;
}
// A cloud's macro silhouette, turbulent substructure, and dark pockets are
// all defined in 3D. The second octave evolves with time, not merely position.
vec3 cloudFields(vec3 w,float t){
  vec3 q=w*vec3(.80,1.0,.85);
  float broad=noise3(q*.55+vec3(8.,2.,4.));
  float bend=noise3(q*.85+vec3(0.,5.,t*.045));
  q.xy+=vec2(bend-.5,broad-.5)*1.5;
  float mid=noise3(q*1.45+vec3(2.,4.,3.));
  float fine=noise3(q*3.05+vec3(5.,t*.065,1.));
  // Fine wisps run through the volume rather than sitting on its surface.
  vec3 filamentQ=vec3(q.x*4.2+q.y*2.0,q.y*8.2,q.z*4.6);
  float grain=noise3(filamentQ+vec3(2.,3.,t*.04));
  // Space between the individual gas knots is genuinely empty.
  float shape=broad*.49+mid*.28+fine*.16+grain*.07;
  float density=smoothstep(.46,.76,shape);
  float lit=smoothstep(.37,.78,mid*.47+fine*.35+grain*.18);
  return vec3(density,lit,bend);
}
void main(){
  vec2 uv=FlutterFragCoord().xy/max(uSize,vec2(1.));
  float aspect=uSize.x/max(uSize.y,1.);
  vec2 p=(uv-.5)*vec2(aspect,1.);
  float t=uTime;
  // Stable forward camera with gentle lateral flight, depth-dependent angular
  // motion and expansion. Nearby objects accelerate naturally by perspective.
  vec3 eye=vec3(.52*sin(t*.16),.30*cos(t*.19),t*.43);
  vec3 ray=normalize(vec3(p+vec2(.07*sin(t*.13),.05*cos(t*.11)),1.05));
  vec3 col=vec3(.003,.004,.012);
  vec3 gasA=mix(vec3(.17,.34,.59),uA,.59);
  vec3 gasB=mix(vec3(.20,.09,.40),uB,.58);
  vec3 hot=mix(vec3(.83,.91,1.),uC,.38);
  float trans=1.;
  // Three depth bands, two samples per band. Moving the camera forward through
  // a continuous volume changes the silhouettes as well as their projection.
  for(int i=0;i<7;i++){
    float k=float(i);
    float depth=.80+k*.91+k*k*.105;
    vec3 w=eye+ray*depth;
    vec3 f=cloudFields(w,t);
    // A broad irregular diagonal stellar nursery, with open dark space.
    float lane=.32+.68*exp(-pow((w.y+.26*w.x+.85*sin(w.z*.41))/
                                  (1.45+depth*.14),2.));
    float dens=f.x*lane;
    float nearFade=smoothstep(.65,1.65,depth);
    float farFade=1.-smoothstep(8.,11.,depth);
    float alpha=clamp(dens*(.39+.17*k)*nearFade*farFade,0.,.68);
    float shadow=smoothstep(.40,.80,f.z);
    vec3 gas=mix(gasA,gasB,smoothstep(.26,.76,f.z));
    // Dense foreground dust is dark, distant ionized gas is emissive.
    float light=(.17+.69*f.y)*(1.-.55*shadow);
    vec3 emission=gas*light*(.65+.17*k)+hot*pow(f.y,5.)*(.38+.13*k);
    emission=mix(emission*.19,emission,smoothstep(1.2,3.1,depth));
    col+=trans*emission*alpha;
    trans*=1.-alpha;
  }
  // Distant firmament behind the gas, plus stars projected from two genuinely
  // closer planes. Near stars are sparse and gently bloom, not a particle wall.
  vec2 view=ray.xy/max(ray.z,.1);
  vec3 backdrop=stars(view+eye.xy*.006,1.,17.,125.,.74);
  col+=trans*(backdrop+vec3(.009,.013,.028));
  float midZ=7.0-mod(t*.34,4.);
  col+=stars(view+eye.xy/midZ,midZ,42.,12.,.65)*(.38+.62*trans)*
    smoothstep(3.,3.7,midZ)*(1.-smoothstep(6.3,7.,midZ));
  float nearZ=3.2-mod(t*.34+1.4,2.5);
  col+=stars(view+eye.xy/nearZ,nearZ,81.,8.,.90)*
    smoothstep(.7,1.25,nearZ)*(1.-smoothstep(2.75,3.2,nearZ));
  col*=1.+.08*clamp(uBass,0.,1.);
  col*=1.-.18*smoothstep(.29,.80,length(uv-.5));
  fragColor=vec4(1.-exp(-max(col,vec3(0.))*1.75),1.);
}
