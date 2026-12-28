precision highp float;
varying vec2 p;
uniform sampler2D plate,lightField;
uniform vec2 crop;
uniform float t,bankMasks;
float hash(vec2 a){return fract(sin(dot(a,vec2(127.1,311.7)))*43758.5453);}
float ns(vec2 x){vec2 i=floor(x),f=fract(x);f=f*f*(3.-2.*f);return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.)),f.x),f.y);}
void main(){
 vec2 uv=.5+.5*p*crop; uv.y=1.-uv.y;
 vec3 base=texture2D(plate,uv).rgb;
 float lum=dot(base,vec3(.26,.61,.13));
 vec2 screen=p*.5+.5;
 vec3 light=texture2D(lightField,screen).rgb;
 // Stage plate is used as reflectance, not a pre-illuminated backdrop.
 // Black structural areas stay dark; fixtures illuminate local metal and floor as they sweep.
 float mat=pow(max(0.,lum),.88);
 vec3 relit=mat*light*2.25;
 float floorMask=1.-smoothstep(-.72,-.60,p.y);
 float n=ns(p*vec2(4.,5.)+vec2(sin(t*.261799),cos(t*.261799))*.32);
 float n2=ns(p*vec2(11.,9.)+vec2(-cos(t*.261799),sin(t*.261799))*.25);
 // The illuminated atmosphere follows the same moving light field.
 vec3 haze=light*(.027+.044*n+.023*n2);
 vec3 material=bankMasks>.5?vec3(lum/3.):base;
 vec3 b=material*.105+relit+haze*(1.-.72*floorMask);
 // The floor catches a colored highlight only when a beam or fixture illuminates it.
 b+=floorMask*light*mat*.8;
 gl_FragColor=vec4(b*(bankMasks>.5?.68:1.),1.);
}
