"""Quality-first AVC settings for the original VYBE shader renders.

Encode directly from uncompressed RGB frames, not an already compressed
MP4. Keep baseline H.264, 8-bit 4:2:0, level 3.1 and the original 30 FPS
so the proven silent native decoder remains compatible with head units.
"""
def quality_video_args(width, height, fps):
    # Budget enough bandwidth for particles, thin lasers and dark gradients.
    # The slow preset uses more offline CPU, not more device GPU rendering.
    limit = 5000 if min(width, height) >= 720 else 4000
    return [
        "-an", "-c:v", "libx264", "-profile:v", "baseline",
        "-level:v", "3.1", "-pix_fmt", "yuv420p",
        "-preset", "slow", "-crf", "17",
        "-maxrate", f"{limit}k", "-bufsize", f"{limit * 2}k",
        "-x264-params", "aq-mode=3:aq-strength=0.9:chroma-qp-offset=-2",
        "-refs", "2", "-g", str(fps * 2), "-movflags", "+faststart",
    ]
