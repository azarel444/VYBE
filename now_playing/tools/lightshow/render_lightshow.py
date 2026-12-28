import os, sys, math, ctypes as C, subprocess, time, json
from pathlib import Path
from PIL import Image
import numpy as np
from ctypes import c_uint as U,c_int as I,c_float as F,c_void_p as P,c_char_p as S
ROOT=Path(__file__).resolve().parent
sys.path.insert(0,str(ROOT.parent))
from background_video_encoding import quality_video_args
os.environ.setdefault('EGL_PLATFORM','surfaceless')
os.environ.setdefault('LP_NUM_THREADS','8')
egl=C.CDLL('libEGL.so.1'); gl=C.CDLL('libGLESv2.so.2')
def fn(lib,n,ret,args):
 f=getattr(lib,n);f.restype=ret;f.argtypes=args;return f
D=fn(egl,'eglGetDisplay',P,[P])(None)
major=I();minor=I(); assert fn(egl,'eglInitialize',U,[P,P,P])(D,C.byref(major),C.byref(minor))
assert fn(egl,'eglBindAPI',U,[U])(0x30A0)
attrs=(I*15)(0x3033,1,0x3040,4,0x3024,8,0x3023,8,0x3022,8,0x3021,8,0x3038,0,0)
config=P();count=I(); assert fn(egl,'eglChooseConfig',U,[P,P,P,I,P])(D,attrs,C.byref(config),1,C.byref(count)) and count.value
W=int(sys.argv[1]) if len(sys.argv)>1 else 1280;H=int(sys.argv[2]) if len(sys.argv)>2 else 720
sattrs=(I*5)(0x3057,W,0x3056,H,0x3038); surf=fn(egl,'eglCreatePbufferSurface',P,[P,P,P])(D,config,sattrs)
cattrs=(I*3)(0x3098,2,0x3038);ctx=fn(egl,'eglCreateContext',P,[P,P,P,P])(D,config,None,cattrs)
assert fn(egl,'eglMakeCurrent',U,[P,P,P,P])(D,surf,surf,ctx)
for n,ret,args in [('glCreateShader',U,[U]),('glShaderSource',None,[U,I,P,P]),('glCompileShader',None,[U]),('glGetShaderiv',None,[U,U,P]),('glGetShaderInfoLog',None,[U,I,P,P]),('glCreateProgram',U,[]),('glAttachShader',None,[U,U]),('glBindAttribLocation',None,[U,U,S]),('glLinkProgram',None,[U]),('glGetProgramiv',None,[U,U,P]),('glGetProgramInfoLog',None,[U,I,P,P]),('glUseProgram',None,[U]),('glGetUniformLocation',I,[U,S]),('glUniform1f',None,[I,F]),('glUniform2f',None,[I,F,F]),('glUniform3f',None,[I,F,F,F]),('glViewport',None,[I,I,I,I]),('glDisable',None,[U]),('glEnable',None,[U]),('glBlendFunc',None,[U,U]),('glVertexAttribPointer',None,[U,I,U,U,I,P]),('glEnableVertexAttribArray',None,[U]),('glDisableVertexAttribArray',None,[U]),('glDrawArrays',None,[U,I,I]),('glReadPixels',None,[I,I,I,I,U,U,P]),('glFinish',None,[])]:globals()[n]=fn(gl,n,ret,args)
def compile_shader(kind,src):
 sh=glCreateShader(kind); b=src.encode();s=S(b);ln=I(len(b));glShaderSource(sh,1,C.byref(s),C.byref(ln));glCompileShader(sh); ok=I();glGetShaderiv(sh,0x8B81,C.byref(ok));
 if not ok.value:
  log=C.create_string_buffer(4096);glGetShaderInfoLog(sh,4096,None,log);raise RuntimeError(log.value)
 return sh
def program(v,f,atts):
 p=glCreateProgram();glAttachShader(p,compile_shader(0x8B31,v));glAttachShader(p,compile_shader(0x8B30,f));
 for i,a in enumerate(atts):glBindAttribLocation(p,i,a.encode())
 glLinkProgram(p);ok=I();glGetProgramiv(p,0x8B82,C.byref(ok));
 if not ok.value:
  log=C.create_string_buffer(4096);glGetProgramInfoLog(p,4096,None,log);raise RuntimeError(log.value)
 return p
