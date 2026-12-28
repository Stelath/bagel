"""wear.py GEAR_FOLDER OUT_FOLDER [NAME...]: those who ride, dressed: rider.py's parts with helmets, goggles, boots and shoes made here as
volumes, and cloth with its weave, seams and prints laid out along each limb. All stand in the frame of the bike they are on.
`night_arms` and `night_shade` are printed on `racer`, a person of the engine's person tool: his folder (person.gltf) lies in GEAR_FOLDER."""
import json
import sys
from functools import reduce
import cv2
import numpy as np
import glb
from dress import GEAR, OUT, SCUFF, load, lumps, made, turned_
from laden import nets
from sculpt import Block, smax, smin, text

smooth = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
unit = lambda v: v / np.linalg.norm(v, axis=-1, keepdims=True)


least, most = (lambda fs: reduce(np.minimum, fs)), (lambda fs: reduce(np.maximum, fs))


# --- Things worn, as volumes: metres, x to his left, facing -y, z up. Heads from the middle between the eyes, feet from the middle of the sole.
def egg(b, at, size, out=0.0): return ((1 - np.sqrt(((b.x - at[0]) / (size[0] + out)) ** 2 + ((b.y - at[1]) / (size[1] + out)) ** 2 + ((b.z - at[2]) / (size[2] + out)) ** 2)) * min(size)).astype(np.float32)
def slab(q, size, r=0.0):
    """A box with rounded edges: `q` the coordinates from its middle, `size` half its sides."""
    q = [np.abs(a) - s + r for a, s in zip(q, size)]; return r - np.sqrt(sum(np.maximum(a, 0) ** 2 for a in q)) - np.minimum(most(q), 0)
def solid(b, f): f = np.pad(np.broadcast_to(f, b.shape).astype(np.float32)[1:-1, 1:-1, 1:-1], 1, constant_values=-1); v, n, t = nets(f, b.low, b.d); return dict(points=v, normals=n, triangles=t, rest=v)
def ribbon(rows, thick):
    """A strip `thick` metres through rows of points."""
    rows = np.array(rows, float); m, k = rows.shape[:2]; a = unit(np.cross(np.gradient(rows, axis=0), np.gradient(rows, axis=1)))
    q = np.concatenate([(rows + a * thick / 2).reshape(-1, 3), (rows - a * thick / 2).reshape(-1, 3)]); i = np.arange(m * k).reshape(m, k); c = np.stack([i[:-1, :-1], i[1:, :-1], i[1:, 1:], i[:-1, 1:]], -1).reshape(-1, 4)
    tri = np.concatenate([c[:, [0, 1, 2]], c[:, [0, 2, 3]]]); edge = np.concatenate([i[0], i[1:, -1], i[-1, -2::-1], i[-2:0:-1, 0]]); nxt = np.roll(edge, -1); w = m * k
    return dict(points=q, normals=np.concatenate([a.reshape(-1, 3), -a.reshape(-1, 3)]), triangles=np.concatenate([tri, tri[:, ::-1] + w, np.stack([edge, edge + w, nxt + w], 1), np.stack([edge, nxt + w, nxt], 1)]), rest=q)


def full_shell(b, out=0.0):
    """The outside of a motocross helmet, before its port is cut."""
    f = smax(egg(b, (0, 0.078, 0.036), (0.123, 0.152, 0.134), out), egg(b, (0, 0.040, -0.062), (0.110, 0.128, 0.092), out), 0.03)
    return smax(f, egg(b, (0, -0.052, -0.080), (0.070, 0.086, 0.040), out), 0.035)


def open_shell(b, out=0.0):
    """The outside of one that is open at the face."""
    return smax(egg(b, (0, 0.082, 0.034), (0.112, 0.146, 0.118), out), egg(b, (0, 0.130, -0.002), (0.100, 0.098, 0.090), out), 0.03)


def port(b):
    """Above 0 in the opening for the face."""
    y = b.y; return smin(smin(0.049 - np.abs(b.z - 0.001) - 0.10 * np.clip(np.abs(b.x) - 0.05, 0, 1), 0.030 - y + 0.25 * np.clip(b.z, -1, 0), 0.014), 0.2 - np.abs(b.x), 0.01)


def goggles(b):
    """Goggles as (frame, foam, lens, the half-breadth at which the strap begins): they go round the face as a barrel does."""
    a = np.arctan2(b.x, 0.040 - b.y); r = np.hypot(b.x, b.y - 0.040); R = 0.092; s = a * R; z = b.z - 0.001
    edge = lambda o: smin(slab((s, z), (0.108 + o, 0.043 + o), 0.030), np.hypot(s, z + 0.060) - 0.026 + o, 0.014); g = edge(0.0); r = r + 0.10 * np.clip(np.abs(s) - 0.06, 0, 1)  # its ends lie nearer the head
    frame = smin(smin(g, 0.0095 - g, 0.002), smin(r - R + 0.026, R + 0.004 - r, 0.002), 0.002); arms = slab((np.abs(s) - 0.113, z, r - R + 0.010), (0.012, 0.024, 0.005), 0.003); arms = np.minimum(arms, -slab((np.abs(s) - 0.117, z, r - R), (0.0022, 0.0205, 0.04)))
    foam = smin(smin(g + 0.001, 0.012 - g, 0.004), smin(r - R + 0.052, R - 0.024 - r, 0.004), 0.004) + 0.0004 * b.noise(0.004, 3, 1)
    bow = R + 0.0005 - 0.9 * z ** 2; lens = np.minimum(g - 0.0075, np.minimum(r - bow + 0.003, bow - r)); posts = 0.0052 - np.hypot(np.abs(s) - 0.090, z - 0.008); posts = np.minimum(posts, np.minimum(r - R, R + 0.0055 - r))
    return np.maximum(np.maximum(frame, arms), posts), foam, lens


def helmet(kind):
    """Its parts by name; `kind` is full, for ramps and hills, or open, for trails."""
    whole = kind == 'full'; shell = full_shell if whole else open_shell; out = {}
    b = Block((-0.140, -0.150, -0.150) if whole else (-0.130, -0.085, -0.110), (0.140, 0.245, 0.185) if whole else (0.130, 0.250, 0.165), 0.0021); x, y, z = b.x, b.y, b.z; own = shell(b)
    if whole:
        # Pressed lines from brow to nape, the edge of a wing over the ears, and a lip about the port.
        ridges = 0.0040 * smooth(0.004, -0.002, np.abs(np.abs(x) - 0.046 - 0.10 * (y - 0.05) ** 2) - 0.007) * smooth(0.075, 0.095, z) + 0.0035 * smooth(-0.002, 0.004, 0.030 - np.abs(z + 0.045 - 0.35 * (y - 0.04))) * smooth(0.02, 0.05, y) * smooth(0.0, 0.03, 0.20 - y)
        hole = port(b); body = own + ridges; lip = np.minimum(np.abs(hole + 0.002) * -1 + 0.0042, own + 0.0035); trim = np.minimum(lip, 0.0215 + 0.0 - np.abs(-own - 0.010) - 0.008)
        # The mouth's vent with bars before a mesh, side slots, and brow vents.
        mouth = np.minimum(slab((x, z + 0.082), (0.036 - 0.25 * np.abs(z + 0.082), 0.016), 0.008), -0.085 - y); bars = least([mouth + 0.002, 0.0022 - np.abs(np.mod(z + 0.082 + 0.0055, 0.011) - 0.0055), own + 0.006, -own + 0.004])
        side = most([np.minimum(slab(((y + 0.060 - 0.028 * k) + 0.5 * (z + 0.085), z + 0.085), (0.0075, 0.014), 0.004), np.abs(x) - 0.03) for k in (0, 1, 2)]); brow = np.minimum(most([slab((np.abs(x) - 0.022 - 0.03 * k, z - 0.088 + 0.02 * k), (0.010, 0.0045), 0.003) for k in (0, 1)]), 0.01 - y)
        holes = most([mouth, side, brow]); body = least([body, -shell(b, -0.016), -hole, -holes, z + 0.138 - 0.10 * np.clip(-y, -1, 0.0) ])
        out['shell'] = solid(b, body); out['trim'] = solid(b, np.maximum(trim, bars)); out['liner'] = solid(b, least([shell(b, -0.0155), -shell(b, -0.034), -hole - 0.004, z + 0.128, 0.6 + 0 * x]) + 0.0006 * b.noise(0.006, 5, 1))
    else:
        rim = z - 0.040 + 0.085 * smooth(0.015, 0.085, y) - 0.010 * smooth(0.14, 0.22, y); lines = 0.0045 * np.cos(np.abs(x) * 2 * np.pi / 0.040) * smooth(0.055, 0.09, z)
        # Long vents run back over the crown between ribs, and three behind the ears.
        vents = most([smin(0.0085 - np.abs(np.abs(x) - c * (1 - 1.2 * (y - 0.07) ** 2 / 0.02 * 0.2)), 0.030 - np.abs(y - at), 0.008) for c, at in ((0.0, -0.005), (0.0, 0.085), (0.0, 0.165), (0.038, 0.030), (0.038, 0.115), (0.074, 0.055), (0.074, 0.135))]); vents = np.minimum(vents, z - 0.062)
        side = most([np.minimum(slab(((y - at) + 0.4 * (z - 0.045), z - 0.045), (0.016, 0.0065), 0.005), np.abs(x) - 0.05) for at in (0.055, 0.105, 0.155)]); holes = np.maximum(vents, side)
        out['shell'] = solid(b, least([smin(own + lines, -holes, 0.005), -shell(b, -0.012), smin(rim, own + lines + 0.02, 0.004)])); out['liner'] = solid(b, least([shell(b, -0.012), -shell(b, -0.027), rim - 0.003, -holes - 0.003 + 0.010]) + 0.0006 * b.noise(0.006, 5, 1))
        out['trim'] = solid(b, least([shell(b, 0.0010), -shell(b, -0.006), rim + 0.004, 0.0055 - rim]))
        ear = lambda s: [ribbon([[(s * x0, y0 + w, z0) for x0, y0, z0 in zip(np.interp(t, (0, 0.6, 1), (0.086, 0.076, 0.030)), np.interp(t, (0, 0.6, 1), (y1, 0.045, -0.005)), np.interp(t, (0, 0.6, 1), (0.03, -0.075, -0.128)))] for w in (-0.007, 0, 0.007)], 0.002) for y1 in (0.02, 0.095) for t in [np.linspace(0, 1, 14)]]; out['strings'] = joined(ear(1) + ear(-1))
    # The peak: a plate with two raised ribs and slots between.
    p = Block((-0.125, -0.215, 0.05), (0.125, 0.060, 0.215), 0.0017); root, front = (0.012, -0.165) if whole else (0.010, -0.115); t = np.clip((root - p.y) / (root - front), 0, 1); half = (0.112 if whole else 0.100) - 0.034 * t ** 2; q = p.x / half
    h = (0.128 if whole else 0.100) + (0.046 if whole else 0.022) * t - 0.050 * q ** 2 * (1 - 0.35 * t) + 0.0055 * smooth(0.10, 0.03, np.abs(np.abs(q) - 0.45)) + 0.003 * smooth(0.2, 0.1, np.abs(q)); plate = smin(0.0026 - np.abs(p.z - h) * 0.9, smin(half - np.abs(p.x), np.minimum(p.y - front + 0.030 * q ** 2 * -1, root + 0.05 * q ** 2 - p.y), 0.02), 0.002)
    out['peak'] = solid(p, np.minimum(plate, -np.minimum(slab((np.abs(p.x) - 0.024, p.y - (root + front) / 2 - 0.01), (0.010, 0.040), 0.006), 1))) if whole else solid(p, plate); out['bolts'] = joined([ball((s * (0.121 if whole else 0.104), 0.035, 0.070), (0.005, 0.009, 0.009)) for s in (1, -1)])
    g = Block((-0.125, -0.075, -0.062), (0.125, 0.075, 0.060), 0.0013); frame, foam, lens = goggles(g); out['frame'], out['foam'], out['lens'] = solid(g, frame), solid(g, foam), solid(g, lens)
    lift = lambda y: 0.001 + 0.10 * np.clip(y, 0, 1) * (1 if whole else 0.9); band = least([0.0205 - np.abs(z - lift(y)), shell(b, 0.0045), -shell(b, 0.0010), y - 0.022, np.abs(x) + 10 * np.clip(y - 0.05, 0, 1) - 0.05]); out['strap'] = solid(b, band)
    # From the goggles' ends to where the shell takes it up.
    ends = []
    for s in (1, -1):
        a = np.array([s * 0.098, 0.004, 0.001]); c = np.array([s * (0.120 if whole else 0.112), 0.040, 0.005]); ends.append(ribbon([[a + (c - a) * k + [0, 0, w] for k in np.linspace(0, 1, 9)] for w in np.linspace(-0.0205, 0.0205, 5)], 0.0025))
    out['strap'] = joined([out['strap'], *ends]); return out


