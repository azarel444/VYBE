"""Render exact approved Lightshow-04 using the original GLES multi-pass renderer."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT=Path(__file__).resolve().parent.parent
FPS=30
DURATION=24

def verify(path,w,h):
    info=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-show_format','-of','json',str(path)]))
    assert len(info['streams'])==1,info
    v=info['streams'][0]
    assert (v['width'],v['height'])==(w,h),v
    assert v['codec_name']=='h264' and v['pix_fmt']=='yuv420p',v
    assert v['profile'] in ('Baseline','Constrained Baseline') and v['level']<=31,v
    assert v['avg_frame_rate']=='30/1' and int(v['nb_frames'])==FPS*DURATION,v
    assert abs(float(info['format']['duration'])-DURATION)<.05,info
    checks=subprocess.check_output(['ffmpeg','-v','error','-i',str(path),'-vf','select=eq(n\\,90)+eq(n\\,360)+eq(n\\,660)','-fps_mode','vfr','-an','-f','framemd5','-'],text=True)
    hashes=[line.rsplit(',',1)[-1].strip() for line in checks.splitlines() if line and not line.startswith('#')]
    assert len(hashes)==3 and len(set(hashes))==3,hashes
    print(f'Verified Lightshow: {w}x{h}, {FPS*DURATION} frames, silent AVC and motion')

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--scene',required=True,choices=['lightshow'])
    parser.add_argument('--orientation',required=True,choices=['landscape','portrait'])
    parser.add_argument('--verify-only',action='store_true')
    args=parser.parse_args()
    w,h=(1280,720) if args.orientation=='landscape' else (720,1280)
    output=ROOT/'assets/background_loops'/f'lightshow_{args.orientation}.mp4'
    if not args.verify_only:
        output.parent.mkdir(parents=True,exist_ok=True)
        tmp=output.with_suffix('.tmp.mp4')
        env=dict(os.environ,FPS=str(FPS),DURATION=str(DURATION),VYBE_CAMERA_MOTION='1')
        env.pop('VYBE_PALETTE',None)
        try:
            subprocess.run([sys.executable,str(ROOT/'tools/lightshow/render_lightshow.py'),str(w),str(h),str(tmp)],env=env,check=True)
            verify(tmp,w,h)
            os.replace(tmp,output)
        finally:
            if tmp.exists():tmp.unlink()
    verify(output,w,h)
if __name__=='__main__':main()