def shader(name):return (ROOT/'shaders'/name).read_text()
bg=program(shader('stage.vert'),shader('stage.frag'),['aPos'])
fg=program(shader('beam.vert'),shader('beam.frag'),['aPos','aUV','aCol','aMode'])
washProgram=program(shader('beam.vert'),shader('wash.frag'),['aPos','aUV','aCol','aMode'])
cameraProgram=program(shader('camera.vert'),shader('camera.frag'),['aPos'])
CAMERA_MOTION=max(0.,min(1.,float(os.environ.get('VYBE_CAMERA_MOTION','1'))))
BANK_MASKS=os.environ.get('VYBE_BANK_MASKS','0')=='1'
for n,ret,args in [('glGenTextures',None,[I,P]),('glBindTexture',None,[U,U]),('glTexParameteri',None,[U,U,I]),('glTexImage2D',None,[U,I,I,I,I,I,U,U,P]),('glUniform1i',None,[I,I])]:globals()[n]=fn(gl,n,ret,args)
plate=np.array(Image.open(ROOT.parent.parent/'assets/backgrounds/lightshow_stage.jpg').convert('RGB'),dtype=np.uint8)
PH,PW=plate.shape[:2];ratio=PW/PH;scale=W/H
crop=(min(1.,scale/ratio),min(1.,ratio/scale))
tex=U();glGenTextures(1,C.byref(tex));glBindTexture(0x0DE1,tex)
for pname,val in [(0x2801,0x2601),(0x2800,0x2601),(0x2802,0x812F),(0x2803,0x812F)]:glTexParameteri(0x0DE1,pname,val)
fn(gl,'glPixelStorei',None,[U,I])(0x0CF5,1)
glTexImage2D(0x0DE1,0,0x1907,PW,PH,0,0x1907,0x1401,plate.ctypes.data)
for n,ret,args in [('glActiveTexture',None,[U]),('glGenFramebuffers',None,[I,P]),('glBindFramebuffer',None,[U,U]),('glFramebufferTexture2D',None,[U,U,U,U,I]),('glCheckFramebufferStatus',U,[U]),('glClearColor',None,[F,F,F,F]),('glClear',None,[U])]:globals()[n]=fn(gl,n,ret,args)
# Low resolution illumination buffer: local washes, reflected floor pools and beam scatter.
LW,LH=max(160,W//4),max(90,H//4)
field=U();glGenTextures(1,C.byref(field));glBindTexture(0x0DE1,field)
for pname,val in [(0x2801,0x2601),(0x2800,0x2601),(0x2802,0x812F),(0x2803,0x812F)]:glTexParameteri(0x0DE1,pname,val)
glTexImage2D(0x0DE1,0,0x1908,LW,LH,0,0x1908,0x1401,None)
fbo=U();glGenFramebuffers(1,C.byref(fbo));glBindFramebuffer(0x8D40,fbo)
glFramebufferTexture2D(0x8D40,0x8CE0,0x0DE1,field,0)
assert glCheckFramebufferStatus(0x8D40)==0x8CD5
glBindFramebuffer(0x8D40,0)
# Full-resolution scene texture; all stage, reflections and beam passes share the virtual camera.
sceneTex=U();glGenTextures(1,C.byref(sceneTex));glBindTexture(0x0DE1,sceneTex)
for pname,val in [(0x2801,0x2601),(0x2800,0x2601),(0x2802,0x812F),(0x2803,0x812F)]:glTexParameteri(0x0DE1,pname,val)
glTexImage2D(0x0DE1,0,0x1908,W,H,0,0x1908,0x1401,None)
sceneFbo=U();glGenFramebuffers(1,C.byref(sceneFbo));glBindFramebuffer(0x8D40,sceneFbo)
glFramebufferTexture2D(0x8D40,0x8CE0,0x0DE1,sceneTex,0)
assert glCheckFramebufferStatus(0x8D40)==0x8CD5
glBindFramebuffer(0x8D40,0)
quad=np.array([[-1,-1],[1,-1],[-1,1],[1,1]],np.float32)
fixtures=json.loads((ROOT/'fixtures.json').read_text())
TAU=math.pi*2
LENGTH=24.
PALS=np.array([[[.045,.40,1.],[.035,.92,1.]],[[.82,.035,.32],[.06,.32,1.]],[[1.,.065,.015],[1.,.58,.05]],[[.16,.09,1.],[.83,.055,.73]],[[.01,.77,.64],[.045,.23,1.]],[[.73,.045,1.],[.04,.66,1.]]])
# Each four-second cue has a distinct choreography, rather than a continuous rotating star.
# To link album colors, pass two RGB triples as VYBE_PALETTE; renderer retains group separation.
if os.getenv('VYBE_PALETTE'):
 p=np.array(json.loads(os.environ['VYBE_PALETTE']),float)
 PALS=np.array([p,p[::-1],p,p[::-1],p,p[::-1]])
def smooth(x):x=max(0.,min(x,1.));return x*x*(3-2*x)
def mix(a,b,t):return a*(1-t)+b*t
def palettes(t):
 q=(t%LENGTH)/4.;i=int(q);s=smooth((q-i-.72)/.28)
 return mix(PALS[i],PALS[(i+1)%6],s)
def rect(buf,cx,cy,rx,ry,col,alpha,mode=1):
 v=[(cx-rx,cy-ry,-1,-1),(cx+rx,cy-ry,1,-1),(cx-rx,cy+ry,-1,1),(cx+rx,cy+ry,1,1)]
 for i in (0,1,2,2,1,3):
  x,y,u,w=v[i];buf.append((x/scale,y,u,w,*col,alpha,mode))
def beam(buf,x,y,a,col,power,w0,w1,length):
 dx,dy=math.cos(a),math.sin(a);nx,ny=-dy,dx;ex,ey=x+dx*length,y+dy*length
 v=[(x+nx*w0,y+ny*w0,0,1),(x-nx*w0,y-ny*w0,0,-1),(ex+nx*w1,ey+ny*w1,1,1),(ex-nx*w1,ey-ny*w1,1,-1)]
 for i in (0,1,2,2,1,3):
  X,Y,u,w=v[i];buf.append((X/scale,Y,u,w,*col,power,0.))
def pos(u,v):return ((2*u-1)/crop[0]*scale,(1-2*v)/crop[1])
def angle(dx,dy):return math.atan2(dy,dx)
def interpangle(a,b,s):return a+s*((b-a+math.pi)%TAU-math.pi)
# Group-specific fan formations, sweeps, and alternating bank chases.
# 24 seconds, eight three-second cues.  Fixture origins do not move.
def cue(k,g,side,f,x,y,phase):
 side=side or (1 if x>=0 else -1)
 if g=='ring':
  r=angle(x,y-.11)
  turns=[.78,-.45,1.48,2.06,.12,-.90,2.35,.52]
  power=[.32,.95,.20,.90,.58,.25,.92,.65]
  return r+turns[k]+.28*math.sin(phase*3),power[k]
 if g=='arch':
  d=[(-side*(.5+f),-.95),(side*(.60+.8*f),-.32-.25*f),(-side*(.40+.8*f),-.7+.9*f),(side*(.3+.6*f),-.85),(-side*(.82+.2*f),.65-.95*f),(-side*(.35+f),-.9),(side*(.7+.45*f),.3-.7*f),(-side*(.65+.8*f),-.7+.4*f)]
  return angle(*d[k]),[.94,.34,.88,.28,.84,.72,.34,.88][k]
 if g=='over':
  d=[(-side*(.3+.9*f),-1.),(side*(.15+.5*f),-.75),(-side*(.2+.85*f),-.4-.5*f),(side*(.2+.7*f),-.8),(-side*(.35+.8*f),-.6),(side*(.5+.6*f),-.55),(-side*(.5+.8*f),-.9),(-side*(.14+.5*f),-.9)]
  return angle(*d[k]),[.56,.30,.76,.40,.76,.80,.42,.72][k]
 if g=='wing':
  d=[(-side*1.5,.7-1.4*f),(side*1.5,.22-.44*f),(-side*1.5,.25-.5*f),(side*1.5,.35-.7*f),(-side*1.5,-.65+1.3*f),(-side*1.5,.8-1.6*f),(side*1.5,.22-.44*f),(-side*1.5,.2-.4*f)]
  return angle(*d[k]),[.65,.80,.4,.75,.85,.65,.95,.65][k]
 if g=='cluster':
  return angle(-side*.4,.3),[.65,.82,.55,.90,.73,.55,1.,.7][k]
 # Floor units sweep in opposing fans and forward toward the camera.
 d=[(-side*(.30+.65*f),1.),(side*(.35+.6*f),-.85),(-side*(.30+f),.85),(side*(.35+.65*f),-.9),(-side*(.35+.8*f),.75),(side*(.30+.85*f),.8),(-side*(.50+.6*f),-.8),(-side*(.30+.6*f),1.)]
 return angle(*d[k]),[.58,.75,.83,.65,.72,.57,.75,.82][k]
def bank_mask(g,side):
 # Keep three independently illuminated banks in every cue. Each stored
 # RGB channel is a physical light group, not a hue from the beauty clip.
 role={'ring':0,'arch':0 if side<0 else 1,
       'over':1 if side<0 else 2,'wing':2 if side<0 else 0,
       'cluster':1 if side<0 else 2,'floor':2 if side<0 else 1}[g]
 return np.eye(3)[role]
def scene(t):
 L,R=palettes(t)
 phase=TAU*t/LENGTH;q=(t%LENGTH)/3.;k=int(q);local=q-k;blend=smooth((local-.61)/.39)
 buf=[];wash=[];lenses=[];refl=[]
 for fixture in fixtures:
  g,u,v,side,f,radius=fixture
  x,y=pos(u,v)
  a0,p0=cue(k,g,side,f,x,y,phase);a1,p1=cue((k+1)%8,g,side,f,x,y,phase)
  a=interpangle(a0,a1,blend)
  # Bank heads swing together while a traveling intensity wave activates successive fixtures.
  a+=(.29 if g in ('arch','over','floor') else .13)*math.sin(phase*8+f*.8)*(1 if side>=0 else -1)
  p=mix(p0,p1,blend)
  wave=.5+.5*math.cos(phase*24-f*TAU+(0 if side>=0 else math.pi*.15))
  p*=.47+.53*wave**1.5 if g not in ('wing','cluster') else .68+.32*wave
  p*=1.-.16*math.sin(math.pi*blend)
  if g=='ring': col=L
  elif g in ('wing','cluster'): col=R
  elif g=='floor':
   floorCues=(R,R,L,R,R,L,R,L)
   col=mix(floorCues[k],floorCues[(k+1)%8],blend)
  elif g=='arch': col=L if side<0 else R
  else: col=R if side<0 else L
  if BANK_MASKS: col=bank_mask(g,side)
  radius=radius/PH*2/crop[1]
  # Smoother, bright volumetric spotlight cores; side banks use fine sharp lasers.
  w0=max(.014,radius*2.1);w1=.26 if g=='ring' else .29
  if g=='floor': w1=.33
  if g=='arch': w1=.35-.16*f
  if g=='wing': w0=radius*1.0;w1=.065
  if g not in ('cluster',) and p>.09:
   beam(buf,x,y,a,col,p*.88,w0,w1,3.6)
   # Broad low-res incident illumination: the cone changes the actual surface color underneath.
   beam(wash,x,y,a,col,p*.17,w0*3.7,.50 if g!='wing' else .19,3.6)
   # Downward beams create a moving colored pool on the floor.
   dy=math.sin(a);dx=math.cos(a)
   if dy<-.22:
    hit=(-.72-y)/dy
    if .05<hit<3.2:
     hx=x+dx*hit
     rect(wash,hx,-.77,.24+.05*hit,.11,col,p*.35,2)
     refl.append((hx,-.92,col,p*.22,.10+.03*hit))
  # Each head throws a local light wash onto the nearby structure.
  rect(wash,x,y,.34 if g=='wing' else .27,.25,col,p*.26,1)
  lenses.append((x,y,col,p,radius,g))
  if g=='floor':
   rect(wash,x,y-.28,.19,.35,col,p*.31,2)
   refl.append((x,y-.32,col,p*.35,.10))
 for x,y,c,p,r in refl:rect(buf,x,y,r,.34,c,p,4)
 for x,y,c,p,r,g in lenses:
  rect(buf,x,y,r*10,r*10,c,p*.47,2)
  rect(buf,x,y,r*5.4,r*5.4,c,p*.92,1)
  rect(buf,x,y,r,r,c,min(1.,p*.94),3)
 return np.array(buf,np.float32),np.array(wash,np.float32)
def draw_batch(programId,arr,t):
 glUseProgram(programId);glUniform1f(glGetUniformLocation(programId,b't'),t)
 glUniform1f(glGetUniformLocation(programId,b'bankMasks'),float(BANK_MASKS))
 glEnable(0x0BE2);glBlendFunc(1,1)
 for i,(s,offset) in enumerate([(2,0),(2,2),(4,4),(1,8)]):
  glEnableVertexAttribArray(i);glVertexAttribPointer(i,s,0x1406,0,36,arr.ctypes.data+offset*4)
 glDrawArrays(0x4,0,len(arr));glDisable(0x0BE2)
 for i in range(1,4):glDisableVertexAttribArray(i)
def frame(t):
 arr,wash=scene(t)
 # Pass 1: accumulate moving light on a small render target.
 glBindFramebuffer(0x8D40,fbo);glViewport(0,0,LW,LH);glClearColor(0.,0.,0.,0.);glClear(0x4000)
 draw_batch(washProgram,wash,t)
 # Pass 2: relight the stage texture using the light field.
 glBindFramebuffer(0x8D40,sceneFbo);glViewport(0,0,W,H);glDisable(0x0BE2);glUseProgram(bg)
 glActiveTexture(0x84C0);glBindTexture(0x0DE1,tex);glUniform1i(glGetUniformLocation(bg,b'plate'),0)
 glActiveTexture(0x84C1);glBindTexture(0x0DE1,field);glUniform1i(glGetUniformLocation(bg,b'lightField'),1)
 glUniform1f(glGetUniformLocation(bg,b't'),t);glUniform2f(glGetUniformLocation(bg,b'crop'),*crop)
 glUniform1f(glGetUniformLocation(bg,b'bankMasks'),float(BANK_MASKS))
 glEnableVertexAttribArray(0);glVertexAttribPointer(0,2,0x1406,0,0,quad.ctypes.data);glDrawArrays(0x5,0,4)
 # Pass 3: light volume, emissive lenses, and specular floor reflection.
 draw_batch(fg,arr,t)
 # Pass 4: apply a smooth shared camera transform to the complete scene.
 # Because it acts after relighting, no beam can drift away from the physical lens.
 glBindFramebuffer(0x8D40,0);glViewport(0,0,W,H);glDisable(0x0BE2);glUseProgram(cameraProgram)
 glActiveTexture(0x84C0);glBindTexture(0x0DE1,sceneTex);glUniform1i(glGetUniformLocation(cameraProgram,b'sceneImage'),0)
 for name,value in [('t',t),('motion',CAMERA_MOTION),('ar',scale),('bankMasks',float(BANK_MASKS))]:glUniform1f(glGetUniformLocation(cameraProgram,name.encode()),value)
 glEnableVertexAttribArray(0);glVertexAttribPointer(0,2,0x1406,0,0,quad.ctypes.data);glDrawArrays(0x5,0,4)
 glFinish();pixels=np.empty((H,W,4),np.uint8);glReadPixels(0,0,W,H,0x1908,0x1401,pixels.ctypes.data);return pixels[::-1].copy()
if __name__=='__main__':
 dest=sys.argv[3] if len(sys.argv)>3 else 'VYBE-Lightshow-04.mp4'
 if dest=='still':
  for sec in [0,3,6,9,12,15,18,21]:Image.fromarray(frame(sec)).convert('RGB').save(ROOT/f'cue-{sec}.jpg',quality=92)
 else:
  fps=int(os.environ.get('FPS','30'));length=float(os.environ.get('DURATION','24'))
  proc=subprocess.Popen(['ffmpeg','-hide_banner','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgba','-s',f'{W}x{H}','-r',str(fps),'-i','-',*quality_video_args(W,H,fps),dest],stdin=subprocess.PIPE)
  start=time.time()
  for i in range(round(fps*length)):
   proc.stdin.write(frame(i/fps).tobytes())
   if i%90==0:print(f'{i}/{round(fps*length)} {time.time()-start:.1f}s',flush=True)
  proc.stdin.close();assert proc.wait()==0