def lid(vented):
    """A road rider's helmet full of slots, or a plain round one, each with dark glasses and straps."""
    b = Block((-0.125, -0.085, -0.075), (0.125, 0.265, 0.180), 0.0019); x, y, z = b.x, b.y, b.z
    shell = lambda o: smax(egg(b, (0, 0.080, 0.036), (0.106 if vented else 0.112, 0.142, 0.118), o), egg(b, (0, 0.150, 0.030), (0.088, 0.095 if vented else 0.078, 0.080), o), 0.03); own = shell(0)
    rim = z - 0.036 + 0.060 * smooth(0.03, 0.15, y) - (0.018 * smooth(0.17, 0.24, y) if vented else 0); thick = 0.024 if vented else 0.014; holes = -np.ones_like(own)
    if vented:
        # Slots that run back over the crown, wide in front and closing towards the tail, and two rows down each side.
        rows = [slab((np.abs(x) - c * (1 - 9 * (y - 0.07) ** 2), y - at, 0 * x), (w * (1 - 1.6 * np.clip(y - 0.07, 0, 1)), long, 1), 0.007) for c, w, at, long in ((0.0, 0.0085, 0.000, 0.040), (0.0, 0.0085, 0.110, 0.050), (0.031, 0.0080, 0.018, 0.045), (0.031, 0.0080, 0.128, 0.046), (0.060, 0.0085, 0.030, 0.036), (0.060, 0.0085, 0.115, 0.036))]
        low = [np.minimum(slab(((y - at) + 0.7 * (z - 0.062), z - 0.062 + 0.25 * (y - 0.08)), (0.022, 0.0080), 0.006), np.abs(x) - 0.06) for at in (0.030, 0.090, 0.150)]; holes = np.maximum(np.minimum(most(rows), z - 0.075), most(low))
    out = dict(shell=solid(b, least([smin(own, -holes, 0.006), -shell(-0.010 if vented else -0.004), smin(rim, own + 0.03, 0.006)])), liner=solid(b, least([shell(-0.009 if vented else -0.004), -shell(-thick), rim - 0.002, 0.004 - holes if vented else 1 + 0 * x])))
    out['trim'] = solid(b, least([shell(0.0008), -shell(-thick), rim + 0.003, 0.0045 - rim]))
    ear = lambda s: [ribbon([[(s * x0, y0 + w, z0) for x0, y0, z0 in zip(np.interp(t, (0, 0.6, 1), (0.088, 0.078, 0.028)), np.interp(t, (0, 0.6, 1), (y1, 0.050, 0.000)), np.interp(t, (0, 0.6, 1), (0.03, -0.070, -0.126)))] for w in (-0.007, 0, 0.007)], 0.002) for y1 in (0.03, 0.105) for t in [np.linspace(0, 1, 14)]]; out['strings'] = joined(ear(1) + ear(-1) + [ribbon([[(q, -0.004 + w, -0.127 - 0.010 * (1 - (q / 0.03) ** 2)) for q in np.linspace(-0.030, 0.030, 9)] for w in (-0.008, 0, 0.008)], 0.003)]); glasses = cap()
    if not vented:
        # A sticker on its brow, 13 by 6.5 cm, on the shell's own front; smoothed over a wider piece, for a blur flattens what lies at an edge.
        s, h = np.meshgrid(np.linspace(-0.0823, 0.0823, 77), np.linspace(0.1243, 0.0247, 47)); i, k = ((s - b.low[0]) / b.d).round().astype(int), ((h - b.low[2]) / b.d).round().astype(int); front = own[k, :, i]; j = (front > 0).argmax(-1); f = lambda q: np.take_along_axis(front, q[..., None], -1)[..., 0]; far = b.low[1] + b.d * (j - f(j) / (f(j) - f(j - 1))); far = cv2.GaussianBlur(far.astype(np.float32), (0, 0), 2.5)
        out['badge'] = ribbon(np.stack([s, far - 0.0012, h], -1)[8:-8, 8:-8], 0.0006)
    return out | dict(lens=glasses['lens'], frame=glasses['frame'])


def cap():
    """A cap with a bent brim, and dark glasses, for those who only watch."""
    b = Block((-0.110, -0.170, -0.020), (0.110, 0.205, 0.165), 0.0022); x, y, z = b.x, b.y, b.z; dome = lambda o: egg(b, (0, 0.085, 0.036), (0.086, 0.107, 0.102), o); rim = z - 0.036 + 0.03 * np.clip(y - 0.03, 0, 1); seams = 0.0012 * np.exp(-(np.mod(np.arctan2(x, y - 0.085) / (np.pi / 3) + 0.5, 1) - 0.5) ** 2 / 0.0006)
    shell = least([dome(0.002) - seams, -dome(-0.0025), rim]); edge = 1 - np.sqrt((x / 0.082) ** 2 + ((y + 0.010) / 0.090) ** 2); brim = least([edge * 0.07, 0.0022 - np.abs(z - 0.045 + 3.2 * x ** 2 - 0.10 * (y + 0.01)), -dome(-0.003), 0.03 - y])
    g = Block((-0.085, -0.050, -0.035), (0.085, 0.100, 0.035), 0.0015); s = np.arctan2(g.x, 0.055 - g.y) * 0.078; r = np.hypot(g.x, g.y - 0.055); lens = np.minimum(slab((np.abs(s) - 0.033, g.z + 0.002), (0.029, 0.020), 0.014), 0.0016 - np.abs(r - 0.078)); arm = least([0.0028 - np.abs(g.z - 0.012), 0.0022 - np.abs(np.abs(g.x) - 0.076 - 0.02 * np.clip(g.y, 0, 1)), g.y - 0.012])
    return dict(shell=solid(b, shell), peak=solid(b, brim), lens=solid(g, lens), frame=solid(g, np.maximum(arm, least([0.0022 - np.abs(g.z - 0.010), 0.014 - np.abs(s), 0.0022 - np.abs(r - 0.078)]))))


