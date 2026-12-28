precision highp float;
varying vec2 p;
uniform sampler2D sceneImage;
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
 vec4 scene=texture2D(sceneImage,clamp(uv,0.,1.));
 // Reserve overlap headroom before compression and palette composition.
 if(bankMasks>.5)scene.rgb*=min(1.,.90/max(.001,dot(scene.rgb,vec3(1.))));
 gl_FragColor=scene;
}
