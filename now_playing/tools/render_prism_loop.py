"""Render approved Prism V6 with its exact 19.5 shader-second cycle."""
import argparse
import subprocess
import render_background_loop as base

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--scene', required=True, choices=['prism'])
    parser.add_argument('--orientation', required=True, choices=['portrait','landscape'])
    parser.add_argument('--verify-only', action='store_true')
    args=parser.parse_args()
    base.PALETTES['prism']=(0x45CFFF,0xB768FF,0xFFB34C)
    w,h=(1280,720) if args.orientation=='landscape' else (720,1280)
    output=base.ROOT/'assets/background_loops'/f'prism_{args.orientation}.mp4'
    if not args.verify_only:
        base.render('prism',args.orientation,w,h,output)
    base.verify(output,w,h)
    checks=subprocess.check_output(['ffmpeg','-v','error','-i',str(output),'-vf',r'select=eq(n\,90)+eq(n\,450)+eq(n\,810)','-fps_mode','vfr','-an','-f','framemd5','-'],text=True)
    hashes=[line.rsplit(',',1)[-1].strip() for line in checks.splitlines() if line and not line.startswith('#')]
    assert len(hashes)==3 and len(set(hashes))==3,hashes
if __name__=='__main__':main()
