"""Generate the compact, opaque RGBA fixture-pose lookup for the live GPU shader.

No frames or lighting images are stored. For each fixture at 60Hz we pack
signed unit-vector components at 16-bit precision plus an 8-bit power value.
The ring direction is relative to its geometric radial axis so any aspect
ratio uses the correct live origin. Row 1440 duplicates row zero for looping.
"""
import math
import json
import argparse
from pathlib import Path
from choreography import cue

ROOT = Path(__file__).resolve().parent
TAU = math.tau
FPS = 60
N = 24 * FPS
fixtures = json.loads((ROOT / 'fixtures.json').read_text())
assert len(fixtures) == 74

def smooth(v):
    v = min(1., max(0., v))
    return v*v*(3.-2.*v)

def pose(t, fixture):
    g,u,v,side,f,radius = fixture
    # The LUT stores the ring angle relative to radial direction, not a
    # landscape position. The shader rotates by the actual radial axis.
    side = side or (1 if u >= .5 else -1)
    phase = TAU*t/24.
    q=t/3.; k=int(q)%8; blend=smooth((q-int(q)-.61)/.39)
    a0,p0 = cue(k,g,side,f,1.,.11,phase)
    a1,p1 = cue((k+1)%8,g,side,f,1.,.11,phase)
    a = a0 + blend*((a1-a0+math.pi)%TAU-math.pi)
    a += (.29 if g in ('arch','over','floor') else .13)*math.sin(phase*8.+f*.8)*side
    wave = .5+.5*math.cos(phase*24.-f*TAU+(0 if side>=0 else math.pi*.15))
    power=(p0+(p1-p0)*blend)*(.68+.32*wave if g in ('wing','cluster') else .47+.53*wave**1.5)*(1.-.16*math.sin(math.pi*blend))
    return math.cos(a),math.sin(a),power

def pack(p):
    x,y,power=p
    sx=round((.5+.5*x)*65535); sy=round((.5+.5*y)*65535)
    return bytes((sx>>8,sy>>8,round(power*255),255,sx&255,sy&255,0,255))

def generate():
    result=bytearray()
    for row in range(N+1):
        t=(row%N)/FPS
        for lamp in fixtures:
            result.extend(pack(pose(t,lamp)))
    assert result[:74*8]==result[-74*8:]
    assert len(result)==148*(N+1)*4
    return result

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--verify',action='store_true')
    args=parser.parse_args()
    out=ROOT.parent.parent/'assets/backgrounds/lightshow_cues.rgba'
    expected=generate()
    if args.verify:
        assert out.read_bytes()==expected, 'Regenerate the Lightshow live cue data'
        print(f'Verified {len(expected)} cue bytes, seamless 24-second pose table')
    else:
        out.write_bytes(expected)
        print(f'Wrote {len(expected)} bytes: 148 x {N+1} opaque RGBA')
