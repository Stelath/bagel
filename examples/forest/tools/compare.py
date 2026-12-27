"""Capture repeatable seed-one routes and summarize elapsed frame times without vendor tools."""

import argparse
import csv
import math
import re
import statistics
import subprocess
from pathlib import Path

# Eye and target in world metres. The camera moves by the same amount each frame.
ROUTES = {
    "meadow": ("-2782,154.3,-2662,-2735.8,153.0,-2643", "0.06,0,0.04,0.001", "partly"),
    "wildflowers": ("-1012,186.45,-1932,-1062,179,-2018.6", "-0.02,0,-0.035,0.001", "partly"),
    "woodland": ("-1514.8,189.4,2184.7,-1562,189.4,2096.5", "-0.02,0,-0.04,0.002", "clear"),
    "bank": ("-2899,128.2,-2433,-2912,125.6,-2432", "-0.04,0,0,0.002", "after_rain"),
    "ridge": ("-2867,294,-2739,-2774,284,-2701", "0.5,0,0.2,0.001", "partly"),
}


def run(binary, log, *options):
    result = subprocess.run([binary, *options], cwd=binary.parent, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    log.write_text(result.stdout)
    result.check_returncode()
    if "engine's own anti-aliasing does it" in result.stdout:
        raise RuntimeError(f"Requested upscaler was unavailable. See {log}")
    if re.search(r"OVERFLOWED|\b[1-9]\d* dropped|Validation Error", result.stdout):
        raise RuntimeError(f"Check draw limits and validation in {log}")
    return result.stdout


def measurements(data):
    """Pair each view with the counters printed before the next view."""
    chunks = re.split(r"^bench view ", data, flags=re.MULTILINE)[1:]
    if len(chunks) != 3:
        raise ValueError("Expected one aerial, interior and hilltop view")
    for view, chunk in enumerate(chunks):
        header = chunk.splitlines()[0]
        frame = re.match(r"(\d+) at (\d+x\d+).*?frames, ([\d.]+) ms per frame.*?, (?:([\d.]+) ms of GPU time|GPU time unavailable)", header)
        geometry = re.search(r"with (\d+) triangles, draw list .*?, (\d+) terrain patches with (\d+) triangles, (\d+) world instances loaded, (\d+) drawn as voxels with (\d+) splats", header)
        intervals = re.search(r"scene (\d+x\d+), frame intervals ms: p50 ([\d.]+), p95 ([\d.]+), p99 ([\d.]+), worst ([\d.]+)", chunk)
        if not frame or not geometry or not intervals or int(frame[1]) != view:
            raise ValueError(f"Incomplete benchmark at view {view}")
        yield (frame[2], intervals[1], view, frame[3], frame[4], *intervals.groups()[1:], *geometry.groups())


def benchmark(binary, folder, repeats, sizes, quality, scale, upscaler):
    rows = []
    for size in sizes:
        elapsed = [[] for _ in range(3)]
        for repeat in range(repeats):
            log = folder / f"{quality}-{size}-{repeat}.txt"
            extra = ["--upscaler", upscaler] + (["--scale", str(scale)] if scale is not None else [])
            data = run(binary, log, "--bench", "--weather", "partly", "--size", size,
                       "--quality", quality, *extra)
            for output, internal, view, ms, *stats in measurements(data):
                if output != size:
                    raise RuntimeError(f"Requested {size} but got {output} in {log}")
                elapsed[view].append(float(ms))
                rows.append([quality, size, internal, view, repeat, ms, *stats, upscaler])
        for route, times in enumerate(elapsed):
            ms = statistics.median(times)
            print(f"{upscaler} {quality} {size} view {route}: {ms:.2f} ms, {1000 / ms:.1f} fps")
    with (folder / "timings.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["quality", "output", "internal", "view", "run", "mean_ms", "gpu_ms",
                         "p50_ms", "p95_ms", "p99_ms", "worst_ms", "cluster_triangles",
                         "terrain_patches", "terrain_triangles", "loaded", "voxel_instances", "splats", "upscaler"])
        writer.writerows(rows)


def frame_pixels(path):
    data = path.read_bytes()
    header = b"P6\n960 540\n255\n"
    if not data.startswith(header) or len(data) != len(header) + 960 * 540 * 3:
        raise ValueError(f"Invalid capture in {path}")
    return memoryview(data)[len(header):]


