precision highp float;
uniform sampler2D uScene;
uniform vec2 uResolution;
uniform vec2 uSourceSize;
void main(){
  vec2 uv=gl_FragCoord.xy/uResolution;
  vec3 c=texture2D(uScene,uv).rgb;
  float l=max(c.r,max(c.g,c.b));
  gl_FragColor=vec4(c*smoothstep(.34,.92,l),1.);
}