def ball(at, size, n=20):
    a, c = np.meshgrid(np.linspace(0, 2 * np.pi, n + 1), np.linspace(0, np.pi, n // 2 + 1)); q = np.stack([np.sin(c) * np.cos(a), np.sin(c) * np.sin(a), np.cos(c)], -1).reshape(-1, 3); w = n + 1
    t = np.array([(i * w + j, (i + 1) * w + j, (i + 1) * w + j + 1, i * w + j, (i + 1) * w + j + 1, i * w + j + 1) for i in range(n // 2) for j in range(n)]).reshape(-1, 3); return dict(points=q * size + at, normals=unit(q / size), triangles=t, rest=q * size + at)


def joined(ds):
    at = np.cumsum([0] + [len(d['points']) for d in ds]); return {k: np.concatenate([d[k] + (at[i] if k == 'triangles' else 0) for i, d in enumerate(ds)]) for k in ('points', 'normals', 'triangles', 'rest')}


def footprint(x, y, side, out=0.0):
    """Above 0 inside a right foot's sole, or a left one's with `side` 1; 0.29 m long."""
    half = np.interp(y, (-0.156, -0.146, -0.140, -0.128, -0.110, -0.085, -0.04, 0.02, 0.08, 0.115, 0.132, 0.141, 0.145, 0.156), (-0.03, 0.002, 0.018, 0.031, 0.041, 0.047, 0.048, 0.038, 0.034, 0.033, 0.026, 0.016, 0.004, -0.03)); mid = side * np.interp(y, (-0.145, -0.06, 0.03, 0.14), (-0.010, 0.002, 0.004, 0.0)); return ((half + out - np.abs(x - mid)) * 0.9).astype(np.float32)


def boot(side, shin):
    """A motocross boot up the leg that `shin` (the ways of the shin bone, in the foot's own frame) has: shell, plates, sole, buckles."""
    b = Block((-0.095, -0.165, -0.004), (0.095, 0.190, 0.460), 0.0024); x, y, z = b.x, b.y, b.z; ankle = np.array([0, 0.055, 0.085]); up = unit(shin[2]) * np.sign(shin[2][2]); ahead = unit(-shin[1] - up * (-shin[1] @ up)); across = np.cross(up, -ahead)
    q = [x - ankle[0], y - ankle[1], z - ankle[2]]; u, v, w = (sum(c * float(d) for c, d in zip(q, way)) for way in (up, ahead, across)); h = np.clip(u, 0, 0.40)
    wide = 0.051 + 0.030 * smooth(0.02, 0.30, h); shaft = np.minimum((1 - np.sqrt((w / wide) ** 2 + ((v + 0.010 - 0.012 * smooth(0, 0.3, h)) / (wide + 0.012)) ** 2)) * wide, np.minimum(u + 0.02, 0.315 + 0.05 * np.clip(v, -0.2, 0.2) - u))
    toe = np.minimum(footprint(x, y, side), z - 0.004); low = smin(toe, 0.082 + 0.55 * np.clip(y + 0.030, 0, 1) - 0.18 * np.clip(-y - 0.06, 0, 1) - z - 5 * np.clip(np.abs(x) - 0.018, 0, 1) ** 2 * 3, 0.030); f = smax(low, shaft, 0.030)
    # Folds where it bends at the instep and behind the ankle.
    bend = smooth(0.05, 0.0, np.abs(u - 0.012)); f = f + 0.0022 * bend * np.cos(u * 2 * np.pi / 0.014) * smooth(-0.01, 0.02, np.abs(v)) + 0.0003 * b.noise(0.012, 2, 2); hollow = np.minimum(shaft - 0.006, u - 0.10); body = np.minimum(f, -hollow)
    plate = lambda region, rise: smin(np.minimum(f + rise, region), 0.02 + 0 * x, 0.001)
    shin_plate = plate(smin(smin(v - 0.012 - 0.02 * smooth(0.2, 0.05, u), u - 0.055, 0.012), 0.30 - u, 0.012), 0.0050); toecap = plate(np.minimum(-0.085 - y + 0.4 * np.abs(x), 0.060 - z), 0.0035); heel = plate(smin(y - 0.085, 0.075 - z, 0.01), 0.0035); calf = plate(smin(smin(-v - 0.030, u - 0.09, 0.01), 0.27 - u, 0.01), 0.0040); pivot = plate(0.024 - np.hypot(u - 0.012, v + 0.004), 0.0065)
    groove = 0.0022 * smooth(0.0025, 0.0005, np.abs(np.mod(u, 0.045) - 0.0225)); plates = most([shin_plate - groove * (u > 0.08), toecap, heel, calf, pivot])
    sole = smin(np.minimum(footprint(x, y, side, 0.006), 0.024 + 0.006 * smooth(0.03, 0.06, y) - z), z + 0.002, 0.003); tread = np.where((np.mod(y, 0.016) < 0.005) & ~((y > 0.0) & (y < 0.055)), z - 0.005, 1); sole = np.minimum(sole, np.minimum(tread, np.where((y > 0.0) & (y < 0.050), z - 0.010, 1)))
    straps, clips = [], []
    for at, lean in ((0.030, 0.55), (0.105, 0.05), (0.175, 0.0), (0.245, 0.0)):
        r = u - at - lean * (v - 0.03); straps.append(np.minimum(np.minimum(0.0115 - np.abs(r), f + 0.0078), np.maximum(v + 0.01, side * w + 0.02))); clips.append(np.minimum(slab((r, v - 0.026), (0.0145, 0.021), 0.004), np.minimum(f + 0.0135 - 0.002 * (np.abs(v - 0.026) < 0.010), side * w)))
    return dict(shell=solid(b, body), plates=solid(b, plates), sole=solid(b, sole), straps=solid(b, most(straps)), clips=solid(b, most(clips)))


def shoe(side, shin):
    """A flat shoe with laces and a sock in it: upper, cap, sole, laces, sock."""
    b = Block((-0.070, -0.165, -0.004), (0.070, 0.165, 0.200), 0.0016); x, y, z = b.x, b.y, b.z; up = unit(shin[2]) * np.sign(shin[2][2]); lean = np.clip(up[1] / up[2], -0.5, 0.5); ax, ay = x - 0.0, y - 0.062 - lean * (z - 0.075)
    top = np.interp(y, (-0.145, -0.115, -0.075, -0.03, 0.015, 0.06, 0.105, 0.14), (0.034, 0.050, 0.060, 0.080, 0.104, 0.100, 0.092, 0.086)); inside = footprint(x, y, side, -0.003)
    upper = smin(np.minimum(inside - 0.35 * np.clip(z - 0.045, 0, 1), z - 0.012), top - z - 9.0 * np.clip(np.abs(x) - 0.012, 0, 1) ** 2 * smooth(0.0, -0.05, y) - 4.0 * np.clip(np.abs(x) - 0.012, 0, 1) ** 2, 0.024)
    mouth = np.minimum((1 - np.sqrt((ax / 0.036) ** 2 + (ay / 0.046) ** 2)) * 0.036, z - 0.055); padded = 0.004 * smooth(0.03, 0.0, np.abs(z - top + 0.012)) * smooth(0.0, 0.04, y); wear = 0.0010 * smooth(0.045, 0.0, np.abs(y + 0.045)) * np.cos((y + 0.4 * np.abs(x)) * 2 * np.pi / 0.012) * smooth(0.03, 0.05, z)
    tongue = least([smin(0.021 - np.abs(x), np.minimum(0.020 - y, y + 0.055), 0.006), top + 0.0105 + 0.022 * smooth(-0.01, 0.015, y) - z - 5 * x ** 2, z - top + 0.010]); own = upper + padded + wear + 0.0002 * b.noise(0.008, 2, 2); throat = np.minimum(smin(0.0125 + 0.05 * np.clip(y + 0.05, 0, 0.1) - np.abs(x), np.minimum(0.03 - y, y + 0.060), 0.006), z - top + 0.012)
    seam = lambda d: 0.0016 * smooth(0.0022, 0.0006, np.abs(d)); body = np.minimum(np.minimum(own - seam(y + 0.082 - 0.5 * np.abs(x)) - seam(y - 0.085 + 0.4 * (z - 0.05)) - seam(np.abs(x) - 0.028 - 0.10 * (y + 0.06)) * (y < 0.03) * (y > -0.07), -mouth), -throat)
    laces = [np.minimum(0.0024 + 0 * x - np.sqrt((y - y0 - 0.25 * s * x) ** 2 + (z - np.interp(y0, (-0.05, 0.02), (0.078, 0.113)) + 5.5 * x ** 2) ** 2), 0.024 - np.abs(x)) for y0 in np.linspace(-0.048, 0.012, 6) for s in (1, -1)]
    knot = [0.0024 - np.sqrt((np.hypot(np.abs(x) - 0.017, y - 0.012) - 0.013) ** 2 + (z - 0.117 + 0.5 * np.abs(x)) ** 2)]
    base = smin(np.minimum(footprint(x, y, side, 0.004 + 0.004 * smooth(0.02, 0.0, z)), 0.026 - z + 0.010 * smooth(-0.11, -0.145, y)), z + 0.002, 0.004) - seam(z - 0.0085); base = np.minimum(base, np.where((np.mod(x, 0.010) < 0.004) | (np.mod(y, 0.010) < 0.004), z - 0.002, 1))
    sock = np.minimum((1 - np.sqrt((ax / (0.034 + 0.05 * np.clip(z - 0.10, 0, 1))) ** 2 + (ay / (0.043 + 0.05 * np.clip(z - 0.10, 0, 1))) ** 2)) * 0.034 + 0.0006 * np.cos(np.arctan2(ax, ay) * 40), np.minimum(z - 0.055, 0.19 - z))
    return dict(shell=solid(b, body), tongue=solid(b, tongue), sole=solid(b, base), laces=solid(b, most(laces + knot)), sock=solid(b, sock))


# --- Cloth laid out along limbs: pictures whose rows run down a limb and whose columns go round it, so that seams and prints lie where a tailor has them.
def around(rest, line, up=None):
    """Where points lie along the bent `line` in metres, and how far round it, 0 to 1 as seen from outside; 0.5 faces ahead, or up on an arm; or `up`, where given."""
    line = np.asarray(line, float); best = np.full(len(rest), 1e9); s = np.zeros(len(rest)); u = np.zeros(len(rest)); start = 0.0
    for k in range(len(line) - 1):
        d = line[k + 1] - line[k]; long = np.linalg.norm(d); d = d / long; t = (rest - line[k]) @ d; c = np.clip(t, 0 if k else -1, long if k < len(line) - 2 else long + 1); off = rest - line[k] - c[:, None] * d; far = np.linalg.norm(rest - line[k] - np.clip(t, 0, long)[:, None] * d, axis=1)
        ref = np.asarray(up, float) if up is not None else np.array([0, 0, 1.0]) if abs(d[0]) > 0.5 else np.array([0, -1.0, 0]); ref = unit(ref - d * (ref @ d)); mine = far < best; best[mine] = far[mine]; s[mine] = start + c[mine]; u[mine] = 0.5 - np.arctan2(off[mine] @ np.cross(d, ref), off[mine] @ ref) / (2 * np.pi); start += long
    return u, s


def laid(d, material, keep, uv):
    """The triangles of a part that `keep`, with each corner's (round, along) from `uv`; those over the seam at 0 are not torn."""
    t = d['triangles'][keep]; w = uv[t].copy(); cross = np.ptp(w[..., 0], 1) > 0.5; w[..., 0][cross] += w[..., 0][cross] < 0.5; key = np.concatenate([t.reshape(-1, 1), (w[..., 0].reshape(-1, 1) >= 1.0 - 1e-9) & np.repeat(cross, 3)[:, None]], 1)
    code = key[:, 0].astype(np.int64) * 2 + key[:, 1]; used, first, index = np.unique(code, return_index=True, return_inverse=True); i = used // 2
    return turned_(d['points'][i]), turned_(d['normals'][i]), w.reshape(-1, 2)[first], index.reshape(-1, 3), material


def faired(p, t, rounds, held=None):
    """Points evened out `rounds` times over their neighbours, but where `held`."""
    from scipy.sparse import csr_matrix, diags
    e = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]); e = np.concatenate([e, e[:, ::-1]]); m = csr_matrix((np.ones(len(e), np.float32), (e[:, 0], e[:, 1])), (len(p), len(p))); m = diags(1 / np.maximum(np.asarray(m.sum(1)).ravel(), 1)) @ m; q = p.astype(np.float32); w = 0.5 * (1 if held is None else 1 - held[:, None])
    for _ in range(rounds): q = q + w * (m @ q - q)
    return q


def facing(p, t):
    f = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]]); v = np.zeros_like(p, np.float64)
    for k in range(3): np.add.at(v, t[:, k], f)
    return unit(v + 1e-20).astype(np.float32)


def lumpy(p, size, seed):
    """Smooth noise of about unit height at points, its lumps `size` metres."""
    from scipy.ndimage import map_coordinates
    return map_coordinates(np.random.default_rng(seed).normal(size=(48, 48, 48)).astype(np.float32), (p / np.broadcast_to(size, 3)).T, order=1, mode='grid-wrap')


