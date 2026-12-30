precision highp float;
varying vec2 p;
uniform sampler2D sceneImage,intersectionImage;
uniform float t, motion, ar, bankMasks;
// Gentle continuous virtual camera: two opposing arcs, returning to the wide shot.
// Use a projective transform rather than uneven distortions; straight light beams stay straight.
void main(){
 float phase=t*6.28318530718/24.;
 float sway=sin(phase);
 float push=sway*sway;
 float m=clamp(motion,0.,1.);
 float zoom=1.+m*(.045+.205*push);
 float roll=-.018*m*sway;
 vec2 q=p*vec2(ar,1.);
 q=mat2(cos(roll),-sin(roll),sin(roll),cos(roll))*q;
 q/=vec2(ar,1.);
 // Off-axis perspective gives a slight look-around sensation on each arc.
 float w=1.+m*(.045*sway*q.x-.020*push*q.y);
 vec2 pan=m*vec2(.105*sway,.045*push+.005*sin(phase*2.));
 vec2 source=q/(zoom*w)+pan;
 vec2 uv=source*.5+.5;
 vec2 coord=clamp(uv,0.,1.);
 vec4 scene=texture2D(sceneImage,coord);
 vec2 crossData=texture2D(intersectionImage,coord).rg/.38;
 float crossEnergy=max(0.,.5*(crossData.x*crossData.x-crossData.y));
 float bloom=smoothstep(.006,.16,crossEnergy);
 float spark=smoothstep(.045,.48,crossEnergy);
 if(bankMasks>.5){
  float energy=max(.001,dot(scene.rgb,vec3(1.)));
  float level=.92*(1.-exp(-energy*1.72));
  level+=(1.-level)*(.30*bloom+.66*spark);
  // The encoded RGB values remain independent real light banks. Crossing
  // highlights get more intensity and a little shared-bank glow.
  scene.rgb=mix(scene.rgb/energy,vec3(1./3.),.10*bloom+.25*spark)*level;
 }else{
  scene.rgb+=vec3(.05*bloom+.20*spark);
 }
 gl_FragColor=scene;
}
