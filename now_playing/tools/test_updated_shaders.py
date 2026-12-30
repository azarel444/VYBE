"""Compile and smoke-render affected Flutter fragment sources using EGL/GLES2.
Flutter uses top-left coordinates; raw row zero is saved as the top line.
"""
import importlib.util
import sys
from pathlib import Path
from PIL import Image
import numpy as np
import ctypes as C

ROOT=Path(__file__).resolve().parent.parent
OUT=Path(sys.argv[1]).resolve()
OUT.mkdir(parents=True,exist_ok=True)
sys.argv=[sys.argv[0],'480','270','still']
spec=importlib.util.spec_from_file_location('lightshow_egl',ROOT/'tools/lightshow/render_lightshow.py')
egl=importlib.util.module_from_spec(spec)
spec.loader.exec_module(egl)
W,H=egl.W,egl.H
palettes={
 'lightshow':(0x00AFFF,0xFF2B70,0x83E9FF),
 'prism':(0x45CFFF,0xB768FF,0xFFB34C),
 'electric_storm':(0xFF55A9,0x427BFF,0xA344FF),
}
for scene,palette in palettes.items():
 source=(ROOT/'shaders'/f'{scene}.frag').read_text()
 source=source.replace('#include <flutter/runtime_effect.glsl>','precision highp float;').replace('out vec4 fragColor;','').replace('FlutterFragCoord().xy','gl_FragCoord.xy').replace('fragColor','gl_FragColor').replace('texture(','texture2D(')
 program=egl.program('attribute vec2 aPos;void main(){gl_Position=vec4(aPos,0.,1.);}',source,['aPos'])
 egl.glBindFramebuffer(0x8D40,0)
 egl.glViewport(0,0,W,H)
 egl.glUseProgram(program)
 egl.glUniform2f(egl.glGetUniformLocation(program,b'uSize'),W,H)
 for (name,value) in zip([b'uA',b'uB',b'uC'],palette):
  egl.glUniform3f(egl.glGetUniformLocation(program,name),*[(value>>shift&255)/255 for shift in (16,8,0)])
 egl.glUniform1f(egl.glGetUniformLocation(program,b'uBass'),0.)
 if scene=='lightshow':
  egl.glActiveTexture(0x84C0);egl.glBindTexture(0x0DE1,egl.tex)
  egl.glUniform1i(egl.glGetUniformLocation(program,b'uStagePlate'),0)
  cueData=np.fromfile(ROOT/'assets/backgrounds/lightshow_cues.rgba',np.uint8)
  assert cueData.size==148*1441*4
  cueTex=egl.U();egl.glGenTextures(1,C.byref(cueTex))
  egl.glActiveTexture(0x84C1);egl.glBindTexture(0x0DE1,cueTex)
  for pn,pv in [(0x2801,0x2601),(0x2800,0x2601),(0x2802,0x812F),(0x2803,0x812F)]:egl.glTexParameteri(0x0DE1,pn,pv)
  egl.glTexImage2D(0x0DE1,0,0x1908,148,1441,0,0x1908,0x1401,cueData.ctypes.data)
  egl.glUniform1i(egl.glGetUniformLocation(program,b'uFixtureCues'),1)

 egl.glEnableVertexAttribArray(0)
 egl.glVertexAttribPointer(0,2,0x1406,0,0,egl.quad.ctypes.data)
 for t in (0.,4.):
  egl.glUniform1f(egl.glGetUniformLocation(program,b'uTime'),t)
  egl.glDrawArrays(0x5,0,4)
  egl.glFinish()
  pixels=np.empty((H,W,4),np.uint8)
  egl.glReadPixels(0,0,W,H,0x1908,0x1401,pixels.ctypes.data)
  assert pixels[:,:,:3].max()>40,(scene,t)
  Image.fromarray(pixels).convert('RGB').save(OUT/f'{scene}-{t}.jpg')
 if scene=='lightshow':
  # Every cue on rose/red art: original green/cyan cannot leak through;
  # preserve neutral speculars while keeping the underlying rig visible.
  mode=egl.glGetUniformLocation(program,b'uAlbumColors')
  assert mode>=0
  egl.glUniform1f(mode,1.)
  for name,value in zip([b'uA',b'uB',b'uC'],[0xEC2451,0xB91854,0xEC548A]):
   egl.glUniform3f(egl.glGetUniformLocation(program,name),*[(value>>shift&255)/255 for shift in (16,8,0)])
  highlightCount=0
  for cue in range(8):
   t=(cue*3+.5)*.65
   egl.glUniform1f(egl.glGetUniformLocation(program,b'uTime'),t)
   egl.glDrawArrays(0x5,0,4)
   egl.glFinish()
   pixels=np.empty((H,W,4),np.uint8)
   egl.glReadPixels(0,0,W,H,0x1908,0x1401,pixels.ctypes.data)
   rgb=pixels[:,:,:3].astype(np.int16)
   assert rgb.max()>100,(scene,cue,'dim')
   highlightCount+=int((rgb.max(axis=2)>225).sum())
   assert np.max(rgb[:,:,1]-rgb[:,:,0])<=1,(scene,cue,'green leaked')
   assert np.max(rgb[:,:,2]-rgb[:,:,0])<=1,(scene,cue,'blue leaked')
   Image.fromarray(pixels).convert('RGB').save(OUT/f'lightshow-album-{cue}.jpg')
  assert highlightCount>20, 'No bright intersection cores across eight cues'
  print('Verified all eight Lightshow cues: independent red/rose palette and bright crossings',flush=True)
 print('Compiled and rendered',scene,flush=True)
