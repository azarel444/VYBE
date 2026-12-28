precision highp float;
varying vec2 uv;
varying vec4 col;
varying float mode;
uniform float t,bankMasks;
float hash(vec2 a){return fract(sin(dot(a,vec2(127.1,311.7)))*43758.5453);}
float noise(vec2 x){vec2 i=floor(x),f=fract(x);f=f*f*(3.-2.*f);return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.)),f.x),f.y);}
void main(){
 float a;vec3 c=col.rgb;
 if(mode<.5){
  float x=abs(uv.y);float g=uv.x;
  float soft=exp(-6.*x*x), core=exp(-23.*x*x), haze=exp(-2.2*x*x);
  float gas=.76+.24*noise(gl_FragCoord.xy*.013+vec2(sin(t*.261799),cos(t*.261799))*1.7);
  float fading=(1.-smoothstep(.75,1.,g))*(.72+.28*exp(-g*2.3));
  a=(.85*soft+.50*core+.18*haze)*fading*gas*col.a*(1.-smoothstep(.78,1.,x));
  if(bankMasks<.5)c=mix(c,vec3(1.),.10*core);
 }else if(mode<1.5){
  float r=dot(uv,uv);float core=exp(-r*58.);
  a=(.65*core+.32*exp(-r*15.)+.10*exp(-r*3.7))*col.a;
  if(bankMasks<.5)c=mix(c,vec3(1.),.88*core);
 }else if(mode<2.5){
  float r=dot(uv,uv);
  a=exp(-r*3.3)*col.a*.30;
 }else if(mode<3.5){
  float r=dot(uv,uv);
  a=(1.-smoothstep(.55,1.,r))*col.a;
  if(bankMasks<.5)c=mix(c,vec3(1.),.8);
 }else{
  // Diffuse, elongated specular floor reflection with surface modulation.
  float v=uv.y*.5+.5;
  float w=.26+v*.62;
  a=exp(-uv.x*uv.x/(w*w)*5.)*(1.-smoothstep(.05,1.,v))*col.a;
  a*=.52+.48*noise(gl_FragCoord.xy*vec2(.023,.15));
 }
 gl_FragColor=vec4(c*a*(bankMasks>.5?.68:1.),a);
}
