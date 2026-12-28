precision mediump float;
varying vec2 uv;
varying vec4 col;
varying float mode;
void main(){
 float a;
 if(mode<.5){
  float g=uv.x,x=uv.y;
  a=exp(-x*x*4.5)*(.85-.50*g)*(1.-smoothstep(.65,1.,g))*(1.-smoothstep(.76,1.,abs(x)));
 }else if(mode<1.5){
  float r=dot(uv,uv);
  a=exp(-r*3.8)*(1.-smoothstep(.73,1.,r));
 }else {
  float r=dot(uv,uv);
  a=exp(-r*2.5)*(1.-smoothstep(.6,1.,r));
 }
 gl_FragColor=vec4(col.rgb*a*col.a,a*col.a);
}
