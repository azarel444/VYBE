attribute vec2 aPos;
varying vec2 p;
void main(){p=aPos;gl_Position=vec4(aPos,0.,1.);}
