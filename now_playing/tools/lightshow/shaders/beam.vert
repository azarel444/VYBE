attribute vec2 aPos;
attribute vec2 aUV;
attribute vec4 aCol;
attribute float aMode;
varying vec2 uv;
varying vec4 col;
varying float mode;
void main(){uv=aUV;col=aCol;mode=aMode;gl_Position=vec4(aPos,0.,1.);}
