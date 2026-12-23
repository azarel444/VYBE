precision highp float;
uniform sampler2D uScene;
uniform sampler2D uBloom;
uniform vec2 uResolution;
uniform float uTime;
void main(){
  vec2 uv=gl_FragCoord.xy/uResolution;
  vec2 q=(uv-.5)*2.;
  float r=length(q);
  vec2 dir=normalize(q+.00001);
  float edge=smoothstep(.55,1.30,r);
  // Mild optical radial distortion and chromatic separation at frame edges.
  vec2 warped=.5+q*.5*(1.-.003*dot(q,q));
  vec2 shift=dir*edge*edge*.00065;
  vec3 c=vec3(texture2D(uScene,warped+shift).r,texture2D(uScene,warped).g,texture2D(uScene,warped-shift).b);
  vec3 bloom=texture2D(uBloom,warped).rgb;
  vec3 soft=vec3(0.);
  for(int i=0;i<8;i++){
    float a=float(i)*.785398;
    vec2 offset=vec2(cos(a),sin(a))*vec2(.026,.046);
    soft+=texture2D(uBloom,warped+offset).rgb/8.;
  }
  c=1.-(1.-c)*exp(-.69*bloom-.25*soft);
  // Subtle contrast roll-off, photographic lens edges, and black center.
  c*=1.-.20*smoothstep(.72,1.38,r);
  gl_FragColor=vec4(c,1.);
}