class Sheet:
    """A picture `wide` by `high` metres to paint on: u and v its metres across and down, `h` its heights in metres, `c` colours, `r` roughness."""
    def __init__(s, wide, high, n=2048, m=2048):
        s.size, s.n, s.m = (wide, high), n, m; s.v, s.u = np.mgrid[0:m, 0:n].astype(np.float32); s.u *= wide / n; s.v *= high / m; s.c = np.ones((m, n, 3), np.float32); s.h = np.zeros((m, n), np.float32); s.r = np.full((m, n), 0.8, np.float32); s.k = n / wide
    def noise(s, sizes, seed): return cv2.resize(lumps(512, sizes, seed), (s.n, s.m), interpolation=cv2.INTER_CUBIC)
    def paint(s, mask, colour): mask = np.clip(mask, 0, 1)[..., None]; s.c = s.c * (1 - mask) + np.float32(colour) * mask
    def within(s, d, soft=0.0004): return smooth(-soft, soft, d)
    def poly(s, points, colour):
        m = np.zeros((s.m, s.n), np.uint8); cv2.fillPoly(m, [np.int32([[a * s.k * 16, b * s.m / s.size[1] * 16] for a, b in points])], 255, cv2.LINE_AA, 4); s.paint(m / 255.0, colour)
    def words(s, what, at, size, colour, down=False, slant=0.2):
        """Letters `size` metres high from `at`; `down` for reading along the limb."""
        if down: turned = np.ascontiguousarray(np.rot90(s.c, 1)); text(turned, what, (at[1] * s.m / s.size[1], (s.size[0] - at[0]) * s.k), size * s.k, colour, slant); s.c = np.ascontiguousarray(np.rot90(turned, -1))
        else: text(s.c, what, (at[0] * s.k, at[1] * s.m / s.size[1]), size * s.k, colour, slant)
    def weave(s, thread, deep):
        """A knit with holes in it, `thread` metres to a stitch."""
        a, b = s.u * 2 * np.pi / thread, s.v * 2 * np.pi / thread; f = np.cos(a) * np.cos(b * 0.5) + np.cos(b) * 0.5; s.h += deep * f; s.c *= (0.90 + 0.10 * np.clip(f, -1, 1))[..., None]
    def seam(s, d, puckered=0.0004):
        """Two pieces sewn together where `d`, metres from the line, is 0: a groove, stitches on both sides, small folds across it."""
        run = s.v + s.u; s.h -= 0.0007 * np.exp(-(d / 0.0008) ** 2); s.h += puckered * np.exp(-(d / 0.010) ** 2) * s.noise([(4, 1)], 21); stitch = np.exp(-((np.abs(d) - 0.003) / 0.0005) ** 2) * (np.mod(run, 0.0035) < 0.0024); s.h += 0.0002 * stitch; s.c *= (1 - 0.35 * np.exp(-(d / 0.0008) ** 2))[..., None]; s.c *= (1 + 0.25 * stitch)[..., None]
    def dust(s, much, tone=(0.24, 0.13, 0.065)):
        d = np.clip(much * (0.8 + 0.5 * s.noise([(60, 0.5), (2, 0.6)], 23)), 0, 0.85); s.paint(d, tone); s.r = s.r * (1 - 0.3 * d) + 0.3 * d
    def done(s, metal=0.0):
        gx = np.gradient(s.h, axis=1) * s.k; gy = np.gradient(s.h, axis=0) * s.m / s.size[1]; n = unit(np.stack([-gx, gy, np.ones_like(gx)], -1)); mr = np.zeros((s.m, s.n, 3), np.uint8); mr[..., 1] = np.clip(s.r, 0.04, 1) * 255; mr[..., 2] = metal * 255
        return {'color': glb.png(glb.srgb(s.c)), 'normal': glb.png((n * 127.5 + 128).astype(np.uint8)), 'rough': glb.png(cv2.resize(mr, (1024, 1024), interpolation=cv2.INTER_AREA))}


def camo(s, tones, seed=7):
    a, b = s.noise([(16, 1), (6, 0.5)], seed), s.noise([(11, 1), (5, 0.5)], seed + 1); s.c[:] = tones[0]; s.paint(s.within(a - 0.3, 0.02), tones[1]); s.paint(s.within(b - 0.75, 0.02), tones[2])


SLEEVE, LEG, TRUNK = (0.44, 0.80), (0.62, 1.05), (1.07, 0.80)  # metres round and along that the pictures cover


def sleeve(design, base, second, third, words=None, his=False):
    """`words` run down the arm, for others to read; with `his` up it, for him who wears it."""
    s = Sheet(*SLEEVE, 4096, 4096); s.c[:] = base; mid = SLEEVE[0] / 2; off = np.abs(s.u - mid)
    if design == 'camo': camo(s, (base, second, third))
    if design == 'race':
        # Lettering down the outside between lines, the inner side in the second colour, a cuff of it too.
        s.paint(s.within(off - 0.115 - 0.02 * np.sin(s.v * 9)), second); s.paint(s.within(0.0025 - np.abs(off - 0.104 - 0.02 * np.sin(s.v * 9))), third); s.paint(s.within(0.0012 - np.abs(np.mod(off, 0.012) - 0.006)) * (off > 0.05) * (off < 0.092), np.float32(base) * 0.45); s.paint(s.within(s.v - 0.715), second)
    if design == 'bands': s.paint(s.within(0.045 - np.abs(s.v - 0.33)), second); s.paint(s.within(0.005 - np.abs(np.abs(s.v - 0.33) - 0.055)), third)
    if words: s.words(words, (mid + 0.017, 0.12 if his else 0.30), 0.045, third if design != 'race' else second, down=True)
    if his: s.c = np.ascontiguousarray(s.c[::-1, ::-1])
    s.weave(0.0013, 0.00006); s.h += 0.0009 * s.noise([(10, 1), (4, 0.4)], 3) + 0.0022 * s.noise([(30, 1)], 4); s.seam(s.u - 0.004); s.seam(s.v - 0.722, 0.0006); s.h += 0.0006 * s.within(s.v - 0.722) * np.cos(s.u * 2 * np.pi / 0.0022); s.c *= (1 + 0.06 * s.noise([(40, 1), (9, 0.4)], 5))[..., None]; s.r[:] = 0.88; return s


def leg(design, base, second, third, pad=None):
    """Front in the middle, his outer side to the right of it; hip at the top."""
    s = Sheet(*LEG, 2048, 2048); s.c[:] = base; x = s.u - LEG[0] / 2; knee = 0.49
    if design == 'race':
        for k, (at, wide, colour) in enumerate(((0.075, 0.028, second), (0.042, 0.004, third), (0.112, 0.006, third), (-0.055, 0.020, second), (-0.085, 0.004, third))): s.paint(s.within(wide - np.abs(x - at - 0.05 * np.sin((s.v - 0.1) * 3.2))) * (s.v > 0.06), colour)
    if design in ('race', 'work'):
        # Ribbed stretch over the knee and behind it, a tougher panel inside the knee.
        ribs = s.within(np.minimum(0.055 - np.abs(s.v - (knee - 0.10)), 0.095 - np.abs(x)), 0.002); s.h += 0.0022 * ribs * np.abs(np.sin(s.v * np.pi / 0.011)); s.paint(ribs * 0.9, np.float32(second if design == 'race' else base) * 0.55); s.seam(np.abs(np.abs(s.v - (knee - 0.10)) - 0.057) + 1.0 * (np.abs(x) > 0.097)); inner = s.within(np.minimum(-x - 0.13, s.v - 0.25), 0.001); s.paint(0.8 * inner, (0.02, 0.018, 0.016)); s.r -= 0.12 * inner
    if design == 'jeans': s.c *= (0.75 + 0.55 * np.exp(-(x / 0.07) ** 2) * smooth(0.0, 0.15, s.v) * smooth(0.65, 0.45, s.v))[..., None]
    if pad is not None:
        # A hard cup strapped over the knee.
        d = 1 - np.sqrt((x / 0.062) ** 2 + ((s.v - knee - 0.01) / 0.095) ** 2); s.paint(s.within(d, 0.01), pad); s.h += 0.005 * smooth(0, 0.18, d); band = s.within(np.minimum(0.016 - np.abs(np.abs(s.v - knee - 0.01) - 0.062), -d), 0.002); s.paint(band, np.float32(pad) * 0.25); s.r -= 0.45 * s.within(d, 0.01)
    s.weave(0.0011, 0.00005); s.h += 0.0009 * s.noise([(9, 1), (4, 0.4)], 13) + 0.0022 * s.noise([(30, 1)], 14); s.seam(x - 0.155); s.seam(x + 0.14); s.c *= (1 + 0.07 * s.noise([(40, 1), (9, 0.4)], 15))[..., None]; s.r += 0.05; s.dust(0.02 + 0.16 * smooth(0.6, 1.0, s.v)); return s


def trunk(design, base, second, third, words=None, small=None):
    """The chest in the middle, the back at both edges, the neck at the top."""
    s = Sheet(*TRUNK, 4096, 4096); s.c[:] = base; x = s.u - TRUNK[0] / 2
    if design == 'camo': camo(s, (base, second, third), 17)
    if design == 'race': s.poly([(TRUNK[0] / 2 + a, b) for a, b in ((-0.30, 0.42), (0.30, 0.30), (0.30, 0.36), (-0.30, 0.50))], third); s.paint(s.within(s.v - 0.44 + 0.13 * (x + 0.30) / 0.6), second)
    if words: s.words(words, (TRUNK[0] / 2 - 0.090, 0.232), 0.042, (0.75, 0.75, 0.73) if design != 'race' else second); 
    if small: s.words(small, (TRUNK[0] / 2 - 0.085, 0.290), 0.024, third, slant=0.2)
    s.weave(0.0013, 0.00006); s.h += 0.0008 * s.noise([(6, 1), (2.5, 0.4)], 7) + 0.0020 * s.noise([(18, 1)], 8); s.seam(np.abs(x) - 0.255); s.seam(s.v - 0.095 - 0.35 * x ** 2); s.c *= (1 + 0.06 * s.noise([(24, 1), (6, 0.4)], 9))[..., None]; s.r[:] = 0.88; return s


def upper(d, joints, arms, body):
    """A shirt with its sleeves set in from the neck."""
    r, t = d['rest'], d['triangles']; m = r[t].mean(1); shoulder, elbow, wrist = joints[:3]; out = []; tall = shoulder[2] / 1.341; own = np.abs(m[:, 0]) < 0.075 + 0.36 * np.clip(1.44 * tall - m[:, 2], 0, 2)
    u = 0.5 + np.arctan2(r[:, 0] / 0.17, -(r[:, 1] - 0.0) / 0.12) / (2 * np.pi); out.append(laid(d, body, own, np.stack([u, (1.50 * tall - r[:, 2]) / TRUNK[1]], 1)))
    for s in (1, -1): a, b = around(r * [s, 1, 1], [(0.05, 0.0, shoulder[2] + 0.05), shoulder, elbow, wrist]); out.append(laid(d, arms, ~own & (m[:, 0] * s > 0), np.stack([a if s > 0 else 1 - a, b / SLEEVE[1]], 1)))
    return out[::-1]


def lower(d, joints, legs):
    r, t = d['rest'], d['triangles']; m = r[t].mean(1); hip, knee, ankle = joints[3:6]; out = []
    for s in (1, -1): a, b = around(r * [s, 1, 1], [hip + [0, 0, 0.12], hip, knee, ankle]); out.append(laid(d, legs, m[:, 0] * s >= 0, np.stack([a, b / LEG[1]], 1)))
    return out


def hand(d, skin, nail):
    """The same hand bare: lines where fingers bend, sinews, and nails."""
    p, t = d['points'].astype(np.float64), d['triangles']; finger, along, ang = d['joint'].T; own = finger < 4.5; h = np.zeros(len(p))
    for c in (1.0, 2.0): h -= own * 0.0005 * sum(np.exp(-((along - c - o) / 0.018) ** 2) for o in (-0.07, 0, 0.07)) * (np.cos(ang) > -0.2)
    h += 0.00025 * lumpy(d['rest'], (0.012, 0.004, 0.012), 3) * ~own + 0.0010 * np.exp(-(np.mod(d['place'][:, 1] / 0.021 + 0.5, 1) - 0.5) ** 2 / 0.012) * smooth(-0.075, -0.02, d['place'][:, 0]) * (d['place'][:, 2] > 0) * ~own
    m = smooth(0.0, 0.06, least([along - 2.42, 2.93 - along, 0.85 - np.abs(ang)])) * own; h += 0.0004 * m; p = p + d['normals'] * h[:, None]; q = {**d, 'points': p, 'normals': facing(p, t)}; k = m[t].mean(1) > 0.5; return [plain({**q, 'triangles': t[~k]}, skin, 0.12), plain({**q, 'triangles': t[k]}, nail, 0.12)]


