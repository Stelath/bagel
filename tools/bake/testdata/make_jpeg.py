# Writes the JPEG fixtures of tools/bake/jpeg.zig's tests: `python3 make_jpeg.py .` in this folder, with
# libjpeg-turbo's cjpeg and djpeg on the PATH (made with 3.2.1). Each jpeg_<name>.jpg comes with
# jpeg_<name>.pnm, its pixels as `djpeg -nosmooth` decodes them (integer IDCT, chroma replicated), which the
# test holds the decoder to. The other files are ones the decoder must refuse.
import os, subprocess, sys

out = sys.argv[1]

def pixel(x, y, w, h, c):
    # Smooth ramps, a hard diagonal edge and a little texture, so every frequency and both chroma planes are used.
    ramp = [x * 255 // max(1, w - 1), y * 255 // max(1, h - 1), (x + y) * 255 // max(1, w + h - 2)][c]
    edge = 90 if (x * 2 + y) % 11 < 5 else -40
    tex = ((x * 37 + y * 61 + c * 23) * 7919) % 41 - 20
    return max(0, min(255, ramp // 2 + 64 + edge * (c + 1) // 3 + tex))

def source(name, w, h, grey):
    path = os.path.join(out, name)
    n = 1 if grey else 3
    with open(path, "wb") as f:
        f.write(b"P%d\n%d %d\n255\n" % (5 if grey else 6, w, h))
        f.write(bytes(pixel(x, y, w, h, c) for y in range(h) for x in range(w) for c in range(n)))
    return path

def run(args, stdout=None):
    subprocess.run(args, check=True, stdout=stdout)

scans = os.path.join(out, "scans.txt")
with open(scans, "w") as f:
    f.write("0;\n1;\n2;\n")  # sequential, one component per scan

cases = [
    # name, width, height, grey, cjpeg switches
    ("grey", 13, 11, True, ["-grayscale"]),
    ("444", 17, 9, False, ["-sample", "1x1"]),
    ("420", 21, 19, False, ["-sample", "2x2"]),
    ("422", 19, 13, False, ["-sample", "2x1", "-optimize"]),
    ("420_restart", 35, 21, False, ["-sample", "2x2", "-restart", "2B"]),
    ("420_scans", 23, 17, False, ["-sample", "2x2", "-scans", scans]),
]
for name, w, h, grey, switches in cases:
    src = source("source.pnm", w, h, grey)
    jpg = os.path.join(out, "jpeg_%s.jpg" % name)
    run(["cjpeg", "-quality", "85"] + switches + ["-outfile", jpg, src])
    run(["djpeg", "-nosmooth", "-pnm", "-outfile", os.path.join(out, "jpeg_%s.pnm" % name), jpg])

src = source("source.pnm", 16, 16, False)
for name, switches in [("progressive", ["-progressive"]), ("arithmetic", ["-arithmetic"]), ("12bit", ["-precision", "12"]), ("lossless", ["-lossless", "1"])]:
    run(["cjpeg"] + switches + ["-outfile", os.path.join(out, "jpeg_%s.jpg" % name), src])
os.remove(src)
os.remove(scans)