def check_stop(binary, folder, upscaler):
    """Translate 1.25 m in 40 steps and compare to a stationary camera at the exact endpoint."""
    for tag, x, step in (("strafe", -2977.25, 0.03125), ("fixed", -2976, 0)):
        run(binary, folder / f"{tag}.log", "--frame", folder / f"{tag}.ppm",
            "--look", f"{x},137.64,-2616,{x+12},127.64,-2664",
            "--sequence", "81", "--move", f"{step},0,0,0", "--stop", "40",
            "--size", "960x540", "--quality", "high", "--wind", "2.6", "--upscaler", upscaler)

    with (folder / "stop.csv").open("w", newline="") as output:
        rows = csv.writer(output)
        rows.writerow(["after_stop", "fraction_ge12", "mean_absolute_luma", "edge_ratio"])
        for k in range(40, 81):
            def sample(tag):
                pix = frame_pixels(folder / f"{tag}_{k:03}.ppm")
                def luma(i):
                    return 0.2126 * pix[i] + 0.7152 * pix[i+1] + 0.0722 * pix[i+2]
                return [(luma(i), abs(luma(i) - luma(i-3))) for i in range(3, len(pix), 93) if i % 2880]
            a, b = sample("strafe"), sample("fixed")
            delta = [abs(x[0] - y[0]) for x, y in zip(a, b)]
            ratio = sum(x[1] for x in a) / sum(y[1] for y in b)
            changed = sum(d >= 12 for d in delta) / len(delta)
            rows.writerow([k-40, changed, sum(delta) / len(delta), ratio])
        print(f"After 40 stopped frames, {changed:.3%} differ by 12/255 or more, edge ratio {ratio:.3f}")
        if changed > 0.01 or not 0.9 < ratio < 1.1:
            raise RuntimeError("Inspect post-stop ghosting and lost detail")


def check_motion(binary, folder, upscaler):
    """Track fixed scene points through a yaw sweep at the reference woodland stop."""
    width, height = 960, 540
    f = height / (2 * math.tan(0.88 / 2))
    cp, sp = math.cos(-0.20), math.sin(-0.20)
    rays = []
    for y in range(16, height - 16, 8):
        b = (height / 2 - y - 0.5) / f
        for x in range(64, width - 16, 8):
            rays.append(((x + 0.5 - width / 2) / f, sp + b * cp, cp - b * sp))
    for name, wind in (("calm", "0"), ("wind", "2.6")):
        run(binary, folder / f"{name}.log", "--frame", folder / f"{name}.ppm",
            "--view", "1", "--sequence", "60", "--move", "0,0,0,0.001",
            "--size", "960x540", "--quality", "high", "--wind", wind, "--upscaler", upscaler)
        changes = total = 0
        previous = {}
        for k in range(60):
            pixels = frame_pixels(folder / f"{name}_{k:03}.ppm")

            def luma(i):
                return 0.2126 * pixels[i] + 0.7152 * pixels[i+1] + 0.0722 * pixels[i+2]

            c, s = math.cos(k * 0.001), math.sin(k * 0.001)
            frame = {}
            for index, (u, v, z) in enumerate(rays):
                forward = z * c + u * s
                scale = f / (forward * cp + v * sp)
                x = width / 2 - 0.5 + scale * (u * c - z * s)
                y = height / 2 - 0.5 - scale * (v * cp - forward * sp)
                if not (0 <= x < width - 1 and 0 <= y < height - 1):
                    continue
                a, b = x - int(x), y - int(y)
                p = 3 * (int(y) * width + int(x))
                q = p + width * 3
                value = ((1-b) * ((1-a) * luma(p) + a * luma(p+3)) +
                         b * ((1-a) * luma(q) + a * luma(q+3)))
                frame[index] = value
                if k >= 3 and index in previous:
                    changes += abs(value - previous[index]) >= 12
                    total += 1
            if not frame or max(frame.values()) - min(frame.values()) < 64:
                raise ValueError("Woodland capture is blank or lacks contrast")
            previous = frame
        print(f"{name}: {changes / total:.3%} of samples changed by at least 12/255")
        if changes / total > 0.009:
            raise RuntimeError(f"Inspect the {name} pan for temporal instability")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path, help="New directory for this build and asset set")
    parser.add_argument("--quality", choices=["auto", "balanced", "fast", "native", "high"], default="auto")
    parser.add_argument("--upscaler", choices=["taa", "metalfx", "dlss", "fsr"], default="taa")
    parser.add_argument("--scale", type=float, help="Override internal render scale for timings and captures")
    parser.add_argument("--runs", type=int, default=3, help="Zero for captures alone")
    parser.add_argument("--sizes", nargs="+", default=["1920x1080", "3024x1964"])
    parser.add_argument("--frames", type=int, default=0, help="Capture a moving sequence per route at the first size")
    parser.add_argument("--motion-test", action="store_true",
                        help="Check High woodland pans and post-stop recovery against a stationary control")
    args = parser.parse_args()
    if args.scale is not None and not 0 < args.scale <= 1:
        parser.error("Render scale must be greater than zero and at most one")
    if not args.motion_test and (min(args.runs, args.frames) < 0 or args.runs + args.frames == 0):
        parser.error("Choose a positive run or frame count")
    binary = args.binary.resolve(strict=True)
    folder = args.output.resolve()
    folder.mkdir(parents=True)
    if args.motion_test:
        check_motion(binary, folder, args.upscaler)
        return check_stop(binary, folder, args.upscaler)
    if args.runs:
        benchmark(binary, folder, args.runs, args.sizes, args.quality, args.scale, args.upscaler)
    if args.frames:
        for name, (look, move, weather) in ROUTES.items():
            run(binary, folder / f"{name}.txt", "--frame", folder / f"{name}.ppm",
                "--look", look, "--move", move, "--sequence", str(args.frames),
                "--size", args.sizes[0], "--quality", args.quality, "--time", "10",
                "--weather", weather, "--upscaler", args.upscaler, *(["--scale", str(args.scale)] if args.scale else []))


if __name__ == "__main__":
    main()