def suited(d, joints, front, back):
    """A winged suit, its pictures laid on from ahead and from behind."""
    r, t = d['rest'], d['triangles']; f = np.cross(r[t[:, 1]] - r[t[:, 0]], r[t[:, 2]] - r[t[:, 0]]); ahead = f[:, 1] < 0
    uv = np.stack([r[:, 0] / SUIT[0] + 0.5, 1 - r[:, 2] / SUIT[1]], 1); return [(turned_(d['points']), turned_(d['normals']), uv, t[k], m) for k, m in ((ahead, front), (~ahead, back))]


SUIT = (1.30, 1.65)
def suit(j, base, second, third, words=None):
    """The picture of one side of it: `j` a body's joints at rest. Dark along the arms, dark seams from the neck to the feet, ribs sewn across the wings."""
    s = Sheet(*SUIT, 4096, 4096); x, z = np.abs(s.u - SUIT[0] / 2), SUIT[1] - s.v; shoulder, elbow, wrist, hip, knee, ankle = j[:6]
    def off(line):
        best = np.full(x.shape, 9.0, np.float32)
        for a, b in zip(line, line[1:]): a, b = np.array(a)[[0, -1]], np.array(b)[[0, -1]]; w = b - a; t = np.clip(((x - a[0]) * w[0] + (z - a[1]) * w[1]) / (w @ w), 0, 1); best = np.minimum(best, np.hypot(x - a[0] - t * w[0], z - a[1] - t * w[1]))
        return best
    s.c[:] = base; arm = off([shoulder + [0, 0, 0.02], elbow, wrist]); s.paint(s.within(0.055 - arm), third); s.paint(s.within(0.008 - arm), second); s.paint(s.within(0.030 - off([shoulder + [-0.03, 0, 0.03], shoulder + [0.02, 0, -0.03]])), second)
    side = [(0.065, 1.52), (0.070, 1.30), (0.075, 1.02), (0.155, 0.80), (0.135, 0.50)]; inner = off(side); s.paint(s.within(0.009 - inner), second); zip_ = off([(0.022, 1.12), (0.030, 0.90)]); s.paint(s.within(0.007 - zip_), second)
    s.weave(0.0009, 0.00003)
    for d in (inner - 0.013, arm - 0.012, arm - 0.056, x, zip_ - 0.010): s.seam(d, 0.0007)
    s.seam(np.where(x > 0.17, np.abs(np.mod(0.75 * x + 0.66 * z, 1 / 7) - 1 / 14), 1.0), 0.0010); s.seam(np.where((z < 0.80) & (x < 0.17), np.abs(np.mod(x, 1 / 18) - 1 / 36), 1.0), 0.0010)
    if words: s.words(words, (SUIT[0] / 2 - 0.105, SUIT[1] - 1.235), 0.050, (0.72, 0.72, 0.70))
    s.h += 0.0010 * s.noise([(14, 1), (5, 0.5)], 51); s.c *= (1 + 0.05 * s.noise([(40, 1), (9, 0.4)], 52))[..., None]; s.r[:] = 0.60; return s


def band(d, centre, axis, wide, off=0.004, thick=0.003, n=120):
    """Webbing drawn round a part of a body: about `centre` across `axis`, over the outermost of the cloth there."""
    axis = unit(np.array(axis, float)); a = unit(np.cross(axis, [0.3, 1, 0.2])); c = np.cross(axis, a); q = d['points'] - centre; s = q @ axis; near = (np.abs(s) < wide) & (np.linalg.norm(q - s[:, None] * axis, axis=1) < 0.26); g = np.arctan2(q[near] @ c, q[near] @ a); r = np.hypot(q[near] @ c, q[near] @ a); k = np.arange(n) * 2 * np.pi / n; far = np.array([r[np.abs((g - x + np.pi) % (2 * np.pi) - np.pi) < 0.12].max(initial=0) for x in k]); far = np.where(far > 0, far, np.median(far)); w = np.exp(-(np.arange(-6, 7) / 3.0) ** 2); far = np.convolve(np.concatenate([far[-6:], far, far[:6]]), w / w.sum(), 'valid') + off; k = np.append(k, 0); far = np.append(far, far[0])
    return ribbon([[centre + axis * z + (a * np.cos(x) + c * np.sin(x)) * f for x, f in zip(k, far)] for z in np.linspace(-wide / 2, wide / 2, 5)], thick)


def glove(d, back, palm, hard, side):
    """A glove over the hand rider.py closed: thicker than skin, creased where fingers bend, padded over the knuckles, strapped at the wrist."""
    p, t, place = d['points'].astype(np.float64), d['triangles'], d['place']; finger, along, ang = d['joint'].T; own = finger < 4.5; top = np.cos(ang) > np.where(finger < 0.5, -2, 0.0); up = np.where(own, np.cos(ang), np.clip(place[:, 2] / 0.012, -1, 1)); h = np.full(len(p), 0.0021)
    for c in (1.0, 2.0):
        k = along - c; h += own * np.exp(-(k / 0.24) ** 2) * (0.00055 * np.cos(k * 2 * np.pi / 0.17) - 0.0006 * np.exp(-(k / 0.05) ** 2) * (up < 0.2))
    h += 0.00045 * own * np.exp(-((np.abs(ang) - 1.75) / 0.10) ** 2); h += 0.00040 * lumpy(d['rest'], 0.0075, 1) + 0.00055 * lumpy(d['rest'], 0.016, 2) * ~own; h += 0.0008 * np.exp(-((place[:, 0] + 0.006) / 0.010) ** 2) * (up < 0)
    pads = smooth(0.0, 0.10, np.minimum(np.minimum(along - 0.24, 0.80 - along), 0.70 - np.abs(ang))) * own * (finger > 0.5); h += 0.0019 * pads * (1 - 0.25 * (np.mod(along * 8, 1) < 0.3))
    wrist = place[:, 0] + 0.088; cuff = smooth(0.001, -0.001, wrist) * smooth(-0.036, -0.034, wrist); h += 0.0016 * cuff + 0.0002 * cuff * np.sin(place[:, 0] * 2 * np.pi / 0.004); tab = smooth(0, 0.0015, np.minimum(np.minimum(0.012 - np.abs(wrist + 0.017), 0.018 - place[:, 1]), place[:, 1] + 0.05)) * (place[:, 2] > 0); h += 0.0016 * tab
    p = p + d['normals'] * h[:, None]; n = facing(p, t); part = {**d, 'points': p, 'normals': n}; f = lambda q: q[t].mean(1); rubber = (f(pads) > 0.5) | (f(tab) > 0.5); low = ~rubber & (f(up.astype(float)) < -0.15) & (f(place[:, 0]) > -0.088); uv = place[:, [1, 0]] * [side, 1] / 0.24 + 0.5
    return [laid(part, m, k, uv) for m, k in ((back, ~rubber & ~low), (palm, low), (hard, rubber))]


def glove_sheets(base, second, ink, bars=False):
    """Cloth for the back of the hand with our name on it, or with `bars` across it, and thin hide with its grip for the palm; 0.24 m across."""
    s = Sheet(0.24, 0.24, 1024, 1024); s.c[:] = base; s.paint(s.within(0.0046 - np.abs(np.mod(s.v + 0.10 * np.abs(s.u - 0.12), 0.0175) - 0.00875)) * (s.v < 0.165) * bars, ink); [s.words('BAGEL', (0.085, 0.105), 0.013, ink) for _ in range(not bars)]; s.paint((not bars) * s.within(0.0015 - np.abs(np.abs(s.u - 0.12) - 0.032 + 0.2 * (s.v - 0.09))) * (s.v < 0.115), second); s.weave(0.0012, 0.00005); s.h += 0.00012 * s.noise([(8, 1), (3, 0.6)], 31); s.c *= (1 + 0.08 * s.noise([(30, 1), (6, 0.5)], 32))[..., None]; s.r[:] = 0.8; s.dust(0.08)
    q = Sheet(0.24, 0.24, 1024, 1024); q.c[:] = second; q.h += 0.00010 * q.noise([(3, 1), (1.5, 0.7)], 33) + 0.0002 * q.noise([(16, 1)], 34); q.c *= (1 + 0.12 * q.noise([(30, 1), (4, 0.5)], 35))[..., None]; q.r[:] = 0.6; q.dust(0.12); return s.done(), q.done()


