"""Render the three approved VYBE environments, including their optical bloom.
The live Flutter source is the single source of scene geometry and animation.
The legacy asset IDs deliberately remain unchanged for saved preferences.
"""
import os, sys, ctypes as C, argparse, json, subprocess
from pathlib import Path
from background_video_encoding import quality_video_args
ROOT = Path(__file__).resolve().parent.parent
POST = ROOT / "tools/approved_scene_post"
FPS, SPEED = 30, .65
SCENES = {
    "lightstorm": (20/3, (0x287fff, 0xff2210, 0xc6e5ff)),
    "ocean_abyss": (10., (0xffb342, 0xff6210, 0xffecd0)),
    "electric_storm": (12., (0x38ff26, 0x087d26, 0xb7ffbc)),
}
def rgb(value):
    return tuple(((value >> n) & 255)/255 for n in (16,8,0))
def frame_count(scene):
    return round(SCENES[scene][0] / SPEED * FPS)
def verify(path, scene, w, h):
    info = json.loads(subprocess.check_output([
        "ffprobe","-v","error","-show_streams","-show_format","-of","json",str(path)
    ]))
    assert len(info["streams"]) == 1, info
    v = info["streams"][0]
    assert v["codec_name"] == "h264" and v["pix_fmt"] == "yuv420p", v
    assert v["profile"] in ("Baseline","Constrained Baseline") and v["level"] <= 31, v
    assert (v["width"],v["height"]) == (w,h) and v["avg_frame_rate"] == "30/1", v
    n = frame_count(scene)
    assert int(v["nb_frames"]) == n, v
    assert abs(float(info["format"]["duration"]) - n/FPS) < .05, info
    expr = "+".join(f"eq(n\\,{i})" for i in (n//8,n//2,n*7//8))
    checks = subprocess.check_output(["ffmpeg","-v","error","-i",str(path),"-vf",
        "select="+expr,"-fps_mode","vfr","-an","-f","framemd5","-"],text=True)
    hashes = [line.rsplit(",",1)[-1].strip() for line in checks.splitlines()
              if line and not line.startswith("#")]
    assert len(hashes) == len(set(hashes)) == 3, hashes
    print(f"Verified {scene}: {w}x{h}, {n} frames, silent AVC and motion",flush=True)

parser=argparse.ArgumentParser()
parser.add_argument("--scene",required=True,choices=SCENES)
parser.add_argument("--orientation",required=True,choices=("landscape","portrait"))
parser.add_argument("--verify-only",action="store_true")
parser.add_argument("--preview",type=float)
parser.add_argument("--preview-size",default="320x180")
args=parser.parse_args()
W,H=(1280,720) if args.orientation=="landscape" else (720,1280)
output=ROOT/"assets/background_loops"/f"{args.scene}_{args.orientation}.mp4"
if args.verify_only:
    verify(output,args.scene,W,H)
    sys.exit(0)
if args.preview is not None:
    W,H=map(int,args.preview_size.split("x"))

from PIL import Image
os.environ.setdefault("EGL_PLATFORM","surfaceless")
os.environ.setdefault("LIBGL_ALWAYS_SOFTWARE","1")
E=C.CDLL("libEGL.so.1"); G=C.CDLL("libGLESv2.so.2")
P=C.c_void_p; I=C.c_int; U=C.c_uint; F=C.c_float; S=C.c_char_p
def bind(lib,n,r,*a):
    f=getattr(lib,n); f.restype=r; f.argtypes=a; return f
def egl(n,r,*a): return bind(E,"egl"+n,r,*a)
def gl(n,r,*a): return bind(G,"gl"+n,r,*a)
d=egl("GetDisplay",P,P)(None)
assert egl("Initialize",U,P,P,P)(d,None,None)
egl("BindAPI",U,U)(0x30A0)
def ints(*values): return (I*len(values))(*values)
attrs=ints(0x3033,1,0x3040,4,0x3024,8,0x3023,8,0x3022,8,0x3038)
cfg=P(); count=I()
assert egl("ChooseConfig",U,P,P,P,I,P)(d,attrs,C.byref(cfg),1,C.byref(count)) and count.value
s=egl("CreatePbufferSurface",P,P,P,P)(d,cfg,ints(0x3057,W,0x3056,H,0x3038))
ctx=egl("CreateContext",P,P,P,P,P)(d,cfg,None,ints(0x3098,2,0x3038))
assert egl("MakeCurrent",U,P,P,P,P)(d,s,s,ctx)
def shader(t,src):
    sh=gl("CreateShader",U,U)(t); ss=S(src.encode())
    gl("ShaderSource",None,U,I,P,P)(sh,1,C.byref(ss),None)
    gl("CompileShader",None,U)(sh)
    ok=I(); gl("GetShaderiv",None,U,U,P)(sh,0x8B81,C.byref(ok))
    if not ok.value:
        msg=C.create_string_buffer(8192);gl("GetShaderInfoLog",None,U,I,P,P)(sh,8192,None,msg);raise RuntimeError(msg.value)
    return sh
v=shader(0x8B31,"attribute vec2 pos; void main(){gl_Position=vec4(pos,0.,1.);}")
source=(ROOT/"shaders"/(args.scene+".frag")).read_text()
source=source.replace("#include <flutter/runtime_effect.glsl>","precision highp float;")
source=source.replace("out vec4 fragColor;","").replace("fragColor","gl_FragColor")
source=source.replace("FlutterFragCoord().xy","gl_FragCoord.xy")
f=shader(0x8B30,source)
pr=gl("CreateProgram",U)()
for sh in (v,f):gl("AttachShader",None,U,U)(pr,sh)
gl("BindAttribLocation",None,U,U,S)(pr,0,b"pos")
gl("LinkProgram",None,U)(pr)
ok=I();gl("GetProgramiv",None,U,U,P)(pr,0x8B82,C.byref(ok));assert ok.value
gl("UseProgram",None,U)(pr)
ul=gl("GetUniformLocation",I,U,S);gl("Uniform2f",None,I,F,F)(ul(pr,b"uSize"),W,H)
set3=gl("Uniform3f",None,I,F,F,F)
for name,value in zip((b"uA",b"uB",b"uC"),SCENES[args.scene][1]):
    set3(ul(pr,name),*rgb(value))
gl("Uniform1f",None,I,F)(ul(pr,b"uBass"),0.)
tim=ul(pr,b"uTime"); settime=gl("Uniform1f",None,I,F)
gl("Viewport",None,I,I,I,I)(0,0,W,H)
verts=(F*8)(-1,-1,1,-1,-1,1,1,1)
gl("EnableVertexAttribArray",None,U)(0)
gl("VertexAttribPointer",None,U,I,U,U,I,P)(0,2,0x1406,0,0,C.cast(verts,P))
draw=gl("DrawArrays",None,U,I,I)
read=gl("ReadPixels",None,I,I,I,I,U,U,P)
# Original scene renders into a full resolution GPU framebuffer.
genTex=gl("GenTextures",None,I,P); bindTex=gl("BindTexture",None,U,U)
texImage=gl("TexImage2D",None,U,I,I,I,I,I,U,U,P)
texParam=gl("TexParameteri",None,U,U,I)
genFB=gl("GenFramebuffers",None,I,P); bindFB=gl("BindFramebuffer",None,U,U)
attach=gl("FramebufferTexture2D",None,U,U,U,U,I)
def target(w,h):
    texture=U();genTex(1,C.byref(texture));bindTex(0x0DE1,texture)
    texImage(0x0DE1,0,0x1908,w,h,0,0x1908,0x1401,None)
    for k,val in ((0x2801,0x2601),(0x2800,0x2601),(0x2802,0x812F),(0x2803,0x812F)):texParam(0x0DE1,k,val)
    fb=U();genFB(1,C.byref(fb));bindFB(0x8D40,fb);attach(0x8D40,0x8CE0,0x0DE1,texture,0)
    assert gl("CheckFramebufferStatus",U,U)(0x8D40)==0x8CD5
    return texture,fb
scene,scene_fb=target(W,H)
small,small_fb=target(W//2,H//2)
blurred,blurred_fb=target(W//2,H//2)
def makeprog(file):
    p=gl("CreateProgram",U)()
    for sh in (v,shader(0x8B30,(POST/file).read_text())):gl("AttachShader",None,U,U)(p,sh)
    gl("BindAttribLocation",None,U,U,S)(p,0,b"pos")
    gl("LinkProgram",None,U)(p)
    return p
extract=makeprog("extract.frag")
blur=makeprog("blur.frag")
composite=makeprog(args.scene+"_composite.frag")
use=gl("UseProgram",None,U)
vport=gl("Viewport",None,I,I,I,I)
active=gl("ActiveTexture",None,U)
seti=gl("Uniform1i",None,I,I)
set2=gl("Uniform2f",None,I,F,F)
def pass_(prog,fb,w,h,tex1,tex2=None,dir=None,t=0.):
    bindFB(0x8D40,fb);vport(0,0,w,h);use(prog)
    set2(ul(prog,b"uResolution"),w,h)
    set2(ul(prog,b"uSourceSize"),W,H)
    settime(ul(prog,b"uTime"),t)
    active(0x84C0);bindTex(0x0DE1,tex1);seti(ul(prog,b"uScene"),0)
    if tex2 is not None:
        active(0x84C1);bindTex(0x0DE1,tex2);seti(ul(prog,b"uBloom"),1)
    if dir is not None:set2(ul(prog,b"uDir"),*dir)
    draw(5,0,4)
arr=C.create_string_buffer(W*H*4)
def render(t):
    bindFB(0x8D40,scene_fb);vport(0,0,W,H);use(pr);settime(tim,t);draw(5,0,4)
    pass_(extract,small_fb,W//2,H//2,scene)
    pass_(blur,blurred_fb,W//2,H//2,small,dir=(1.,0.))
    pass_(blur,small_fb,W//2,H//2,blurred,dir=(0.,1.))
    pass_(composite,0,W,H,scene,small,t=t)
    read(0,0,W,H,0x1908,0x1401,arr)
    # Row zero is the top Flutter row; no vertical flip here.
    return Image.frombytes("RGBA",(W,H),arr.raw).convert("RGB")
if args.preview is not None:
    dst=Path(f"/tmp/vybe_{args.scene}_{args.orientation}_{args.preview}.png")
    render(args.preview).save(dst)
    print(dst,flush=True)
    sys.exit(0)
period=SCENES[args.scene][0]
n=frame_count(args.scene)
output.parent.mkdir(parents=True,exist_ok=True)
tmp=output.with_suffix(".tmp.mp4")
encoder=subprocess.Popen(["ffmpeg","-y","-hide_banner","-loglevel","error",
    "-f","rawvideo","-pixel_format","rgb24","-video_size",f"{W}x{H}",
    "-framerate",str(FPS),"-i","-",*quality_video_args(W,H,FPS),str(tmp)],stdin=subprocess.PIPE)
try:
    for i in range(n):
        t=i*period/n
        frame=render(t)
        # The designed loops are periodic. Crossfade a short tail extension
        # only for Pulse Pyramid's non-periodic microtexture/lighting details.
        if args.scene=="electric_storm" and t<.65:
            weight=t/.65
            weight=weight*weight*(3-2*weight)
            frame=Image.blend(render(period+t),frame,weight)
        if i == 0 and max(frame.getextrema()[c][1] for c in range(3))<40:
            raise RuntimeError("Unexpected black opening")
        encoder.stdin.write(frame.tobytes())
        if i%30==0:
            print(f"{args.scene}/{args.orientation}: {i+1}/{n}",flush=True)
    encoder.stdin.close()
    if encoder.wait(): raise RuntimeError("ffmpeg encoding failed")
    verify(tmp,args.scene,W,H)
    os.replace(tmp,output)
finally:
    if encoder.poll() is None:
        encoder.kill()
        encoder.wait()
    if tmp.exists(): tmp.unlink()
