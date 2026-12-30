precision highp float;
varying vec2 uv;
varying vec4 col;
varying float mode;
// Add narrow-beam energy and squared energy independently. Subtracting
// the latter from the squared sum identifies crossings, not one bright lamp.
void main(){
 if(mode>=.5){gl_FragColor=vec4(0.);return;}
 float x=abs(uv.y),g=uv.x;
 float fade=(1.-smoothstep(.75,1.,g))*(.72+.28*exp(-g*2.3));
 float a=(.65*exp(-23.*x*x)+.35*exp(-6.*x*x))*fade*col.a;
 gl_FragColor=vec4(.38*a,.38*a*a,0.,0.);
}