def shell_paint(base, second, third, words, number):
    """Both sides of a helmet, 0.42 m wide from 0.15 ahead of the eyes and 0.36 high from 0.20 over them: his left above, his right below."""
    n = 2048; k = n / 0.42; image = np.zeros((n, n, 3), np.float32) + np.float32(base); scuff = cv2.resize(SCUFF, (n, n))
    for i in (0, 1):
        half = image[i * n // 2:(i + 1) * n // 2]; X = lambda y: (0.15 + y) * k if i == 0 else n - (0.15 + y) * k; Y = lambda z: (0.20 - z) * (n / 2 / 0.36); P = lambda q: np.int32([[X(y), Y(z)] for y, z in q])
        cv2.fillPoly(half, [P([(-0.15, -0.055), (0.0, -0.075), (0.10, -0.045), (0.24, 0.045), (0.24, -0.02), (0.10, -0.16), (-0.15, -0.16)])], second, cv2.LINE_AA); cv2.fillPoly(half, [P([(-0.15, -0.045), (0.0, -0.064), (0.10, -0.032), (0.24, 0.062), (0.24, 0.050), (0.10, -0.042), (0.0, -0.073), (-0.15, -0.053)])], third, cv2.LINE_AA)
        cv2.fillPoly(half, [P([(0.02, 0.075), (0.12, 0.13), (0.25, 0.10), (0.25, 0.085), (0.12, 0.112)])], third, cv2.LINE_AA); cv2.fillPoly(half, [P([(0.05, 0.17), (0.16, 0.155), (0.25, 0.125), (0.25, 0.112), (0.15, 0.140), (0.05, 0.158)])], second, cv2.LINE_AA)
        big = cv2.resize(half, (n, int(n * 0.36 / 0.42))); q = k; text(big, words, (X(0.055) if i == 0 else X(0.165), (0.20 - 0.045) * q), 0.026 * q, third, 0.2); text(big, number, (X(0.03) if i == 0 else X(0.075), (0.20 + 0.085) * q), 0.028 * q, base, 0.2); half[:] = cv2.resize(big, (n, n // 2), interpolation=cv2.INTER_AREA)
    # Fine scratches, mostly sideways, and grime in patches.
    r = np.random.default_rng(3); marks = np.zeros((n, n), np.uint8)
    for _ in range(260): a = r.uniform(0, n, 2); b = a + r.normal(size=2) * [90, 25]; cv2.line(marks, tuple(int(q) for q in a), tuple(int(q) for q in b), int(r.uniform(40, 200)), 1, cv2.LINE_AA)
    marks = marks[..., None] / 255.0; image = image * (1 - 0.35 * marks) + 0.35 * marks * 0.35; image *= np.clip(1 + 0.05 * scuff, 0.7, 1.3)[..., None]; mr = np.zeros((1024, 1024, 3), np.uint8); mr[..., 1] = np.clip(0.26 + 0.05 * SCUFF + 0.25 * cv2.resize(marks, (1024, 1024)), 0.1, 0.8) * 255
    return {'color': glb.png(glb.srgb(image)), 'rough': glb.png(mr)}


def sticker(base, words):
    s = Sheet(0.13, 0.13, 1024, 1024); s.c[:] = base; s.words(words, (0.013, 0.076), 0.026, (0.62, 0.62, 0.60), slant=0.0); s.r[:] = 0.3; s.c *= (1 + 0.05 * s.noise([(30, 1), (4, 0.5)], 71))[..., None]; return s.done()


def strap_print(base, ink):
    s = Sheet(0.75, 0.05, 2048, 256); s.c[:] = base; s.paint(s.within(0.0012 - np.abs(np.abs(s.v - 0.025) - 0.0165)), ink)
    for k in range(5): s.words('BAGEL', (0.055 + 0.15 * k, 0.034), 0.018, ink)
    s.h += 0.00025 * np.abs(np.sin(s.v * np.pi / 0.0016)); s.r[:] = 0.75; s.c, s.h, s.r, s.m, s.size = np.tile(s.c, (8, 1, 1)), np.tile(s.h, (8, 1)), np.tile(s.r, (8, 1)), 2048, (0.75, 0.40); return s.done()  # pictures have to be square


def tinted(colour, rough=0.04, metal=1.0):
    """A lens's mirror, paler toward its lower edge, with a few smears."""
    s = Sheet(0.25, 0.10, 512, 512); s.c[:] = colour; s.c *= (0.7 + 0.6 * s.v / 0.10)[..., None]; s.r[:] = rough + 0.05 * np.clip(s.noise([(60, 1), (20, 0.4)], 41), 0, 1); m = s.done(metal); del m['normal']; return m


def face_sheet():
    """A man's face from the front, 0.32 m across about the point between his eyes: lips, brows, a day's beard, redder cheeks and nose."""
    s = Sheet(0.32, 0.32, 2048, 2048); x, z = s.u - 0.16, 0.16 - s.v; blob = lambda a, b, w, h: np.exp(-((np.abs(x) - a) / w) ** 2 - ((z - b) / h) ** 2); s.c[:] = (0.37, 0.205, 0.135); s.c *= (1 + 0.05 * s.noise([(30, 1), (8, 0.5)], 61) + 0.03 * s.noise([(2, 1)], 62))[..., None]
    s.paint(0.40 * np.clip(blob(0.045, -0.045, 0.022, 0.020) + blob(0, -0.040, 0.014, 0.014) + 0.5 * blob(0.09, -0.02, 0.02, 0.04), 0, 1), (0.42, 0.13, 0.085)); s.paint(0.35 * blob(0.032, -0.012, 0.022, 0.010), (0.22, 0.10, 0.08))
    beard = smooth(-0.036, -0.056, z + 0.55 * np.clip(np.abs(x) - 0.030, 0, 1) * -1) * smooth(-0.165, -0.115, z) * (1 - np.clip(1.6 * blob(0, -0.076, 0.028, 0.0085), 0, 1)); beard = beard * smooth(-0.150, -0.110, z) * smooth(0.075, 0.050, np.abs(x)); grain = np.clip(0.75 + 0.35 * np.random.default_rng(63).normal(size=(s.m, s.n)).astype(np.float32), 0, 1); s.paint(0.34 * beard * grain, (0.055, 0.036, 0.028)); s.h += 0.00018 * beard * grain
    s.paint(0.75 * smooth(0.25, 0.7, blob(0, -0.076, 0.030, 0.0088)), (0.36, 0.115, 0.095)); s.paint(0.7 * np.exp(-((z + 0.0755) / 0.0010) ** 2) * (np.abs(x) < 0.026), (0.07, 0.02, 0.017)); hairs = np.clip(0.8 + 0.3 * np.random.default_rng(64).normal(size=(s.m, s.n)).astype(np.float32), 0, 1); s.paint(0.75 * smooth(0.3, 0.8, np.exp(-((np.abs(x) - 0.032) / 0.021) ** 4 - ((z - 0.017 - 0.004 * np.cos((np.abs(x) - 0.036) * 60)) / 0.0048) ** 2)) * hairs, (0.022, 0.014, 0.010))
    s.h += 0.00006 * s.noise([(2, 1), (4, 0.6)], 65); s.r[:] = 0.52 - 0.08 * blob(0, 0.0, 0.03, 0.09) + 0.12 * beard; return s.done()


class Look:
    """The things an outfit is made of, each drawn once however many wear it."""
    face = face_sheet(); hair = made((0.020, 0.014, 0.010), 'hide', 0.7); skin = made((0.36, 0.20, 0.13), 'hide', 0.5); nail = made((0.42, 0.24, 0.19), 'hard', 0.32); rubber = made((0.022, 0.022, 0.023), 'hide', 0.62); trim = made((0.016, 0.016, 0.017), 'hard', 0.55); foam = made((0.030, 0.030, 0.032), 'hide', 0.98); liner = made((0.028, 0.028, 0.031), 'cloth', 0.95); steel = made((0.5, 0.5, 0.5), 'hard', 0.3, 1.0); tube = made((0.020, 0.021, 0.024), 'cloth', 0.9); gum = made((0.20, 0.10, 0.045), 'hide', 0.75); pale = made((0.50, 0.49, 0.46), 'hide', 0.7)


def plain(d, material, tile=0.06, move=lambda p: p, spin=lambda n: n):
    from dress import part
    return part(d, material, tile, move=move, spin=spin)


def person(name):
    """What the engine's person tool made from NAME.zig (person.gltf and person.bin in the gear folder's NAME), its parts by their materials, stood as all here."""
    g = json.load(open(f'{GEAR}/{name}/person.gltf')); raw = open(f'{GEAR}/{name}/person.bin', 'rb').read(); found = {}
    def read(i):
        a = g['accessors'][i]; v = g['bufferViews'][a['bufferView']]; n = {'SCALAR': 1, 'VEC3': 3}[a['type']]
        return np.frombuffer(raw, {5126: np.float32, 5125: np.uint32, 5123: np.uint16}[a['componentType']], a['count'] * n, v.get('byteOffset', 0) + a.get('byteOffset', 0)).reshape(-1, n)
    for p in (p for m in g['meshes'] for p in m['primitives']):
        used, t = np.unique(read(p['indices']), return_inverse=True); v, n = (read(p['attributes'][k])[used].astype(float)[:, [0, 2, 1]] * [1, -1, 1] for k in ('POSITION', 'NORMAL')); found[g['materials'][p['material']]['name']] = dict(points=v, rest=v, normals=n, triangles=t.reshape(-1, 3))
    return found


def race_glove(base, band, third, ink):
    """The back of a glove in `base`, over knuckles and fingers `band` with stripes along them, a badge where they meet, dark piping down the back, a tab at the wrist; its palm; 0.24 m across, fingers up."""
    s = Sheet(0.24, 0.24, 2048, 2048); s.c[:] = base; x = s.u - 0.12; edge = 0.142 - 18 * x ** 2 - 0.15 * x; over = s.within(edge - s.v); s.paint(over, band)
    for at, wide, colour in ((-0.034, 0.0035, base), (-0.020, 0.0035, third), (-0.006, 0.0035, base), (0.010, 0.0035, third), (0.024, 0.0035, base), (0.037, 0.003, third)): s.paint(over * s.within(wide - np.abs(x - at - 0.12 * (s.v - 0.09))), colour)
    far = np.hypot(x + 0.004, s.v - 0.142); s.paint(s.within(0.0200 - far), ink); s.paint(s.within(0.0188 - far), band); s.paint(s.within(0.0007 - np.abs(far - 0.0162)), ink); s.words('61', (0.1040, 0.1500), 0.016, ink, slant=0.0); s.h += 0.0008 * s.within(0.0200 - far, 0.001)
    piping = s.within(0.0016 - np.abs(np.abs(x + 0.004) - 0.030 - 0.10 * (s.v - 0.17))) * (1 - over); s.paint(piping, ink); s.h += 0.0006 * piping
    tab = s.within(slab((x + 0.030, s.v - 0.178), (0.006, 0.010), 0.002)); s.paint(tab, ink); s.h += 0.0012 * tab; s.seam(edge - s.v); s.weave(0.0012, 0.00005); s.h += 0.0004 * s.noise([(8, 1), (3, 0.6)], 31); s.c *= (1 + 0.08 * s.noise([(30, 1), (6, 0.5)], 32))[..., None]; s.r[:] = 0.8; s.dust(0.05)
    return s.done(), glove_sheets(base, base, ink)[1]


def arms(name, who, sleeves, back, palm):
    """The arms alone of `who` (person), as `worn` gives them with `limbs`: that tool sews and settles the cloth and closes the hands, these pictures print it. NAME_rest is the body between them down to his shoes, for a view that looks down on himself."""
    parts = person(who); bar = np.array([0, 1.035, -0.371]); grip, along = np.array([0.345, -0.312, 1.196]), unit(np.array([0.974, 0.228, 0])); ahead = np.array([0.228, -0.974, 0])
    trunk_ = parts['jacket']; trunk_ = {**trunk_, 'triangles': trunk_['triangles'][np.abs(trunk_['rest'][trunk_['triangles']].mean(1)[:, 0]) <= 0.17]}; dark = made((0.010, 0.010, 0.011), 'cloth', 0.85)
    glb.write(f'{OUT}/{name}_rest.glb', [plain(trunk_, dark), plain(parts['trousers'], dark), plain(parts['shoes'], made((0.020, 0.021, 0.024), 'hide', 0.6))])
    for end, s in (('left', 1), ('right', -1)):
        cloth, hand_ = parts['jacket'], parts['gloves']; r = cloth['rest'] * [s, 1, 1]; a, b = around(r, [(0.05, 0.10, 1.43), (0.19, 0.11, 1.37), (0.37, 0.05, 1.21), (0.343, -0.22, 1.206)], (-0.7, 0, 1))
        some = [laid(cloth, sleeves, r[cloth['triangles']].mean(1)[:, 0] > 0.17, np.stack([a if s > 0 else 1 - a, b / SLEEVE[1]], 1))]
        # Laid on from above, the fingers' ends drawn out ahead; what faces down is the palm.
        t = hand_['triangles']; q = hand_['rest'] * [s, 1, 1] - grip; own = q[t].mean(1)[:, 0] > -0.345; low = hand_['normals'][t].mean(1)[:, 2] < -0.45; reach = q @ ahead; reach = reach - 0.7 * np.minimum(q[:, 2], 0) * (reach > 0); uv = np.stack([0.5 + s * (q @ along) / 0.24, 0.5 - reach / 0.24], 1)
        some += [laid(hand_, m, own & k, uv) for m, k in ((back, ~low), (palm, low))]; glb.write(f'{OUT}/{name}_{end}.glb', [(q[0] - bar, *q[1:]) for q in some])


def shade(name, who, padded=0.05, tall=1.06):
    """The shadow of `who` (person) alone, for one whom the camera sits on: in armour, his clothes `padded` metres off him, `tall` times as high in his boots, with a helmet's round for a head."""
    parts = person(who); some = [{**d, 'points': (d['points'] + padded * (k in ('jacket', 'trousers')) * d['normals']) * [1, 1, tall]} for k, d in parts.items() if k in ('jacket', 'trousers', 'gloves', 'shoes', 'body')]
    glb.write(f'{OUT}/{name}.glb', [coarser(plain(d, Look.trim)) for d in some + [ball(np.array([0, 0.07, 1.62 * tall]), np.array([0.144, 0.178, 0.183]))]])


SMALLER = {}


def coarser(part, cell=0.009):
    """A part with its points gathered `cell` apart, seams kept, and small pictures, for one who is only seen from afar."""
    p, n, uv, t, m = part; key = np.concatenate([np.floor(p / cell), np.floor(uv * 24), n > 0], 1).astype(np.int64); _, first, index = np.unique(key, axis=0, return_index=True, return_inverse=True)
    t = index.reshape(-1)[t]; t = t[(t[:, 0] != t[:, 1]) & (t[:, 1] != t[:, 2]) & (t[:, 2] != t[:, 0])]
    if id(m) not in SMALLER: SMALLER[id(m)] = (m, {k: glb.png(cv2.resize(cv2.imdecode(np.frombuffer(v, np.uint8), 1)[..., ::-1], (512, 512), interpolation=cv2.INTER_AREA)) if isinstance(v, bytes) else v for k, v in m.items()})
    return p[first], n[first], uv[first], t, SMALLER[id(m)][1]


def worn(name, gear, legs, arms, body, gloves, feet, head=None, size=1.0, only=False, far=False, more=(), apart=False, limbs=False, padded=0.0):
    """One who rides: `legs`, `arms` and `body` pictures, `gloves` the back, palm and pads, `feet` what the feet are in, `head` its kind and paints; `size` of helmet
    and shoes; `only` the head; `apart` the head as a file of its own, NAME_head; `more` parts besides, for one without trousers and shirt all he wears;
    `limbs` his arms and his left foot with its shin alone, NAME_left and NAME_right about the line through a mountain bike's grips, NAME_foot about its ankle with the shin up and the toes ahead.
    `padded` metres that his clothes stand off him, over armour.
    Its materials, in this order: trousers, sleeves, shirt, glove, palm, pads, then feet and, if there is a head, tube, skin and helmet."""
    j = gear['bone_rest']['points']
    parts = lower(gear['trousers'], j, legs) + upper(gear['top'], j, arms, body) if 'top' in gear else []; parts = [(q[0] + padded * q[1], *q[1:]) for q in parts]
    for s in 'LR': parts += hand(gear[f'glove_{s}'], *gloves) if len(gloves) == 2 else glove(gear[f'glove_{s}'], *gloves, 1 if s == 'L' else -1)
    if 'legs' in gear: d = gear['legs']; parts.append(plain({**d, 'triangles': d['triangles'][d['rest'][d['triangles']].mean(1)[:, 2] < 0.60]}, Look.skin, 0.12))
    if 'arms' in gear:
        # What a sleeve hides would come through it.
        d = gear['arms']; way = j[1] - j[0]; bare = ((np.abs(d['rest'][:, 0])[:, None] * [1, 0, 0] + d['rest'] * [0, 1, 1] - j[0]) @ way / (way @ way))[d['triangles']].mean(1) > 0.5; parts.append(plain({**d, 'triangles': d['triangles'][bare]}, Look.skin, 0.12))
    def on(bone):
        o, m = bone[0], bone[1:]; return dict(move=lambda p: size * p @ m + o, spin=lambda n: n @ m)
    for s, side in (('L', 1), ('R', -1)):
        foot, shin = gear[f'bone_foot_{s}']['points'], gear[f'bone_shin_{s}']['points']; up = unit((j[4] - j[5]) * [side, 1, 1]) @ shin[1:]; frame = np.stack([shin[1], shin[2], up]) @ foot[1:].T; kind, paints = feet; own = (boot if kind == 'boot' else shoe)(side, frame); parts += [plain(own[k], m, 0.08, **on(foot)) for k, m in paints.items()]
    was = len(parts)
    if head:
        kind, paint, peak, frame, strap, lens = head; free = kind in ('cap', 'road', 'round'); d = gear['head']; eyes = j[6]; r = d['rest'] - eyes; o, m = gear['bone_head']['points'][0], gear['bone_head']['points'][1:]; t = d['triangles']; low = (r[t].mean(1)[:, 2] < -0.012 - 0.25 * np.clip(r[t].mean(1)[:, 1], 0, 0.06)) | (kind == 'full'); low = low & (not free); hair = (r[t].mean(1)[:, 1] > 0.045) & (r[t].mean(1)[:, 2] > -0.055 + 0.5 * np.clip(0.10 - r[t].mean(1)[:, 1], 0, 1))
        p = faired(d['points'], t, 400, smooth(-0.030, -0.012, r[:, 2] - 0.25 * np.clip(r[:, 1], 0, 0.06)) if kind != 'full' else None); p = p + facing(p, t) * (0.0045 + 0.0014 * lumpy(d['rest'], (0.05, 0.05, 0.010), 5) * smooth(-0.05, -0.09, r[:, 2]))[:, None]; tube = {**d, 'points': p, 'normals': facing(p, t), 'triangles': t[low]}
        if not free: parts.append(plain(tube, Look.tube))
        lid = LIDS[kind]; go = on(gear['bone_head']['points'])
        if kind != 'full': seen = {**d, 'triangles': t[~low & ~hair]}; parts += [(turned_(d['points']), turned_(d['normals']), np.stack([0.5 + r[:, 0] / 0.32, 0.5 - r[:, 2] / 0.32], 1), seen['triangles'], Look.face), plain({**d, 'triangles': t[~low & hair]}, Look.hair, 0.12)]
        s = lid['shell']; q = s['rest']; right = s['normals'][:, 0] < 0; parts.append((turned_(go['move'](q)), turned_(go['spin'](s['normals'])), np.stack([np.where(right, 0.42 - 0.15 - q[:, 1], 0.15 + q[:, 1]) / 0.42, (0.20 - q[:, 2]) / 0.72 + 0.5 * right], 1), s['triangles'], paint))
        if 'badge' in lid: q = lid['badge']; parts.append((turned_(go['move'](q['points'])), turned_(go['spin'](q['normals'])), np.stack([0.5 + q['rest'][:, 0] / 0.13, 0.5 - (q['rest'][:, 2] - 0.0745) / 0.13], 1), q['triangles'], peak))
        parts += ([plain(lid['peak'], peak, 0.5, **go)] if 'peak' in lid else []) + [plain(lid['lens'], lens, 0.25, **go), plain(lid['frame'], frame, 0.3, **go)] + [plain(lid[k], m, 0.06, **go) for k, m in dict(foam=Look.foam, liner=Look.liner, trim=Look.trim, bolts=Look.steel, strings=Look.trim).items() if k in lid]
        if strap: s = lid['strap']; q = s['rest']; u = 0.5 - np.arctan2(q[:, 0], q[:, 1] - 0.08) / (2 * np.pi); band = {**s, 'points': go['move'](s['points']), 'normals': go['spin'](s['normals'])}; parts.append(laid(band, strap, np.ones(len(s['triangles']), bool), np.stack([u, (0.5 - (q[:, 2] - 0.001 - 0.10 * np.clip(q[:, 1], 0, 1)) / 0.05) / 8], 1)))
    if limbs:
        foot, shin = gear['bone_foot_L']['points'], gear['bone_shin_L']['points']; y = turned_(unit((j[4] - j[5]) @ shin[1:])[None])[0]; z = -turned_(np.array([[0, -1.0, 0]]) @ foot[1:])[0]; z = unit(z - y * (y @ z)); m = np.stack([np.cross(y, z), y, z], 1); o = turned_(foot[:1])[0]; long = np.linalg.norm(j[4] - j[5]); bar = np.array([0, 1.035, -0.371]); c = lambda q: q[0][q[3]].mean(1); high = lambda q: (c(q) - o) @ y
        def kept(want, move=lambda v: v, spin=lambda n: n): return [(move(q[0]), spin(q[1]), q[2], q[3][k], q[4]) for q in parts for k in [want(q)] if k.any()]
        arm = lambda s: lambda q: (c(q)[:, 0] * s > 0.10) & (c(q)[:, 1] > 0.80) & (np.linalg.norm((c(q) - bar) * [0, 1, 1], axis=1) < 0.70)
        for end, some in (('left', kept(arm(-1), lambda v: v - bar)), ('right', kept(arm(1), lambda v: v - bar)), ('foot', kept(lambda q: (c(q)[:, 0] < 0) & (high(q) < long * 1.05) & (np.linalg.norm(np.cross(c(q) - o, y), axis=1) < 0.30), lambda v: (v - o) @ m, lambda n: n @ m))): glb.write(f'{OUT}/{name}_{end}.glb', some); print(name, end, sum(len(q[3]) for q in some), 'triangles')
        return
    files = [(name + '_head', parts[was:]), (name, parts[:was] + list(more))] if apart else [(name, parts[was:] if only else parts + list(more))]
    for name, parts in files:
        if far: parts = [coarser(q) for q in parts]
        order = list(dict.fromkeys(id(q[4]) for q in parts)); glb.write(f'{OUT}/{name}.glb', parts); print(name, sum(len(q[3]) for q in parts), 'triangles', {k: order.index(id(m)) for k, m in dict(skin=Look.skin, face=Look.face).items() if id(m) in order})


if __name__ == '__main__':
    ONLY = sys.argv[3:]
    if ONLY == ['lids']:
        for kind in ('full', 'open'): h = helmet(kind); np.savez(f'{GEAR}/lid_{kind}.npz', **{f'{p}.{k}': v for p, d in h.items() for k, v in d.items()})
        sys.exit()
    LIDS = {'cap': cap(), 'road': lid(True), 'round': lid(False)} | {k: helmet(k) for k in ('full', 'open')}; white, ink, coal, navy, orange = (0.60, 0.60, 0.58), (0.010, 0.010, 0.011), (0.020, 0.021, 0.024), (0.012, 0.030, 0.13), (0.60, 0.14, 0.012); red, teal = (0.30, 0.012, 0.010), (0.012, 0.20, 0.19)
    gold, blue, smoke = tinted((0.75, 0.40, 0.07)), tinted((0.10, 0.22, 0.55)), tinted((0.10, 0.10, 0.12), metal=0.6); hard = lambda c, r=0.28: made(c, 'hard', r)
    boots = lambda shell, plate, strap: ('boot', dict(shell=made(shell, 'hide', 0.55), plates=made(plate, 'hard', 0.35), sole=Look.rubber, straps=made(strap, 'hard', 0.45), clips=Look.steel)); shoes = lambda shell, sole, lace: ('shoe', dict(shell=made(shell, 'hide', 0.75), tongue=made(np.float32(shell) * 0.7, 'cloth', 0.85), sole=sole, laces=made(lace, 'cloth', 0.9), sock=made(coal, 'cloth', 0.9)))
    gloves = lambda base, second, mark, pad: (*glove_sheets(base, second, mark), hard(pad, 0.5)); wants = lambda *names: not ONLY or any(n in ONLY for n in names); G = lambda n: load(n)
    if wants('night_seat', 'night_leap', 'night_first'):
        looks = (leg('work', ink, (0.05, 0.05, 0.055), (0.2, 0.2, 0.2)).done(), sleeve('camo', (0.012, 0.012, 0.014), (0.13, 0.135, 0.145), (0.040, 0.042, 0.047)).done(), trunk('camo', (0.012, 0.012, 0.014), (0.13, 0.135, 0.145), (0.040, 0.042, 0.047), 'BAGEL', 'HIGH AIR').done(), gloves(red, (0.05, 0.05, 0.052), white, ink), boots(coal, (0.05, 0.05, 0.053), (0.10, 0.10, 0.10)))
        lid = lambda kind: (kind, shell_paint(coal, (0.055, 0.058, 0.065), teal, 'BAGEL', '61'), hard(coal), hard(ink, 0.4), strap_print(ink, teal), gold)
        worn('night_seat', G('moto_sat'), *looks, lid('open'), apart=True); worn('night_leap', G('moto_up'), *looks, lid('full')); worn('night_first', G('moto_back'), *looks); worn('night_head', G('moto_back'), *looks, lid('full'), only=True)
    if wants('night_shade'): shade('night_shade', 'racer')
    # His arms as he sees them himself: NAME_left and NAME_right.
    if wants('night_arms'):
        jersey = sleeve('plain', ink, ink, white); jersey.c = np.ascontiguousarray(jersey.c[::-1, ::-1]); mid = SLEEVE[0] / 2; [jersey.words(w, (mid + x, at), size, colour, down=True) for w, x, at, size, colour in (('BAGEL', 0.014, 0.196, 0.0185, white), ('high air', -0.012, 0.150, 0.008, teal))]; jersey.c = np.ascontiguousarray(jersey.c[::-1, ::-1])
        arms('night_arms', 'racer', jersey.done(), *race_glove((0.125, 0.002, 0.012), white, (0.012, 0.030, 0.17), ink))
    if wants('blue_leap', 'blue_ride'):
        looks = (leg('race', (0.045, 0.05, 0.065), (0.012, 0.055, 0.30), white).done(), sleeve('race', (0.33, 0.34, 0.35), (0.012, 0.055, 0.30), white, 'BAGEL').done(), trunk('race', (0.33, 0.34, 0.35), (0.012, 0.055, 0.30), white, 'BAGEL').done(), gloves((0.45, 0.45, 0.44), coal, (0.012, 0.055, 0.30), ink))
        lid = ('full', shell_paint(white, (0.02, 0.22, 0.10), (0.012, 0.055, 0.30), 'BAGEL', '25'), hard(white), hard(ink, 0.4), strap_print(ink, white), blue); worn('blue_leap', G('moto_up'), *looks, boots((0.42, 0.42, 0.41), (0.50, 0.50, 0.48), (0.012, 0.055, 0.30)), lid); worn('blue_ride', G('cycle_up'), *looks, shoes(coal, Look.pale, white), lid)
    if wants('sand_ride'): worn('sand_ride', G('cycle_tee'), leg('jeans', (0.045, 0.050, 0.060), ink, ink).done(), sleeve('plain', (0.62, 0.62, 0.60), white, white).done(), trunk('plain', (0.62, 0.62, 0.60), white, white).done(), gloves(coal, (0.05, 0.05, 0.05), white, ink), shoes(coal, Look.gum, white), ('open', shell_paint(coal, ink, (0.10, 0.10, 0.11), 'BAGEL', ''), hard(coal), hard(ink, 0.4), strap_print(ink, orange), gold), apart=True)
    if wants('child_ride'): worn('child_ride', G('child'), leg('jeans', (0.04, 0.05, 0.08), ink, ink).done(), sleeve('plain', ink, ink, ink).done(), trunk('plain', (0.62, 0.33, 0.02), ink, ink, 'BAGEL').done(), gloves(coal, (0.05, 0.05, 0.05), white, ink), shoes(red, Look.pale, white), ('open', shell_paint((0.60, 0.44, 0.27), (0.40, 0.10, 0.02), ink, '', ''), hard((0.45, 0.12, 0.02)), hard(ink, 0.4), strap_print(ink, white), smoke), size=0.86, apart=True)
    if wants('ochre_first'): worn('ochre_first', G('cycle_back'), leg('race', (0.42, 0.10, 0.012), (0.10, 0.02, 0.01), (0.60, 0.42, 0.03), pad=white).done(), sleeve('race', white, navy, orange, 'BAGEL').done(), trunk('race', white, navy, orange, 'BAGEL').done(), gloves(white, navy, ink, navy), shoes(coal, Look.gum, white))
    if wants('red_first'): worn('red_first', G('cycle_back'), leg('work', ink, coal, white).done(), sleeve('bands', white, (0.55, 0.015, 0.012), (0.55, 0.015, 0.012)).done(), trunk('plain', white, red, red).done(), (*glove_sheets(ink, (0.03, 0.03, 0.03), (0.55, 0.50, 0.50), True), hard(ink, 0.5)), shoes((0.62, 0.17, 0.02), Look.gum, coal), limbs=True)
    if wants('tow_first'): worn('tow_first', G('sled_sat'), leg('work', (0.235, 0.225, 0.215), (0.17, 0.165, 0.16), coal).done(), sleeve('plain', (0.010, 0.085, 0.014), white, white).done(), trunk('plain', (0.010, 0.085, 0.014), white, white).done(), gloves(ink, (0.10, 0.10, 0.105), (0.30, 0.30, 0.30), ink), boots(coal, ink, ink))
    # The road, the air over it and the gap in the rock: glasses and round helmets.
    helm = lambda kind, base, second, third, words: (kind, shell_paint(base, second, third, words, ''), sticker(base, words) if kind == 'round' else None, hard(ink, 0.3), None, tinted((0.05, 0.05, 0.055), metal=0.5)); bare = (Look.skin, Look.nail)
    for name in ('road_ride', 'road_stand'):
        if wants(name): worn(name, G(name), leg('plain', (0.012, 0.035, 0.17), navy, white).done(), sleeve('plain', (0.014, 0.045, 0.22), white, white).done(), trunk('plain', (0.014, 0.045, 0.22), white, (0.30, 0.31, 0.32), 'BAGEL').done(), bare, shoes((0.45, 0.45, 0.44), Look.rubber, white), helm('road', ink, coal, (0.16, 0.16, 0.17), ''), apart=True)
    for name in ('suit_fly', 'suit_stand'):
        if wants(name):
            g = G(name); sky, dark = (0.006, 0.16, 0.56), (0.010, 0.011, 0.014); j = g['bone_rest']['points']; cloth = suited(g['suit'], j, *(suit(j, sky, dark, (0.008, 0.30, 0.60), w).done() for w in ('BAGEL', None)))
            worn(name, g, None, None, None, gloves(ink, coal, white, ink), shoes(sky, Look.rubber, dark), helm('round', (0.008, 0.26, 0.20), ink, (0.008, 0.26, 0.20), 'BAGEL'), more=cloth, apart=name == 'suit_stand')
    if wants('hung'):
        g = G('hung'); s = Sheet(0.4, 0.4, 1024, 1024); s.c[:] = (0.012, 0.045, 0.26); s.paint(s.within(0.0018 - np.abs(np.mod(s.u, 0.02) - 0.010)), white); s.weave(0.0016, 0.0002); web = s.done(); more = []; mid = (g['bone_line_L']['points'][3] + g['bone_line_R']['points'][3]) / 2
        for k in 'LR': hip, knee = g[f'bone_line_{k}']['points'][3:5]; more.append(band(g['trousers'], hip * 0.72 + knee * 0.28, knee - hip + np.array([0, 0, 0.10 if k == 'L' else 0.10]), 0.060))
        more += [ribbon([[[np.interp(t, (0, 0.62, 1), (0.10, 0.075, 0.115)) * s + w, np.interp(t, (0, 0.3, 0.62, 0.9, 1), (-0.15, -0.20, -0.215 - 0.035 * (s > 0), -0.12, 0.0)), 1.08 + 0.42 * t] for t in np.linspace(0, 1, 40)] for w in np.linspace(-0.02, 0.02, 3)], 0.004) for s in (1, -1)]; waist = band(g['top'], mid + [0, 0, 0.13], (0, 0, 1), 0.075, 0.006); more.append(waist); front = mid + [0, -0.17, 0.0]; more += [ribbon([[front + [w, 0.02 - 0.03 * np.sin(np.pi * t), 0.20 - 0.30 * t] for t in np.linspace(0, 1, 16)] for w in np.linspace(-0.013, 0.013, 3)], 0.006), *(ball(front + [0, -0.012, z], (0.016, 0.006, 0.026)) for z in (0.02, 0.10))]
        worn('hung', g, leg('work', (0.030, 0.030, 0.033), coal, coal).done(), sleeve('plain', ink, ink, ink).done(), trunk('plain', ink, ink, (0.3, 0.3, 0.3), None, 'BAGEL').done(), bare, shoes(coal, Look.rubber, orange), helm('round', ink, ink, (0.45, 0.45, 0.43), 'BAGEL'), more=[plain(d, web if i < 6 else Look.steel, 0.1) for i, d in enumerate(more)])
    # Those who watch: two outfits for each way to stand.
    if wants('crowd'):
        bare = (Look.skin, Look.skin, Look.skin); tone = lambda c: (sleeve('plain', c, c, c).done(), trunk('plain', c, c, c).done())
        for k, (stand, cloth, denim, crown) in enumerate((('stand_down', (0.045, 0.05, 0.065), (0.05, 0.065, 0.11), ink), ('stand_hip', (0.50, 0.49, 0.46), (0.022, 0.022, 0.025), (0.28, 0.015, 0.012)), ('stand_up', (0.26, 0.014, 0.012), (0.045, 0.055, 0.09), (0.45, 0.45, 0.43)), ('stand_both', (0.03, 0.10, 0.11), (0.16, 0.12, 0.075), ink))): worn(f'watcher_{"abcd"[k]}', G(stand), leg('jeans', denim, ink, ink).done(), *tone(cloth), bare, shoes(coal if k % 2 else (0.4, 0.4, 0.39), Look.pale, white), ('cap', made(crown), made(crown), hard(ink, 0.3), None, smoke), far=True)
