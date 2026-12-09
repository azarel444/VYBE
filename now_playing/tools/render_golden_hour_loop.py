"""Offline Golden Hour renderer: original Flutter shader, local H.264 loop.

Run from now_playing. The runtime shader is never changed. Frames use the
same top-left coordinates as Flutter; framebuffer row zero is the video top.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent.parent
SHADER = ROOT / "shaders/golden_hour.frag"
OUTPUT = ROOT / "assets/background_loops/golden_hour_landscape.mp4"
W, H, FPS, DURATION = 1280, 720, 30, 30
BASE_SPEED = .65
BLEND_SECONDS = 4.0

def verify(path):
    info = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_streams", "-show_format",
        "-of", "json", str(path)
    ]))
    streams = info["streams"]
    assert len(streams) == 1, streams
    v = streams[0]
    assert v["codec_name"] == "h264" and v["pix_fmt"] == "yuv420p", v
    assert (v["width"], v["height"]) == (W, H), v
    assert v["avg_frame_rate"] == "30/1", v
    assert int(v["nb_frames"]) == FPS * DURATION, v
    assert abs(float(info["format"]["duration"]) - DURATION) < .05, info
    print("Verified:", path, path.stat().st_size, "bytes")

def render():
    import moderngl
    source = SHADER.read_text()
    source = source.replace("#include <flutter/runtime_effect.glsl>", "")
    source = source.replace("FlutterFragCoord().xy", "gl_FragCoord.xy")
    replacements = [
        ("void main() {", "vec4 originalScene(float sceneTime) {"),
        ("float t=uTime;", "float t=sceneTime;"),
        ("fragColor=vec4(col,1.);", "return vec4(col,1.);"),
    ]
    for old, new in replacements:
        if source.count(old) != 1:
            raise RuntimeError("Original shader changed: " + old)
        source = source.replace(old, new)
    # At the loop seam the previous frame approaches originalScene(period)
    # and the first frame is originalScene(period), with matching velocity.
    # Smoothly transition into the beginning only during the first 4 seconds.
    frag = "#version 330\n" + source + """
void main() {
    const float period = 19.5;
    const float blend = 2.6;
    if (uTime < blend) {
        float weight = smoothstep(0.0, blend, uTime);
        fragColor = mix(originalScene(period+uTime), originalScene(uTime), weight);
    } else {
        fragColor = originalScene(uTime);
    }
}
"""
    ctx = moderngl.create_standalone_context(require=330, backend="egl")
    print("Offline renderer:", ctx.info.get("GL_RENDERER"), flush=True)
    program = ctx.program(vertex_shader="""#version 330
void main() {
    vec2 p = vec2((gl_VertexID == 1) ? 3.0 : -1.0,
                  (gl_VertexID == 2) ? 3.0 : -1.0);
    gl_Position = vec4(p, 0, 1);
}
""", fragment_shader=frag)
    vao = ctx.vertex_array(program, [])
    fb = ctx.simple_framebuffer((W, H), components=4, dtype="f1")
    fb.use()
    ctx.viewport = (0, 0, W, H)
    program["uSize"].value = (W, H)
    program["uGold"].value = (1.0, 199/255, 107/255)
    program["uAmber"].value = (1.0, 138/255, 53/255)
    program["uAccent"].value = (1.0, 224/255, 161/255)
    program["uLightOrigin"].value = (.515, .69)
    program["uBass"].value = 0.0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    tmp = OUTPUT.with_suffix(".tmp.mp4")
    args = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo", "-pixel_format", "rgb24", "-video_size", f"{W}x{H}",
        "-framerate", str(FPS), "-i", "-", "-an", "-c:v", "libx264",
        "-profile:v", "baseline", "-level:v", "3.1", "-pix_fmt", "yuv420p",
        "-preset", "fast", "-crf", "20", "-maxrate", "4M", "-bufsize", "8M",
        "-g", str(FPS * 2), "-movflags", "+faststart", str(tmp)
    ]
    encoder = subprocess.Popen(args, stdin=subprocess.PIPE)
    try:
        for i in range(FPS * DURATION):
            program["uTime"].value = i / FPS * BASE_SPEED
            vao.render(mode=moderngl.TRIANGLES, vertices=3)
            pixels = fb.read(components=3, alignment=1)
            if i == 0 and max(pixels) < 40:
                raise RuntimeError("Shader produced an unexpectedly black frame")
            encoder.stdin.write(pixels)
            if i % 60 == 0:
                print(f"Rendered {i+1}/{FPS*DURATION}", flush=True)
        encoder.stdin.close()
        if encoder.wait() != 0:
            raise RuntimeError("ffmpeg encoding failed")
        verify(tmp)
        os.replace(tmp, OUTPUT)
    finally:
        if encoder.poll() is None:
            encoder.kill()
            encoder.wait()
        if tmp.exists():
            tmp.unlink()

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    if not args.verify_only:
        render()
    verify(OUTPUT)
