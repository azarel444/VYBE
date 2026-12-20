"""Render original VYBE scenes into silent, seamless local H.264 clips.

No runtime shader changes. Flutter's top-left coordinate convention is
retained by reading OpenGL framebuffer row zero as the first video row.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent.parent
FPS, DURATION, SPEED, BLEND = 30, 30, .65, 4.0
PALETTES = {
    "golden_hour": (0xFFC76B, 0xFF8A35, 0xFFE0A1),
    "neon_ribbons": (0x00E7FF, 0xFF36A8, 0x665CFF),
    "club_stage": (0x00AFFF, 0xFF2B70, 0x83E9FF),
    "lightstorm": (0x436BFF, 0xFF214F, 0xAD4CFF),
    "neon_club": (0xFFB836, 0xE843EE, 0x18DEFF),
}
def rgb(c):
    return tuple(((c >> shift) & 255) / 255 for shift in (16, 8, 0))

def verify(path, w, h):
    info = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_streams", "-show_format",
        "-of", "json", str(path)
    ]))
    streams = info["streams"]
    assert len(streams) == 1, streams
    v = streams[0]
    assert v["codec_name"] == "h264" and v["pix_fmt"] == "yuv420p", v
    assert (v["width"], v["height"]) == (w, h), v
    assert v["avg_frame_rate"] == "30/1", v
    assert int(v["nb_frames"]) == FPS * DURATION, v
    assert abs(float(info["format"]["duration"]) - DURATION) < .05, info
    print("Verified:", path, path.stat().st_size, "bytes", flush=True)

def render(scene, orientation, w, h, output):
    import moderngl
    from PIL import Image
    source = (ROOT / "shaders" / (scene + ".frag")).read_text()
    if source.count("#include <flutter/runtime_effect.glsl>") != 1:
        raise RuntimeError("Unexpected Flutter shader header")
    if "FlutterFragCoord().xy" not in source:
        raise RuntimeError("Unexpected Flutter coordinate expression")
    frag = "#version 330\n" + source.replace(
        "#include <flutter/runtime_effect.glsl>", "").replace(
        "FlutterFragCoord().xy", "gl_FragCoord.xy")
    ctx = moderngl.create_standalone_context(require=330, backend="egl")
    print("Offline renderer:", ctx.info.get("GL_RENDERER"), flush=True)
    program = ctx.program(vertex_shader="""#version 330
void main() {
    vec2 p = vec2((gl_VertexID == 1) ? 3.0 : -1.0,
                  (gl_VertexID == 2) ? 3.0 : -1.0);
    gl_Position = vec4(p, 0, 1);
}
""", fragment_shader=frag)
    plate = None
    if scene == "club_stage":
        img = Image.open(ROOT / "assets/backgrounds/club_stage_plate.webp").convert("RGB")
        plate = ctx.texture(img.size, 3, img.tobytes(), alignment=1)
        plate.filter = (moderngl.LINEAR, moderngl.LINEAR)
        plate.repeat_x = False
        plate.repeat_y = False
        plate.use(location=0)
        program["uStagePlate"].value = 0
    vao = ctx.vertex_array(program, [])
    fb = ctx.simple_framebuffer((w, h), components=4, dtype="f1")
    fb.use()
    ctx.viewport = (0, 0, w, h)
    program["uSize"].value = (w, h)
    names = ("uGold", "uAmber", "uAccent") if scene == "golden_hour" else (
        ("uColorA", "uColorB", "uColorC") if scene == "neon_ribbons" else ("uA", "uB", "uC"))
    for name, color in zip(names, PALETTES[scene]):
        program[name].value = rgb(color)
    if "uLightOrigin" in program:
        program["uLightOrigin"].value = (.50, .70) if orientation == "portrait" else (.515, .69)
    if "uBass" in program:
        program["uBass"].value = 0.0
    def frame(t):
        program["uTime"].value = t * SPEED
        vao.render(mode=moderngl.TRIANGLES, vertices=3)
        return fb.read(components=3, alignment=1)

    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_suffix(".tmp.mp4")
    args = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo", "-pixel_format", "rgb24", "-video_size", f"{w}x{h}",
        "-framerate", str(FPS), "-i", "-", "-an", "-c:v", "libx264",
        "-profile:v", "baseline", "-level:v", "3.1", "-pix_fmt", "yuv420p",
        "-preset", "fast", "-crf", "20", "-maxrate", "4M", "-bufsize", "8M",
        "-g", str(FPS * 2), "-movflags", "+faststart", str(tmp)
    ]
    encoder = subprocess.Popen(args, stdin=subprocess.PIPE)
    try:
        for i in range(FPS * DURATION):
            t = i / FPS
            if t < BLEND:
                # The first frame equals the scene at exactly DURATION;
                # the final frame approaches the same point with matching
                # velocity. Smoothly blend into the initial time segment.
                f = t / BLEND
                weight = f * f * (3 - 2 * f)
                tail = Image.frombytes("RGB", (w,h), frame(DURATION+t))
                if i == 0:
                    pixels = tail.tobytes()
                else:
                    head = Image.frombytes("RGB", (w,h), frame(t))
                    pixels = Image.blend(tail, head, weight).tobytes()
            else:
                pixels = frame(t)
            if i == 0 and max(pixels) < 40:
                raise RuntimeError("Unexpectedly black opening frame")
            encoder.stdin.write(pixels)
            if i % 60 == 0:
                print(f"{scene}/{orientation}: {i+1}/{FPS*DURATION}", flush=True)
        encoder.stdin.close()
        if encoder.wait() != 0:
            raise RuntimeError("ffmpeg encoding failed")
        verify(tmp, w, h)
        os.replace(tmp, output)
    finally:
        if encoder.poll() is None:
            encoder.kill()
            encoder.wait()
        if tmp.exists():
            tmp.unlink()
        if plate is not None:
            plate.release()
        fb.release()
        vao.release()
        program.release()
        ctx.release()

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--scene", required=True, choices=tuple(PALETTES))
    parser.add_argument("--orientation", required=True, choices=("landscape", "portrait"))
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    w,h = (1280,720) if args.orientation == "landscape" else (720,1280)
    output = ROOT / "assets/background_loops" / (args.scene + "_" + args.orientation + ".mp4")
    if not args.verify_only:
        render(args.scene, args.orientation, w, h, output)
    verify(output, w, h)
