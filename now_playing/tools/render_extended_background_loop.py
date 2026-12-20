"""Render and verify all fifteen VYBE background video equivalents.

The five original 720p scenes retain their encoded caches, timings and
dimensions. The ten newer scenes use 540p at 30 FPS for lower-powered
Android head units. The source shaders and the offline renderer timebase
are identical to the live versions. No audio track is generated.
"""
import argparse
import subprocess
import render_background_loop as base

NEW_PALETTES = {
    "liquid_chrome": (0xE6F1FF, 0x6D8CAC, 0x26394E),
    "aurora": (0x22F6A0, 0x8955F6, 0x39B9FF),
    "deep_space": (0xFF3DA7, 0x3766FF, 0x9A4DFF),
    "electric_storm": (0x80C5FF, 0x3858DB, 0xD7E8FF),
    "prism": (0x45CFFF, 0xB768FF, 0xFFB34C),
    "ember": (0xFF7926, 0xD23416, 0xFFD07A),
    "hyperspace": (0x39BFFF, 0x3845FF, 0xA664FF),
    "bioluminescence": (0x00E7C6, 0x247BFF, 0x8CEFFF),
    "ocean_abyss": (0x35DFFF, 0x126EB9, 0x9CF5FF),
    "digital_rain": (0x21F5A0, 0x008F9B, 0x8CFFE6),
}
base.PALETTES.update(NEW_PALETTES)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--scene", required=True, choices=tuple(base.PALETTES))
    parser.add_argument("--orientation", required=True,
                        choices=("landscape", "portrait"))
    parser.add_argument("--verify-only", action="store_true")
    args = parser.parse_args()
    w, h = (960, 540) if args.scene in NEW_PALETTES else (1280, 720)
    if args.orientation == "portrait":
        w, h = h, w
    output = base.ROOT / "assets/background_loops" / (
        args.scene + "_" + args.orientation + ".mp4")
    if not args.verify_only:
        base.render(args.scene, args.orientation, w, h, output)
    base.verify(output, w, h)
    if args.scene in NEW_PALETTES:
        # Check independent positions within the clip, not only metadata.
        checks = subprocess.check_output([
            "ffmpeg", "-v", "error", "-i", str(output),
            "-vf", "select=eq(n\\,90)+eq(n\\,360)+eq(n\\,660)",
            "-fps_mode", "vfr", "-an", "-f", "framemd5", "-"
        ], text=True)
        hashes = [line.rsplit(",", 1)[-1].strip()
                  for line in checks.splitlines()
                  if line and not line.startswith("#")]
        if len(hashes) != 3 or len(set(hashes)) != 3:
            raise RuntimeError(f"Motion verification failed for {output}: {hashes}")
        print(f"Motion verified at three positions: {output}", flush=True)

if __name__ == "__main__":
    main()
