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


def benchmark(binary, folder, repeats, sizes, quality):
    rows = []
    for size in sizes:
        elapsed = [[] for _ in range(3)]
        for repeat in range(repeats):
            log = folder / f"{quality}-{size}-{repeat}.txt"
            data = run(binary, log, "--bench", "--weather", "partly", "--size", size,
                       "--quality", quality)
            views = re.findall(r"bench view (\d+).*?frames, ([\d.]+) ms per frame", data)
            stats = re.findall(r"scene (\d+x\d+), frame intervals ms: p50 ([\d.]+), p95 ([\d.]+), p99 ([\d.]+), worst ([\d.]+)", data)
            if len(stats) != 3 or [i for i, _ in views] != ["0", "1", "2"]:
                raise RuntimeError(f"Incomplete benchmark in {log}")
            for (view, ms), (internal, *percentiles) in zip(views, stats):
                elapsed[int(view)].append(float(ms))
                rows.append([quality, size, internal, view, repeat, ms, *percentiles])
        for route, times in zip(("aerial", "interior", "hilltop"), elapsed):
            ms = statistics.median(times)
            print(f"{quality} {size} {route}: {ms:.2f} ms, {1000 / ms:.1f} fps")
    with (folder / "timings.csv").open("w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["quality", "output", "internal", "view", "run", "mean_ms",
                         "p50_ms", "p95_ms", "p99_ms", "worst_ms"])
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("output", type=Path, help="New directory for this build and asset set")
    parser.add_argument("--quality", choices=["auto", "balanced", "fast", "native"], default="auto")
    parser.add_argument("--runs", type=int, default=3, help="Zero for captures alone")
    parser.add_argument("--sizes", nargs="+", default=["1920x1080", "3024x1964"])
    parser.add_argument("--frames", type=int, default=0, help="Capture a moving sequence per route at the first size")
    args = parser.parse_args()
    if min(args.runs, args.frames) < 0 or args.runs + args.frames == 0:
        parser.error("Choose a positive run or frame count")
    binary = args.binary.resolve(strict=True)
    folder = args.output.resolve()
    folder.mkdir(parents=True)
    if args.runs:
        benchmark(binary, folder, args.runs, args.sizes, args.quality)
    if args.frames:
        for name, (look, move, weather) in ROUTES.items():
            run(binary, folder / f"{name}.txt", "--frame", folder / f"{name}.ppm",
                "--look", look, "--move", move, "--sequence", str(args.frames),
                "--size", args.sizes[0], "--quality", args.quality, "--time", "10",
                "--weather", weather)


if __name__ == "__main__":
    main()
