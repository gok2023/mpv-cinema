"""One queued frame of lookahead. Only accept graded, limited-range Rec.709 SDR."""
from array import array
from pathlib import Path

import vapoursynth as vs

core = vs.core
core.num_threads = 4
core.max_cache_size = 384
root = Path(__file__).resolve().parents[1] / "runtime-ai" / "runtime"
if not hasattr(core, "trt"):
    core.std.LoadPlugin(path=str(root / "vstrt.dll"))
mode = user_data.decode() if isinstance(user_data, bytes) else user_data
src = video_in
w, h = src.width, src.height
if mode not in ("rife", "span") or w > 1920 or h > 1080 or src.format.color_family != vs.YUV:
    raise ValueError("Expected HD YUV video")
if mode == "span" and (w, h) != (1280, 720):
    raise ValueError("SPAN requires 1280 x 720")


def infer(inputs, name):
    return core.trt.Model(inputs, engine_path=str(root / (name + ".engine")),
                          num_streams=1, use_cuda_graph=True, verbosity=2)


def grid(rgb, cols):
    # Generate the normalized flow coordinates once, reusing a frame for all pairs.
    width, height = rgb.width, rgb.height
    def axis(n, f):
        out = f.copy()
        line = array("f", (2 * x / (width - 1) - 1 for x in range(width))).tobytes()
        for y in range(height):
            if not cols:
                line = (array("f", [2 * y / (height - 1) - 1]) * width).tobytes()
            out[0][y:y+1].cast("B")[:] = line
        return out
    blank = rgb.std.BlankClip(format=vs.GRAYS, length=1)
    return blank.std.ModifyFrame(blank, axis).resize.Point(format=vs.GRAYH).std.Loop(rgb.num_frames)


def pad(clip, width, height):
    return clip if (w, h) == (width, height) else clip.std.AddBorders(right=width-w, bottom=height-h)


def motion():
    width, height = (1920, 1088) if w > 1280 or h > 720 else (1280, 736)
    rgb = pad(src.resize.Bicubic(format=vs.RGBH, matrix_in_s="709", range_in_s="limited"), width, height)
    def plane(value):
        return rgb.std.BlankClip(format=vs.GRAYH, color=[value], keep=True)
    model = "rife-1920x1088" if width == 1920 else "rife_v4.15_lite-1280x736"
    raw = infer([rgb, rgb[1:] + rgb[-1], plane(.5), grid(rgb, True), grid(rgb, False),
                 plane(2 / (width - 1)), plane(2 / (height - 1))], model)
    mid = raw.std.CropAbs(w, h).resize.Bicubic(format=src.format.id, matrix_s="709",
               range_s="limited", dither_type="ordered").std.CopyFrameProps(src)
    changes = src.std.PlaneStats(src[1:] + src[-1])
    def cut(n, f):
        difference = f.props.PlaneStatsDiff
        return mid if 0 < difference < 0.12 else src
    frames = src.std.FrameEval(cut, prop_src=changes, clip_src=[src, mid])
    return core.std.Interleave([src, frames])


def upscale():
    rgb = src.resize.Bicubic(format=vs.RGBH, matrix_in_s="709", range_in_s="limited")
    raw = infer([rgb], f"performance-{w}x{h}")
    return raw.resize.Bicubic(format=vs.YUV444P10, matrix_s="709", range_s="limited",
                              dither_type="ordered").std.CopyFrameProps(src)

(motion() if mode == "rife" else upscale()).set_output()
