"""Reduce packaged VYBE background loop sizes without changing the animation.

Keep the original render cache untouched. Try constrained baseline AVC
encodes of the exact same 900 frames. Reject excessive decoded-frame
degradation or insufficient savings, preserving the original if necessary.
"""
import argparse
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from render_background_loop import verify

MIN_MEAN = 0.955
MIN_P05 = 0.925
MIN_SAVING = 0.08
FRAME_COUNT = 900

def dimensions(path):
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height", "-of", "json", str(path)
    ]))
    stream = data["streams"][0]
    return stream["width"], stream["height"]

def compare(source, candidate, stats):
    stats.unlink(missing_ok=True)
    subprocess.run([
        "ffmpeg", "-v", "error", "-nostdin", "-threads", "2", "-i", str(source),
        "-threads", "2", "-i", str(candidate), "-filter_complex_threads", "2",
        "-filter_complex", f"[0:v][1:v]ssim=stats_file={stats}",
        "-an", "-f", "null", "-"
    ], check=True)
    scores = [float(m) for m in re.findall(r"\bAll:([0-9.]+)", stats.read_text())]
    if len(scores) != FRAME_COUNT or not all(math.isfinite(v) for v in scores):
        raise RuntimeError(f"Expected {FRAME_COUNT} valid SSIM values, got {len(scores)}")
    mean = sum(scores) / len(scores)
    p05 = sorted(scores)[int(len(scores) * .05)]
    print(f"SSIM across every frame: mean={mean:.4f}, p05={p05:.4f}", flush=True)
    return mean >= MIN_MEAN and p05 >= MIN_P05

def encode(source, output, crf, maxrate):
    subprocess.run([
        "ffmpeg", "-y", "-v", "error", "-nostdin", "-threads", "2", "-i", str(source),
        "-map", "0:v:0", "-an", "-sn", "-dn", "-c:v", "libx264",
        "-profile:v", "baseline", "-level:v", "3.1", "-pix_fmt", "yuv420p",
        "-preset", "slow", "-crf", str(crf), "-maxrate", f"{maxrate}k",
        "-bufsize", f"{maxrate * 2}k", "-g", "60", "-refs", "2", "-threads", "2",
        "-fps_mode", "passthrough", "-movflags", "+faststart", str(output)
    ], check=True)

def optimize(source, output):
    w, h = dimensions(source)
    verify(source, w, h)
    original = source.stat().st_size
    output.parent.mkdir(parents=True, exist_ok=True)

    # A cached optimized clip was validated against the same source hash.
    # Still verify the container, frame count and dimensions on every build.
    if output.exists():
        verify(output, w, h)
        if output.stat().st_size > original:
            raise RuntimeError("Cached optimized clip exceeds original size")
        print(f"Using cached optimized loop: {output}", flush=True)
        return

    high_res = min(w, h) >= 720
    # Keep 30 seconds, 30 FPS, current scene colors and exact dimensions.
    # Try a lower bitrate first; higher bitrate for difficult scenes.
    attempts = [(23, 1450 if high_res else 1100),
                (21, 2300 if high_res else 1800)]
    with tempfile.TemporaryDirectory(prefix="vybe-encode-") as tmp:
        candidate = Path(tmp) / "candidate.mp4"
        stats = Path(tmp) / "ssim.log"
        for crf, rate in attempts:
            print(f"Trying {source.name}: CRF {crf}, peak {rate} kb/s", flush=True)
            encode(source, candidate, crf, rate)
            verify(candidate, w, h)
            saving = (original - candidate.stat().st_size) / original
            if saving < MIN_SAVING:
                print(f"Rejected: only {saving:.1%} savings", flush=True)
                # A less constrained encode is not expected to be smaller.
                break
            if compare(source, candidate, stats):
                shutil.copyfile(candidate, output)
                print(f"Accepted: {original} -> {output.stat().st_size} bytes "
                      f"({saving:.1%} smaller)", flush=True)
                return
            print("Rejected: similarity below quality threshold", flush=True)
    shutil.copyfile(source, output)
    print(f"Original retained for quality: {source.name}, {original} bytes", flush=True)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        parser.error("Source and output must differ")
    optimize(args.source, args.output)

if __name__ == "__main__":
    main()
