precision highp float;
uniform sampler2D uScene;
uniform vec2 uResolution;
uniform vec2 uDir;
void main(){
  vec2 uv=gl_FragCoord.xy/uResolution;
  vec2 st=uDir/uResolution*2.2;
  vec3 c=texture2D(uScene,uv).rgb*.227027;
  c+=(texture2D(uScene,uv+st*1.384615).rgb+texture2D(uScene,uv-st*1.384615).rgb)*.316216;
  c+=(texture2D(uScene,uv+st*3.230769).rgb+texture2D(uScene,uv-st*3.230769).rgb)*.070270;
  gl_FragColor=vec4(c,1.);
}
