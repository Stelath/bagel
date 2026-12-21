"""Capture repeatable seed-one routes and summarize elapsed frame times without vendor tools."""

import argparse
import csv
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


def benchmark(binary, folder, repeats, sizes, quality, scale):
    rows = []
    for size in sizes:
        elapsed = [[] for _ in range(3)]
        for repeat in range(repeats):
            log = folder / f"{quality}-{size}-{repeat}.txt"
            extra = ["--scale", str(scale)] if scale is not None else []
            data = run(binary, log, "--bench", "--weather", "partly", "--size", size,
                       "--quality", quality, *extra)
            for output, internal, view, ms, *stats in measurements(data):
                if output != size:
                    raise RuntimeError(f"Requested {size} but got {output} in {log}")
                elapsed[view].append(float(ms))
                rows.append([quality, size, internal, view, repeat, ms, *stats])
        for route, times in zip(("aerial", "interior", "hilltop"), elapsed):
            ms = statistics.median(times)
            print(f"{quality} {size} {route}: {ms:.2f} ms, {1000 / ms:.1f} fps")
    with (folder / "timings.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["quality", "output", "internal", "view", "run", "mean_ms", "gpu_ms",
                         "p50_ms", "p95_ms", "p99_ms", "worst_ms", "cluster_triangles",
                         "terrain_patches", "terrain_triangles", "loaded", "voxel_instances", "splats"])
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path, help="New directory for this build and asset set")
    parser.add_argument("--quality", choices=["auto", "balanced", "fast", "native", "high"], default="auto")
    parser.add_argument("--scale", type=float, help="Override internal render scale for timings and captures")
    parser.add_argument("--runs", type=int, default=3, help="Zero for captures alone")
    parser.add_argument("--sizes", nargs="+", default=["1920x1080", "3024x1964"])
    parser.add_argument("--frames", type=int, default=0, help="Capture a moving sequence per route at the first size")
    args = parser.parse_args()
    if args.scale is not None and not 0 < args.scale <= 1:
        parser.error("Render scale must be greater than zero and at most one")
    if min(args.runs, args.frames) < 0 or args.runs + args.frames == 0:
        parser.error("Choose a positive run or frame count")
    binary = args.binary.resolve(strict=True)
    folder = args.output.resolve()
    folder.mkdir(parents=True)
    if args.runs:
        benchmark(binary, folder, args.runs, args.sizes, args.quality, args.scale)
    if args.frames:
        for name, (look, move, weather) in ROUTES.items():
            run(binary, folder / f"{name}.txt", "--frame", folder / f"{name}.ppm",
                "--look", look, "--move", move, "--sequence", str(args.frames),
                "--size", args.sizes[0], "--quality", args.quality, "--time", "10",
                "--weather", weather, *(["--scale", str(args.scale)] if args.scale else []))


if __name__ == "__main__":
    main()
