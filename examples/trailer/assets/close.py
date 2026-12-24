"""blender -b --factory-startup -P close.py -- BODY_FOLDER OUT_FOLDER DECALS job...: what is half a metre before the lens, part by part with
its bolts, seams and wear: `steer`, all that turns with a motorbike's bars, and `bike`, the rest of it; `cycle` and `cycle_wheel`, the front of a mountain bike. For glb.py. Frames as in gear.py."""
import os
import sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
at_ = sys.argv.index('--'); JOBS = sys.argv[at_ + 4:]; ART = sys.argv[at_ + 3]; del sys.argv[at_ + 3:]
import baked as K
import bmesh
import bpy
import gear as G
from gear import blade, box, coil, loft, moto_bar, pipe, smooth, turned

K.SCRATCH = f'{ART}/scratch.png'
A, add, unit = np.array, K.add, K.unit


def lathe(profile, at, way, steps=32):
    """(radius, along) pairs turned about the line from `at` along `way`."""
    p, f = turned(profile, steps); w = unit(way); u = unit(np.cross(w, (0.31, 0.2, 0.93))); return p @ np.stack([u, np.cross(w, u), w]) + A(at, float), f


def line(points, n=60, rounds=10):
    """An even, rounded path through `points`."""
    q = A(points, float); d = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(q, axis=0), axis=1))]); t = np.linspace(0, d[-1], n); q = np.stack([np.interp(t, d, q[:, i]) for i in range(3)], 1)
    for _ in range(rounds): q[1:-1] = (q[:-2] + 2 * q[1:-1] + q[2:]) / 4
    return q


def bolt(at, way, r=0.004, high=0.004, socket=True):
    """A cap screw with its socket, or a hexagon's head on a washer."""
    if socket: return [lathe([(0, high * 0.35), (r * 0.52, high * 0.35), (r * 0.55, high), (r * 0.9, high), (r, high * 0.85), (r, 0), (0, 0)], at, way, 24)]
    return [lathe([(0, high), (r * 0.9, high), (r, high * 0.85), (r, 0), (0, 0)], A(at) + 0.0008 * unit(way), way, 6), lathe([(0, 0.0009), (r * 1.35, 0.0009), (r * 1.4, 0), (0, 0)], at, way, 24)]


def hose(path, r, n=140, k=14, ribs=0.0): p = line(path, n, 24); return pipe(p, r * (1 + ribs * (np.arange(len(p)) % 2)), k)


def rubbery(): return K.stuff('rubber', (0.022, 0.022, 0.023), 0, 0.62, dust=0.5, grain=(1500, 0.00005), scratch=0.15, wear=((0.07, 0.07, 0.068), 0, 0.75), worn=0.35)
def polish(): return K.stuff('polish', (0.74, 0.74, 0.75), 1, 0.16, dust=0.10, grain=(700, 0.000006), scratch=0.6, wear=((0.80, 0.80, 0.80), 1, 0.25), worn=0.3)
def casting(): return K.stuff('casting', (0.40, 0.395, 0.385), 1, 0.52, dust=0.30, grain=(1300, 0.00010), scratch=0.3, wear=((0.72, 0.72, 0.71), 1, 0.28), worn=0.55, speckle=0.15)
def black(): return K.stuff('black', (0.020, 0.020, 0.022), 0.0, 0.42, dust=0.35, grain=(1100, 0.00005), scratch=0.5, wear=((0.42, 0.42, 0.42), 1, 0.35), worn=0.6)
def mould(): return K.stuff('mould', (0.026, 0.026, 0.028), 0, 0.50, dust=0.35, grain=(1700, 0.00007), scratch=0.6, wear=((0.12, 0.12, 0.12), 0, 0.6), worn=0.45)
def steel(): return K.stuff('steel', (0.50, 0.49, 0.47), 1, 0.33, dust=0.25, grain=(900, 0.00002), scratch=0.4, wear=((0.7, 0.7, 0.7), 1, 0.25), worn=0.4)
def golden(): return K.stuff('golden', (0.60, 0.33, 0.085), 1, 0.24, dust=0.30, grain=(900, 0.000012), scratch=0.7, wear=((0.72, 0.66, 0.52), 1, 0.3), worn=0.3)


def side(s):
    """Places beside the bar on side `s`: `a` from its middle outwards, `f` ahead of it and `u` above, where what the hand works is turned down a little."""
    out = unit((s, 0.234, 0)); ahead = unit((s * 0.234, -1, 0)); t = np.radians(9); f_, u_ = ahead * np.cos(t) - A([0, 0, 1]) * np.sin(t), A([0, 0, 1]) * np.cos(t) + ahead * np.sin(t)
    turn = np.stack([out * s, f_, u_], 1) if s > 0 else np.stack([-out, f_, u_], 1)
    at = lambda a, f=0.0, u=0.0: moto_bar(s * a) + f * f_ + u * u_
    return at, turn, out, f_, u_


def hands():
    """Both ends of the bar: grips, throttle, levers and the cylinders they press."""
    for s in (1, -1):
        at, turn, out, f_, u_ = side(s); B = lambda a, f, u, size: box(at(a, f, u), size, turn); right = s < 0
        # The cylinder with its reservoir, melted into one with the ring that holds it to the bar.
        body = [pipe([at(0.176, 0.046), at(0.262, 0.046)], 0.0118, 28), pipe([at(0.166, 0.046), at(0.180, 0.046)], 0.0092, 28), lathe([(0.0111, -0.010), (0.0185, -0.010), (0.0185, 0.010), (0.0111, 0.010), (0.0111, -0.010)], at(0.238), out, 48), B(0.238, 0.024, 0, (0.020, 0.036, 0.021)), B(0.238, 0.004, 0.0185, (0.020, 0.018, 0.013)), B(0.238, 0.004, -0.0185, (0.020, 0.018, 0.013)),
                B(0.270, 0.050, 0.0098, (0.036, 0.026, 0.0052)), B(0.270, 0.050, -0.0098, (0.036, 0.026, 0.0052)), pipe([at(0.284, 0.053, 0.0126), at(0.284, 0.053, 0.0072)], 0.0118, 28), pipe([at(0.284, 0.053, -0.0126), at(0.284, 0.053, -0.0072)], 0.0118, 28)]
        if right: body += [B(0.205, 0.040, 0.026, (0.056, 0.034, 0.028)), B(0.205, 0.043, 0.012, (0.036, 0.022, 0.020)), B(0.205, 0.0582, 0.026, (0.030, 0.003, 0.014)), pipe([at(0.190, 0.046, -0.004), at(0.190, 0.046, -0.0145)], 0.006, 20)]
        else: body += [pipe([at(0.206, 0.040, 0.012), at(0.206, 0.040, 0.041)], 0.0215, 48), B(0.206, 0.043, 0.012, (0.034, 0.022, 0.018))]
        add(casting(), body, cast=0.0007, even=5, fewer=0.45)
        if right:
            add(casting(), [B(0.205, 0.040, 0.0437, (0.0595, 0.0375, 0.0055))], bevel=0.0014); add(rubbery(), [B(0.205, 0.040, 0.0402, (0.0585, 0.0365, 0.0016))])
            for e in (1, -1): add(steel(), bolt(at(0.205 + 0.0235 * e, 0.040, 0.0461), u_, 0.0036, 0.0011))
            add(steel(), [lathe([(0, 0.0012), (0.0052, 0.0012), (0.0066, 0.0020), (0.0074, 0.0012), (0.0074, -0.001), (0, -0.001)], at(0.192, 0.0572, 0.025), f_, 28)]); raised('BRAKE FLUID ONLY', at(0.205, 0.040, 0.04645), 0.0040, turn, casting()); raised('DOT 4', at(0.205, 0.0345, 0.04645), 0.0034, turn, casting())
        else:
            add(mould(), [lathe([(0, 0.0060), (0.0190, 0.0060), (0.0225, 0.0048), (0.0235, 0.0030), (0.0235, -0.0025), (0, -0.0025)], at(0.206, 0.040, 0.0425), u_, 48)] + [pipe([at(0.206, 0.040, 0.0425) + 0.0232 * (np.cos(q) * f_ + np.sin(q) * out) + z * u_ for z in (-0.002, 0.0035)], 0.0012, 6) for q in np.linspace(0, 2 * np.pi, 37)[:-1]], bevel=0.0004)
        # Ring's bolts, the pivot, the pushed end, the banjo and its hose's foot.
        for e in (1, -1): add(steel(), bolt(at(0.238, -0.0055, 0.0185 * e), -f_, 0.0040, 0.0045) + bolt(at(0.238, 0.0125, 0.0185 * e), f_, 0.0036, 0.003, False))
        add(steel(), bolt(at(0.284, 0.053, 0.0127), u_, 0.0062, 0.0036, False) + bolt(at(0.284, 0.053, -0.0127), -u_, 0.0052, 0.0044, False) + [pipe([at(0.284, 0.053, -0.0127), at(0.284, 0.053, -0.020)], 0.0028, 14)])
        add(steel(), bolt(at(0.165, 0.046), -out, 0.0070, 0.0065, False) + [lathe([(0, -0.0035), (0.0088, -0.0035), (0.0092, 0), (0.0088, 0.0035), (0, 0.0035)], at(0.1585, 0.046), out, 28), pipe([at(0.1585, 0.046, 0.004), at(0.150, 0.052, 0.020)], [0.0046, 0.0050], 16)])
        # The lever: a flat polished blade with a ball on its end, in a block with an adjuster.
        way = line([(0.284, 0.055, 0), (0.300, 0.0615, -0.001), (0.322, 0.0655, -0.003), (0.350, 0.066, -0.005), (0.380, 0.0645, -0.006), (0.405, 0.061, -0.006), (0.4215, 0.0565, -0.006)], 40, 6); t = np.linspace(0, 1, 40); reach = [at(*q) for q in way]; high = 0.0125 + 0.0030 * np.exp(-(t / 0.25) ** 2) - 0.0012 * t; thick = 0.0086 + 0.0030 * np.exp(-(t / 0.2) ** 2) + 0.0010 * np.sin(np.pi * t)
        add(polish(), [blade(reach, high, thick, 28), lathe([(0.0088 * np.sin(q) + 1e-5, -0.0088 * np.cos(q)) for q in np.linspace(0, np.pi, 24)], at(0.4265, 0.0550, -0.006), out, 32), pipe([at(0.284, 0.053, 0.0068), at(0.284, 0.053, -0.0068)], 0.0108, 32)], cast=0.0005, even=6, fewer=0.5)
        add(black(), [lathe([(0, -0.006), (0.0062, -0.006), (0.0068, -0.005), (0.0068, 0.005), (0.0062, 0.006), (0, 0.006)], at(0.292, 0.043, 0), out, 20)] + [pipe([at(0.286, 0.043) + 0.0066 * (np.cos(q) * f_ + np.sin(q) * u_), at(0.298, 0.043) + 0.0066 * (np.cos(q) * f_ + np.sin(q) * u_)], 0.0008, 6) for q in np.linspace(0, 6.283, 19)[:-1]], bevel=0.0003)
        # Its boot: soft folds over pivot and rod.
        k = np.linspace(0, 1, 46); fold = 0.0165 + 0.0045 * np.sin(np.pi * np.clip(k * 1.25, 0, 1)) + 0.0011 * np.sin(k * 2 * np.pi * 7) * (k > 0.12) - 0.007 * np.clip((k - 0.86) / 0.14, 0, 1) ** 2; add(rubbery(), [pipe([at(0.250 + 0.054 * q, 0.047 + 0.011 * q ** 2, -0.001) for q in k], fold, 40)], subdivide=1)
        grip(at, out, f_, u_, right)
        if right: throttle(at, turn, out, f_, u_)
        else:
            add(mould(), [lathe([(0.0112, -0.007), (0.0180, -0.007), (0.0180, 0.007), (0.0112, 0.007)], at(0.262), out, 40), B(0.262, -0.021, 0.006, (0.016, 0.020, 0.022))], bevel=0.0012); add(K.stuff('red', (0.42, 0.015, 0.012), 0, 0.4), [lathe([(0, 0.004), (0.0055, 0.004), (0.0065, 0.003), (0.0065, 0), (0, 0)], at(0.262, -0.031, 0.006), -f_, 28)])
            # A strap of webbing about the bar, wound twice.
            add(K.stuff('strap', (0.03, 0.03, 0.032), 0, 0.85, grain=(2500, 0.0002), dust=0.5), [pipe([at(0.180 + 0.0002 * i, 0.0145 * np.cos(q), 0.0145 * np.sin(q)) for i, q in enumerate(np.linspace(0, 12.6, 60))], 0.0032, 8)], subdivide=1)


def raised(words, at, high, turn, material):
    c = bpy.data.curves.new('t', 'FONT'); c.body = words; c.size = high; c.extrude = 0.00025; c.align_x = c.align_y = 'CENTER'; c.resolution_u = 3; o = bpy.data.objects.new('t', c); bpy.context.scene.collection.objects.link(o)
    m = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); p = A([v.co[:] for v in m.vertices]); f = [tuple(q.vertices) for q in m.polygons]; bpy.data.objects.remove(o)
    # Read from ahead of the bars.
    add(material, [(p @ np.stack([-turn[:, 0], -turn[:, 1], turn[:, 2]]) + at, f)], flat=True)


def grip(at, out, f_, u_, right):
    """Ribs below, waffles above, a soft flange, wire wound tight at either end."""
    a, q = np.meshgrid(np.linspace(0.291, 0.409, 300), np.linspace(0, 2 * np.pi, 97), indexing='ij'); r = np.full(a.shape, 0.0160); inside = smooth((a - 0.297) / 0.002) * smooth((0.403 - a) / 0.002); top = (np.cos(q) > -0.35); u, v = (a - 0.29) / 0.0042, q * 14 / np.pi
    waffle = smooth((np.abs(np.mod(u + v, 1) - 0.5) - 0.17) / 0.10) * smooth((np.abs(np.mod(u - v, 1) - 0.5) - 0.17) / 0.10); ribs = smooth((np.abs(np.mod((a - 0.29) / 0.0036, 1) - 0.5) - 0.2) / 0.12); r = r + 0.0011 * inside * np.where(top, waffle, ribs)
    centre = A([at(x) for x in a[:, 0]]); p = centre[:, None] + r[..., None] * (np.cos(q)[..., None] * u_ + np.sin(q)[..., None] * f_); tan = K.stuff('tan', (0.36, 0.31, 0.225) if right else (0.05, 0.05, 0.05), 0, 0.72, dust=0.16, grain=(1800, 0.00007), scratch=0.1); add(tan if right else rubbery(), [loft(p)])
    cream = K.stuff('cream', (0.56, 0.50, 0.37), 0, 0.66, dust=0.2, grain=(1500, 0.00005), scratch=0.1); add(cream if right else rubbery(), [lathe([(0.0125, -0.0035), (0.0262, -0.0035), (0.0275, -0.002), (0.0275, 0.001), (0.0262, 0.0028), (0.0195, 0.0042), (0.0168, 0.008), (0.0125, 0.008)], at(0.2865), out, 64)]); add(tan if right else rubbery(), [lathe([(0.0150, -0.002), (0.0180, -0.001), (0.0186, 0.003), (0.0172, 0.007), (0.012, 0.009), (0, 0.0095)], at(0.408), out, 48)])
    for x in (0.2965, 0.4045): add(steel(), [pipe([at(x + 0.0007 * k / 24) + 0.0163 * (np.cos(2 * np.pi * k / 24) * u_ + np.sin(2 * np.pi * k / 24) * f_) for k in range(60)], 0.00042, 6)])


def throttle(at, turn, out, f_, u_):
    B = lambda a, f, u, size: box(at(a, f, u), size, turn)
    add(black(), [lathe([(0.0112, -0.012), (0.0250, -0.012), (0.0262, -0.010), (0.0262, 0.009), (0.0250, 0.011), (0.0112, 0.011)], at(0.2705), out, 56), B(0.2705, -0.010, 0.022, (0.021, 0.024, 0.024)), B(0.2705, -0.022, -0.012, (0.018, 0.012, 0.014))], cast=0.0007, even=4, fewer=0.4)
    for e in (1, -1): add(steel(), bolt(at(0.2705, -0.018, 0.0235 * e), out * e, 0.0028, 0.0025))
    for k, e in enumerate((0.006, -0.006)):
        # Bent metal ends, a boot each, then the cable with its adjuster.
        w = line([at(0.2705 + e, -0.012, 0.030), at(0.2700 + e, -0.012, 0.046), at(0.260 + e, -0.010, 0.053 + 0.004 * k), at(0.238, -0.004, 0.054 + 0.005 * k)], 40, 10); add(steel(), [pipe(w, 0.0034, 16)]); add(rubbery(), [pipe(w[:18], np.linspace(0.0066, 0.0050, 18) + 0.0004 * (np.arange(18) % 3 == 0), 20)], subdivide=1)
        end = at(0.238, -0.004, 0.054 + 0.005 * k); on = [end, (-0.215, -0.022 - 0.004 * k, 0.238), (-0.180, -0.032 - 0.004 * k, 0.232 + 0.003 * k), (-0.130, -0.040, 0.212), (-0.085, -0.020, 0.150), (-0.055, 0.03, 0.05), (-0.05, 0.08, -0.10)]; w = line(on, 130, 24); add(mould(), [pipe(w, 0.0029, 12)])
        for j, n, r in ((14, 5, 0.0046), (27, 7, 0.0042)): d = w[j + n] - w[j]; add(steel(), [lathe([(0.003, 0), (r, 0.0006), (r, 0.40 * np.linalg.norm(d)), (r * 0.86, 0.43 * np.linalg.norm(d)), (r * 0.86, 0.97 * np.linalg.norm(d)), (0.003, np.linalg.norm(d))], w[j], d, 6 if k else 20)], bevel=0.0003)


PLATE = A([[(-0.140, -0.100, 0.126), (-0.090, -0.125, 0.133), (0.0, -0.140, 0.140), (0.085, -0.122, 0.146), (0.126, -0.098, 0.148)], [(-0.150, -0.118, 0.080), (-0.095, -0.152, 0.086), (0.0, -0.172, 0.092), (0.095, -0.150, 0.092), (0.146, -0.118, 0.088)], [(-0.148, -0.148, 0.010), (-0.092, -0.184, 0.014), (0.0, -0.204, 0.018), (0.092, -0.182, 0.014), (0.148, -0.148, 0.008)], [(-0.128, -0.180, -0.070), (-0.080, -0.212, -0.070), (0.0, -0.230, -0.068), (0.080, -0.212, -0.070), (0.128, -0.180, -0.070)], [(-0.098, -0.210, -0.140), (-0.060, -0.234, -0.142), (0.0, -0.246, -0.142), (0.060, -0.234, -0.142), (0.098, -0.210, -0.140)]])


def spline(rows, n):
    """`n` even steps along the smooth line through `rows`."""
    q = np.concatenate([2 * rows[:1] - rows[1:2], rows, 2 * rows[-1:] - rows[-2:-1]]); t = np.linspace(0, len(rows) - 1, n); i = np.minimum(t.astype(int), len(rows) - 2); t = (t - i).reshape(-1, *[1] * (rows.ndim - 1)); a, b, c, d = q[i], q[i + 1], q[i + 2], q[i + 3]
    return b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)))


def plate():
    """The plate before the bars, 3 mm of moulded plastic with a turned edge, a hole for the wind and straps over the bar."""
    n, m = 90, 90; U, V = np.meshgrid(np.linspace(-1, 1, m), np.linspace(-1, 1, n)); p = spline(np.swapaxes(spline(PLATE, n), 0, 1), m).swapaxes(0, 1)
    out = np.cross(np.gradient(p, axis=1), np.gradient(p, axis=0)); out /= np.linalg.norm(out, axis=2, keepdims=True); out *= -np.sign(out[45, 45, 1])
    # Edges turn back; a pressed line runs inside them, and a dish about the hole.
    rim = np.maximum(np.abs(U), np.abs(V)); hole = A([0.018, 0.104]); d = np.hypot(p[..., 0] - hole[0], p[..., 2] - hole[1]); lift = -0.012 * smooth((rim - 0.93) / 0.07) ** 2 + 0.0016 * smooth((0.86 - rim) / 0.02) - 0.0045 * smooth((0.030 - d) / 0.014); p = p + out * lift[..., None]
    P, F = loft(p); k = np.argmin(d.reshape(-1)); through = (P[k], out.reshape(-1, 3)[k])
    # As seen from ahead: his right at the left of the picture.
    look = lambda p, n: np.stack([0.5 + p[:, 0] / 0.32, 0.5 + (p[:, 2] - 0.022 + 0.42 * (-0.14 - p[:, 1])) / 0.32], 1)
    paint = K.stuff('plate', (1, 1, 1), 0, 0.20, wear=((0.30, 0.31, 0.32), 0, 0.55), worn=0.5, dust=0.22, grain=(300, 0.000015), lumps=(35, 0.00012), scratch=0.55, image=f'{ART}/plate.png'); add(paint, [(P, F)], thick=0.0032, bevel=0.0008, art=look, hole=[pipe([through[0] - 0.02 * through[1], through[0] + 0.02 * through[1]], 0.0135, 56)])
    for x in (-0.055, 0.055): b = moto_bar(x); add(rubbery(), [pipe(line([(x, -0.128, 0.120), (x, -0.105, b[2] + 0.030), (x, -0.02, b[2] + 0.031), (x, 0.018, b[2] + 0.004), (x, -0.012, b[2] - 0.020), (x, -0.090, 0.080)], 40, 6), 0.0052, 10)], subdivide=1)
    for x, z in ((-0.115, 0.095), (0.112, 0.105), (-0.075, -0.115), (0.075, -0.115)):
        k = np.argmin((P[:, 0] - x) ** 2 + (P[:, 2] - z) ** 2); add(steel(), bolt(P[k] + 0.0016 * out.reshape(-1, 3)[k], out.reshape(-1, 3)[k], 0.0048, 0.0022))


def middle():
    """The bar, its clamps and pad, the crowns that hold the fork, and a small box of a camera on a ball."""
    add(black(), [pipe([moto_bar(x) for x in np.linspace(-0.402, 0.402, 161)], [0.0111 + 0.0030 * smooth((0.14 - abs(x)) / 0.05) for x in np.linspace(-0.402, 0.402, 161)], 40)])
    for s in (1, -1):
        add(K.stuff('blue', (0.03, 0.055, 0.12), 0.9, 0.34, wear=((0.7, 0.7, 0.7), 1, 0.3), worn=0.5), [box((s * 0.043, 0, 0.066), (0.030, 0.046, 0.066)), pipe([(s * 0.043, 0, 0.0), (s * 0.043, 0, 0.05)], 0.017, 32), box((s * 0.043, 0, 0.1165), (0.030, 0.050, 0.030))], bevel=0.0028)
        for e in (1, -1):
            for f in (1, -1): add(steel(), bolt((s * 0.043 + e * 0.009, f * 0.0185, 0.1316), (0, 0, 1), 0.0046, 0.0045))
    sn, cs = np.sin(np.radians(27)), np.cos(np.radians(27)); down, fwd = A([0, -sn, -cs]), A([0, -cs, sn]); face = np.stack([[1, 0, 0], -fwd, -down], 1); leg = [A([0.097 * s, 0, 0]) + 0.045 * fwd for s in (1, -1)]
    crown = K.stuff('crown', (0.035, 0.036, 0.040), 0.7, 0.34, wear=((0.72, 0.72, 0.72), 1, 0.28), worn=0.65, dust=0.35, grain=(500, 0.00002), scratch=0.5)
    for d, h in ((0.0, 0.026), (0.17, 0.034)):
        add(crown, [box(0.020 * fwd + d * down, (0.120, 0.060, h), face), box(0.045 * fwd + d * down, (0.190, 0.026, h), face)] + [lathe([(0.0287, -h / 2), (0.0385, -h / 2), (0.0385, h / 2), (0.0287, h / 2), (0.0287, -h / 2)], l + d * down, down, 64) for l in leg] + [box(l + d * down + 0.042 * fwd, (0.026, 0.018, h), face) for l in leg], cast=0.0012, even=4, fewer=0.5)
        add(steel(), [q for l in leg for z in ((-0.006, 0.006) if d else (0.0,)) for q in bolt(l + d * down + z * down + 0.045 * fwd + A([0.0135 * np.sign(l[0]), 0, 0]), (np.sign(l[0]), 0, 0), 0.0050, 0.005)])
    add(steel(), [lathe([(0, 0.013), (0.0125, 0.013), (0.0140, 0.0115), (0.0140, 0), (0, 0)], -0.013 * down, -down, 6), lathe([(0, 0.0015), (0.019, 0.0015), (0.020, 0), (0, 0)], -0.0131 * down, -down, 40)])
    add(golden(), [pipe([l + e * down for e in (-0.030, -0.028, 0.44, 0.442)], [0.0270, 0.0285, 0.0285, 0.0270], 64) for l in leg]); add(black(), [lathe([(0.0285, 0.436), (0.0310, 0.437), (0.0312, 0.462), (0.030, 0.468), (0.024, 0.470)], l, down, 64) for l in leg]); add(polish(), [pipe([l + 0.44 * down, l + 0.755 * down], 0.0245, 48) for l in leg])
    for l in leg:
        add(K.stuff('cap', (0.045, 0.07, 0.14), 0.9, 0.3, wear=((0.7, 0.7, 0.7), 1, 0.3), worn=0.5), [lathe([(0.0, 0.0415), (0.0075, 0.0415), (0.0085, 0.0405), (0.0085, 0.034), (0.0215, 0.034), (0.0245, 0.031), (0.0245, 0.028), (0, 0.028)], l, -down, 8), lathe([(0.0, 0.0445), (0.0035, 0.0445), (0.0035, 0.041), (0, 0.041)], l + 0.014 * fwd, -down, 16)])
        add(golden(), bolt(l + 0.0335 * -down - 0.0155 * fwd, -down, 0.0036, 0.003)); add(K.stuff('guard', (0.02, 0.022, 0.027), 0, 0.4, dust=0.5, scratch=0.9, wear=((0.2, 0.2, 0.2), 0, 0.6)), [box(l + 0.60 * down + 0.034 * fwd, (0.062, 0.010, 0.36), face), box(l + 0.765 * down, (0.045, 0.06, 0.05), face)], bevel=0.004)
    add(steel(), [pipe([(-0.12, *(leg[0] + 0.765 * down)[1:]), (0.12, *(leg[0] + 0.765 * down)[1:])], 0.011, 24)])
    across = [(-1, -0.036), (-0.93, -0.012), (-0.72, 0.0), (-0.50, 0.007), (-0.46, 0.002), (-0.38, 0.002), (-0.33, 0.015), (0, 0.021), (0.33, 0.015), (0.38, 0.002), (0.46, 0.002), (0.50, 0.007), (0.72, 0.0), (0.93, -0.012), (1, -0.036)]
    add(K.stuff('fender', (0.012, 0.014, 0.018), 0, 0.3, dust=0.5, scratch=0.8, wear=((0.2, 0.2, 0.2), 0, 0.6)), [loft([[(w * u, y - 0.015 * u * u * (y < -0.7), z + up) for u, up in across] for y, z, w in ((0.02, -0.235, 0.075), (-0.16, -0.205, 0.095), (-0.36, -0.20, 0.10), (-0.56, -0.225, 0.092), (-0.72, -0.275, 0.07), (-0.80, -0.31, 0.045))])], subdivide=2, thick=0.004)
    # The pad: foam under a skin with stitched ends, a counter let into its top, held down by two ties.
    p, f = box((0.030, -0.004, 0.1855), (0.150, 0.062, 0.046)); add(K.stuff('pad', (0.017, 0.017, 0.018), 0, 0.55, dust=0.45, grain=(1400, 0.0001), lumps=(70, 0.0010), scratch=0.2), [(p, f)], bevel=0.018, segments=8, subdivide=1)
    add(K.stuff('glass', (0.02, 0.022, 0.020), 0, 0.10, dust=0.15, scratch=0.5), [box((0.040, -0.026, 0.2035), (0.060, 0.016, 0.006), np.stack([[1, 0, 0], [0, 0.88, 0.47], [0, -0.47, 0.88]], 1))], bevel=0.002); add(mould(), [box((0.040, -0.026, 0.2020), (0.070, 0.024, 0.006), np.stack([[1, 0, 0], [0, 0.88, 0.47], [0, -0.47, 0.88]], 1))], bevel=0.0025)
    raised('HOURS', A([0.040, -0.0135, 0.2095]), 0.006, np.eye(3) * [1, -1, 1], K.stuff('ink', (0.7, 0.7, 0.68), 0, 0.5))
    for x in (-0.018, 0.078): add(mould(), [pipe([(x, -0.004 + 0.0335 * np.sign(np.cos(q)) * abs(np.cos(q)) ** 0.5, 0.170 + 0.0405 * np.sign(np.sin(q)) * abs(np.sin(q)) ** 0.5) for q in np.linspace(0, 2 * np.pi, 49)], 0.0016, 6)] + [box((x, -0.036, 0.166), (0.006, 0.006, 0.008))])
    camera(A([-0.078, -0.006, 0.247]))
    # Hoses: brake over the plate and down its left, twice wound where they cross; the clutch's back to the middle; wires with sleeves.
    at, *_ = side(-1); a = at(0.150, 0.052, 0.020); run = [a, (-0.130, -0.096, 0.207), (-0.095, -0.130, 0.200), (-0.015, -0.158, 0.180), (0.052, -0.168, 0.140), (0.118, -0.172, 0.072), (0.178, -0.188, -0.001), (0.196, -0.215, -0.085), (0.165, -0.262, -0.24), (0.130, -0.33, -0.46), (0.110, -0.375, -0.60)]; w = line(run, 260, 30); add(rubbery(), [pipe(w, 0.0044, 16)])
    d = np.gradient(w, axis=0); d /= np.linalg.norm(d, axis=1, keepdims=True); u = np.cross(d, (0, 0, 1.0)); u /= np.linalg.norm(u, axis=1, keepdims=True); add(mould(), [pipe((w + 0.0082 * u * np.cos(np.arange(260) / 60)[:, None] + 0.0082 * np.cross(d, u) * np.sin(np.arange(260) / 60)[:, None])[14:215], 0.0036, 12)])
    for j in (34, 78, 120): add(mould(), [lathe([(0.004, -0.002), (0.0128, -0.002), (0.0132, 0), (0.0128, 0.002), (0.004, 0.002)], w[j] + 0.004 * u[j], d[j], 20)], bevel=0.0004)
    for j, n in ((3, 9), (60, 5)): add(steel(), [lathe([(0.0044, 0), (0.0062, 0.0004), (0.0062, 0.35), (0.0057, 0.37), (0.0062, 0.40), (0.0062, 0.97), (0.0044, 1.0)] * A([1, np.linalg.norm(w[j + n] - w[j])]), w[j], w[j + n] - w[j], 24)])
    at, *_ = side(1); w = line([at(0.150, 0.052, 0.020), (0.137, -0.058, 0.212), (0.084, -0.052, 0.226), (0.034, -0.048, 0.224), (-0.020, -0.040, 0.196), (-0.045, 0.012, 0.10), (-0.05, 0.05, -0.05)], 160, 24); add(rubbery(), [pipe(w, 0.0044, 16)]); add(steel(), [pipe(w[2:14], 0.0060, 20)])
    w = line([at(0.262, -0.026, -0.006), (0.215, 0.022, 0.155), (0.16, 0.008, 0.165), (0.10, 0.016, 0.115), (0.05, 0.03, 0.06), (0.02, 0.06, -0.04)], 110, 20); add(mould(), [pipe(w, 0.0023, 10)])


def camera(c):
    """A small camera, a plain black box with ribbed sides, on a two-pronged foot clamped to the bar."""
    t = np.radians(4); m = np.stack([[np.cos(t), 0, -np.sin(t)], [0, 1, 0], [np.sin(t), 0, np.cos(t)]], 1); q = lambda x, y, z: c + m @ A([x, y, z]); shell = K.stuff('shell', (0.016, 0.016, 0.017), 0, 0.48, dust=0.3, grain=(2600, 0.00010), scratch=0.35, wear=((0.10, 0.10, 0.10), 0, 0.5))
    add(shell, [box(q(0, 0, 0), (0.076, 0.036, 0.056), m)], bevel=0.0075, segments=6); add(shell, [box(q(0.0145, -0.0185, 0.0055), (0.041, 0.010, 0.041), m)], bevel=0.0045, segments=5); add(K.stuff('lens', (0.006, 0.006, 0.008), 0, 0.05, dust=0.1, scratch=0.2), [lathe([(0.0, 0.0018), (0.0135, 0.0018), (0.0150, 0.0008), (0.0150, 0)], q(0.0145, -0.0237, 0.0055), m @ A([0, -1, 0]), 48)]); add(shell, [lathe([(0.0150, 0), (0.0150, 0.0024), (0.0172, 0.0024), (0.0178, 0.0016), (0.0178, 0)], q(0.0145, -0.0235, 0.0055), m @ A([0, -1, 0]), 48)])
    add(K.stuff('screen', (0.008, 0.009, 0.010), 0, 0.07, dust=0.1, scratch=0.3), [box(q(-0.0215, -0.0181, 0.004), (0.022, 0.001, 0.028), m)], bevel=0.0004); add(shell, [box(q(-0.037, 0, -0.012 + 0.004 * k), (0.004, 0.024, 0.0022), m) for k in range(8)], bevel=0.0005); add(K.stuff('red', (0.42, 0.015, 0.012), 0, 0.4), [lathe([(0, 0.0018), (0.0055, 0.0018), (0.0062, 0.001), (0.0062, 0), (0, 0)], q(-0.018, 0, 0.0278), m @ A([0, 0, 1]), 28)])
    for x in (-0.006, 0.0, 0.006): add(mould(), [box(q(x, 0.002, -0.034), (0.0030, 0.014, 0.016), m), pipe([q(x - 0.0015, 0.002, -0.042), q(x + 0.0015, 0.002, -0.042)], 0.0072, 28)])
    add(steel(), [pipe([q(-0.012, 0.002, -0.042), q(0.013, 0.002, -0.042)], 0.0024, 14)]); add(mould(), [lathe([(0, 0), (0.0085, 0), (0.0092, 0.002), (0.0085, 0.014), (0, 0.014)], q(0.012, 0.002, -0.042), m @ A([1, 0, 0]), 9), box(q(0, 0.002, -0.056), (0.022, 0.022, 0.020), m)], bevel=0.001)
    b = moto_bar(-0.078); add(mould(), [lathe([(0.0135, -0.013), (0.0205, -0.013), (0.0205, 0.013), (0.0135, 0.013)], b, unit(moto_bar(-0.07) - moto_bar(-0.086)), 40), pipe([b + [0, 0, 0.016], q(0, 0.002, -0.054)], 0.010, 24)], bevel=0.0012)


def grid(rows, n=60, m=60):
    """A smooth skin through a grid of points, its ways out, and how far (-1 to 1) each point is along and across it."""
    U, V = np.meshgrid(np.linspace(-1, 1, m), np.linspace(-1, 1, n)); p = spline(np.swapaxes(spline(A(rows, float), n), 0, 1), m).swapaxes(0, 1); out = np.cross(np.gradient(p, axis=1), np.gradient(p, axis=0)); return p, out / np.linalg.norm(out, axis=2, keepdims=True), U, V


def bike():
    """The rest of the machine: plastics with prints and pressed lines, saddle, tank, silencer; frame and engine as gear.py has them."""
    K.fresh(); vinyl = dict(wear=((0.24, 0.25, 0.26), 0, 0.55), worn=0.5, dust=0.24, grain=(300, 0.000015), lumps=(30, 0.00012), scratch=0.55)
    shroud, flank, plain = K.stuff('shroud', (1, 1, 1), 0, 0.22, image=f'{ART}/shroud.png', **vinyl), K.stuff('flank', (1, 1, 1), 0, 0.22, image=f'{ART}/flank.png', **vinyl), K.stuff('plain', (0.013, 0.016, 0.022), 0, 0.28, **vinyl)
    # Prints are drawn as the bike is seen from its right; seen from its left they run the other way.
    def print_(y0, z0, size):
        def art(p, n):
            u = (y0 + size - p[:, 1]) / size; u = np.where(p[:, 0] < 0, u, 1 - u); return np.stack([u, (p[:, 2] - z0) / size], 1)
        return art
    p, out, U, V = grid([[(0.100, -0.02, 0.955), (0.122, -0.02, 0.90), (0.138, -0.02, 0.84), (0.136, -0.02, 0.79), (0.124, -0.02, 0.745)], [(0.098, -0.16, 0.985), (0.133, -0.16, 0.93), (0.156, -0.16, 0.85), (0.156, -0.16, 0.77), (0.142, -0.15, 0.70)], [(0.092, -0.30, 1.0), (0.138, -0.30, 0.945), (0.170, -0.30, 0.85), (0.170, -0.30, 0.75), (0.153, -0.29, 0.65)], [(0.088, -0.42, 0.985), (0.138, -0.42, 0.93), (0.174, -0.42, 0.84), (0.172, -0.42, 0.73), (0.153, -0.41, 0.61)], [(0.095, -0.50, 0.93), (0.138, -0.50, 0.885), (0.166, -0.50, 0.81), (0.163, -0.49, 0.72), (0.148, -0.47, 0.64)]], 110, 90)
    out *= np.sign(out[50, 45, 0]); rim = np.maximum(np.abs(U), np.abs(V)); crease = U + 0.35 * V; p = p + out * (-0.010 * smooth((rim - 0.92) / 0.08) ** 2 + 0.007 * smooth((crease + 0.12) / 0.10) - 0.004 * smooth((crease - 0.55) / 0.06))[..., None]
    slot = lambda y, z, a: pipe([(0.10, y - 0.045 * np.cos(a) * t, z - 0.045 * np.sin(a) * t) for t in (0,)] + [(0.24, y - 0.045 * np.cos(a) * t, z - 0.045 * np.sin(a) * t) for t in (0,)], 0.008, 28)
    add(shroud, [loft(p)], thick=0.0032, bevel=0.0009, both=True, art=print_(-0.52, 0.585, 0.52), hole=[slot(-0.40, 0.70 - 0.028 * k, 0) for k in range(3)])
    for i, j in ((12, 20), (12, 76), (60, 12), (98, 40)): q, w = p[i, j], out[i, j]; [add(steel(), bolt((q + 0.0016 * w) * [s, 1, 1], w * [s, 1, 1], 0.0062, 0.0030)) for s in (1, -1)]
    p, out, U, V = grid([[(0.088, 0.16, 0.885), (0.112, 0.17, 0.82), (0.122, 0.18, 0.75), (0.112, 0.19, 0.68), (0.095, 0.20, 0.62)], [(0.098, 0.34, 0.890), (0.128, 0.35, 0.83), (0.140, 0.36, 0.76), (0.132, 0.37, 0.69), (0.118, 0.38, 0.62)], [(0.100, 0.52, 0.905), (0.132, 0.53, 0.86), (0.146, 0.54, 0.80), (0.140, 0.55, 0.74), (0.128, 0.56, 0.69)], [(0.092, 0.70, 0.915), (0.120, 0.71, 0.885), (0.134, 0.72, 0.85), (0.130, 0.73, 0.81), (0.120, 0.74, 0.775)], [(0.080, 0.86, 0.920), (0.100, 0.87, 0.905), (0.110, 0.88, 0.885), (0.107, 0.88, 0.865), (0.100, 0.88, 0.85)]], 110, 80)
    out *= np.sign(out[50, 45, 0]); rim = np.maximum(np.abs(U), np.abs(V)); p = p + out * (-0.012 * smooth((rim - 0.92) / 0.08) ** 2 + 0.004 * smooth((0.72 - np.abs(U - 0.05)) / 0.06) * smooth((0.80 - np.abs(V)) / 0.06))[..., None]
    add(flank, [loft(p)], thick=0.0032, bevel=0.0009, both=True, art=print_(0.25, 0.555, 0.52))
    for i, j in ((10, 14), (14, 66), (70, 8), (98, 40)): q, w = p[i, j], out[i, j]; [add(steel(), bolt((q + 0.0016 * w) * [s, 1, 1], w * [s, 1, 1], 0.0062, 0.0030)) for s in (1, -1)]
    # Saddle: soft, in a skin that grips, with raised ribs across and a seam where its sides begin.
    q, y = np.meshgrid(np.linspace(-np.pi / 2, np.pi / 2, 70), np.linspace(-0.27, 0.64, 460)); c = lambda *v: np.interp(y, (-0.27, -0.18, 0.0, 0.18, 0.36, 0.54, 0.64), v); w, top, low = c(0.050, 0.075, 0.088, 0.108, 0.118, 0.098, 0.05), c(0.995, 0.985, 0.962, 0.945, 0.950, 0.955, 0.94), c(0.93, 0.90, 0.88, 0.86, 0.865, 0.885, 0.905)
    rib = 0.0016 * smooth((np.abs(np.mod(y / 0.030, 1) - 0.5) - 0.28) / 0.08) * smooth((0.75 - np.abs(np.sin(q))) / 0.08) - 0.0030 * np.exp(-((np.abs(np.sin(q)) - 0.88) / 0.018) ** 2)
    add(K.stuff('saddle', (0.018, 0.018, 0.019), 0, 0.68, dust=0.22, grain=(2200, 0.00012), lumps=(25, 0.0014), scratch=0.1), [loft(np.stack([-(w + rib) * np.sin(q), y, low + (top + rib - low) * np.maximum(np.cos(q), 0) ** 0.55], -1))])
    q, y = np.meshgrid(np.linspace(-np.pi / 2, np.pi / 2, 50), np.linspace(-0.37, 0.02, 60)); c = lambda *v: np.interp(y, (-0.37, -0.30, -0.20, -0.08, 0.02), v); add(plain, [loft(np.stack([-c(0.060, 0.092, 0.100, 0.095, 0.080) * np.sin(q), y, 0.80 + (c(0.985, 1.002, 0.995, 0.970, 0.945) - 0.80) * np.maximum(np.cos(q), 0) ** 0.4], -1))])
    # Filler cap with grips about it, and the hose that lets air in.
    at = A([0, -0.198, 0.990]); add(mould(), [lathe([(0, 0.0), (0.040, 0.0), (0.040, 0.008), (0.0335, 0.010), (0.0335, 0.024), (0.0315, 0.027), (0.012, 0.028), (0.0105, 0.033), (0, 0.033)], at, (0, 0, 1), 72)] + [pipe([at + [0.0340 * np.cos(t), 0.0340 * np.sin(t), z] for z in (0.011, 0.0245)], 0.0021, 8) for t in np.linspace(0, 6.283, 25)[:-1]], bevel=0.0006)
    add(rubbery(), [hose([at + [0, 0, 0.028], at + [0, -0.004, 0.062], at + [0.006, -0.060, 0.100], at + [0.008, -0.135, 0.075], at + [0.0, -0.165, 0.030]], 0.0036)]); add(golden(), [lathe([(0, 0), (0.0045, 0), (0.0045, 0.010), (0, 0.010)], at + [0, 0, 0.030], (0, 0, 1), 20)])
    # Silencer: an oval can between two caps, riveted, in a strap; its print on the outer side.
    a, b = A([-0.150, 0.40, 0.690]), A([-0.156, 1.00, 0.765]); w = unit(b - a); u = unit(np.cross(w, (1, 0, 0))); r = lambda t, k=1.0: [a + (b - a) * t + k * (0.044 * np.cos(q) * A([1, 0, 0]) + 0.056 * np.sin(q) * u) for q in np.linspace(0, 2 * np.pi, 65)]
    can = K.stuff('can', (0.42, 0.40, 0.37), 1, 0.34, dust=0.3, grain=(200, 0.00002), scratch=0.6, wear=((0.7, 0.68, 0.64), 1, 0.25), worn=0.4); add(can, [loft([r(t) for t in np.linspace(0.02, 0.90, 12)])])
    add(K.stuff('sticker', (1, 1, 1), 0, 0.3, image=f'{ART}/silencer.png', **vinyl), [loft([r(t, 1.004)[20:45] for t in np.linspace(0.50, 0.84, 20)])], art=lambda p, n: np.stack([1 - ((p - a) @ w / np.linalg.norm(b - a) - 0.50) / 0.34, 0.5 - (p - a) @ u / 0.115], 1))
    add(casting(), [loft([r(t, k) for t, k in ((0.86, 1.02), (0.865, 1.045), (0.93, 1.045), (0.965, 0.93), (1.0, 0.62), (1.0, 0.42), (0.95, 0.40))]), loft([r(t, k) for t, k in ((0.06, 1.02), (0.055, 1.045), (0.01, 1.03), (-0.05, 0.55), (-0.10, 0.45))])]); add(steel(), [pipe([b - 0.02 * w, b + 0.030 * w], [0.0205, 0.0205], 40), pipe([b + 0.030 * w, b - 0.01 * w], [0.0180, 0.0180], 40)])
    for t in (0.875, 0.045): add(steel(), [q for c in r(t, 1.045)[:-1:5] for q in [lathe([(0, 0.0016), (0.0020, 0.0014), (0.0034, 0.0002), (0.0034, -0.001), (0, -0.001)], c, c - a - (b - a) * t, 16)]])
    add(steel(), [loft([r(t, 1.03) for t in (0.40, 0.402, 0.438, 0.44)])]); add(can, [pipe(line([(-0.02, -0.19, 0.70), (-0.05, -0.27, 0.66), (-0.12, -0.28, 0.56), (-0.155, -0.18, 0.50), (-0.15, 0.0, 0.52), (-0.14, 0.18, 0.60), (-0.148, 0.34, 0.68)], 90, 10), 0.021, 28)])
    across = [(-1, -0.050), (-0.95, -0.020), (-0.78, 0.0), (-0.54, 0.008), (-0.49, 0.002), (-0.36, 0.002), (-0.31, 0.012), (0, 0.016), (0.31, 0.012), (0.36, 0.002), (0.49, 0.002), (0.54, 0.008), (0.78, 0.0), (0.95, -0.020), (1, -0.050)]; add(plain, [loft([[(w * u, y, z + up * (1 - 0.4 * (y > 1))) for u, up in across] for y, z, w in ((0.44, 0.895, 0.11), (0.60, 0.905, 0.115), (0.78, 0.918, 0.102), (0.95, 0.928, 0.088), (1.08, 0.934, 0.070), (1.15, 0.936, 0.045))])], subdivide=2, thick=0.004)
    f = np.load(f'{G.OUT}/moto.npz'); metals = dict(frame=K.stuff('frame', (0.40, 0.40, 0.41), 1, 0.42, dust=0.45, wear=((0.7, 0.7, 0.7), 1, 0.3)), arm=casting(), pegs=casting(), cases=casting(), covers=black(), barrel=casting(), radiators=casting(), hoses=rubbery(), shock=black(), spring=K.stuff('spring', (0.45, 0.03, 0.02), 0, 0.35, dust=0.4), chain=golden())
    for name, material in metals.items(): add(material, [(f[f'{name}.points'], f[f'{name}.triangles'])], weld=True)
    K.bake(f'{G.OUT}/close_bike.npz')


TILT = np.radians(24); DOWN, AHEAD = A([0, -np.sin(TILT), -np.cos(TILT)]), A([0, -np.cos(TILT), np.sin(TILT)])


def cycle():
    """All that turns with a mountain bike's bars but the wheel, as gear.py's `cycle_steer` stands: a downhill fork between two crowns, stem, bar, brakes and their hoses."""
    K.fresh(); at = lambda x, d, f=0.0: A([x, 0, 0]) + d * DOWN + (0.030 + f) * AHEAD; X, turn = A([1.0, 0, 0]), np.stack([A([1.0, 0, 0]), AHEAD, -DOWN], 1); B = lambda x, d, f, size: box(at(x, d, f), size, turn); W = 0.079
    red = K.stuff('red', (0.50, 0.006, 0.012), 0, 0.20, dust=0.22, grain=(400, 0.000008), scratch=0.55, wear=((0.30, 0.02, 0.02), 0, 0.5), worn=0.25); slick = K.stuff('slick', (0.012, 0.011, 0.012), 0.6, 0.10, dust=0.10, grain=(300, 0.000003), scratch=0.2, worn=0.0); hard = K.stuff('hard', (0.016, 0.016, 0.018), 0.4, 0.30, dust=0.25, grain=(1200, 0.00003), scratch=0.5, wear=((0.55, 0.55, 0.55), 1, 0.3), worn=0.55); white = K.stuff('white', (0.72, 0.72, 0.72), 0, 0.35, dust=0.2, scratch=0.5)
    for s in (1, -1):
        x = W * s; add(slick, [pipe([at(x, -0.030), at(x, 0.36)], 0.0200, 56)]); add(rubbery(), [lathe([(0.0200, -0.010), (0.0232, -0.010), (0.0250, -0.006), (0.0250, 0.004), (0.0262, 0.006), (0.0262, 0.012), (0.0200, 0.012)], at(x, 0.268), DOWN, 56)])
        # Caps with their knobs, a travel ring, the lower leg down to where it holds the axle.
        add(hard, [lathe([(0, -0.017), (0.0085, -0.017), (0.0092, -0.015), (0.0092, -0.008), (0.0165, -0.007), (0.0200, -0.004), (0.0200, 0.004), (0, 0.004)], at(x, -0.028), DOWN, 48)], bevel=0.0006); add(K.stuff('ring', (0.55, 0.02, 0.02), 0, 0.4), [lathe([(0.0200, -0.002), (0.0218, -0.0015), (0.0218, 0.0015), (0.0200, 0.002)], at(x, 0.205), DOWN, 40)])
        k = np.linspace(0, 1, 60); d = 0.274 + 0.366 * k; r = 0.0262 - 0.0030 * smooth(k / 0.12) - 0.0022 * k + 0.0026 * np.exp(-((k - 0.30) / 0.035) ** 2); shin = pipe([at(x, q, 0.010 * smooth((e - 0.8) / 0.2)) for q, e in zip(d, k)], r, 40)
        brace = [pipe([at(x * 0.99, 0.290, 0.012), at(x * 0.97, 0.262, 0.036), at(x * 0.82, 0.238, 0.056), at(x * 0.52, 0.226, 0.066), at(0, 0.223, 0.068)], [0.017, 0.0155, 0.0135, 0.0125, 0.0125], 24), pipe([at(x * 0.99, 0.330, 0.014), at(x * 0.95, 0.285, 0.044), at(x * 0.70, 0.246, 0.060)], [0.012, 0.0095, 0.008], 20)]
        foot = [B(x, 0.640, 0.010, (0.028, 0.050, 0.058)), pipe([at(x - 0.017 * s, 0.643, 0.004), at(x + 0.017 * s, 0.643, 0.004)], 0.020, 36)] + ([B(x - 0.004, 0.565, -0.030, (0.016, 0.040, 0.020)), B(x - 0.004, 0.490, -0.030, (0.016, 0.040, 0.020))] if s > 0 else []); add(red, [shin] + brace + foot, cast=0.0009, even=6, fewer=0.35)
        add(steel(), bolt(at(x + 0.0172 * s, 0.643, 0.004), X * s, 0.0085, 0.004)); [add(steel(), bolt(at(x + 0.0135 * s, 0.655 + 0.012 * e, 0.030), X * s, 0.0032, 0.003)) for e in (0, 1)]
        # Crowns: what holds the leg is split and closed by two screws.
        for d, tall in ((0.004, 0.030), (0.150, 0.034)):
            for e in (1, -1): add(steel(), bolt(at(x + 0.0285 * s, d + tall * 0.27 * e, -0.012), -AHEAD, 0.0030, 0.0032))
    way = np.stack([X, -DOWN, AHEAD], 1)
    for d, tall, deep in ((0.004, 0.030, 0.0), (0.150, 0.034, 0.010)):
        arms = [pipe([at(W * s, d - tall / 2), at(W * s, d + tall / 2)], 0.0285, 48) for s in (1, -1)] + [box(at(0.0285 * s + W * s, d, -0.003), (0.012, tall, 0.022), way) for s in (1, -1)] + [box(at(0, d, -0.030), (0.052, tall, 0.052), way), box(at(0.040, d, -0.012 + deep), (0.060, tall * 0.8, 0.030), way), box(at(-0.040, d, -0.012 + deep), (0.060, tall * 0.8, 0.030), way)]
        cuts = [box(at(0.046 * s, d, 0.008 + deep), (0.026, tall * 0.42, 0.016), way) for s in (1, -1)]; o = add(hard, arms, cast=0.0009, even=5, fewer=0.35); [add(black(), [q], bevel=0.0012) for q in cuts]
    raised('BAGEL', at(0, 0.150, 0.0150), 0.011, np.stack([X, -AHEAD, -DOWN], 1), white)
    # The stem lies on the upper crown and holds the bar in a cap with four screws.
    bar = G.cycle_bar; mid = bar(0.0); add(hard, [box(mid + [0, 0.026, -0.006], (0.050, 0.060, 0.030)), box(mid + [0, 0.004, 0], (0.052, 0.034, 0.044)), pipe([mid + [-0.026, 0, 0], mid + [0.026, 0, 0]], 0.0235, 40)], cast=0.0009, even=5, fewer=0.4); add(hard, [box(mid + [0, -0.0185, 0], (0.050, 0.013, 0.046))], bevel=0.0035)
    for u in (1, -1):
        for v in (1, -1): add(steel(), bolt(mid + [0.0185 * u, -0.0252, 0.0165 * v], (0, -1, 0), 0.0036, 0.0036)); add(steel(), bolt(mid + [0.0150 * u, 0.033 + 0.012 * v, 0.0088], (0, 0, 1), 0.0034, 0.0034))
    x = np.linspace(-0.395, 0.395, 160); add(K.stuff('bar', (0.014, 0.014, 0.015), 0.3, 0.34, dust=0.25, grain=(1500, 0.00002), scratch=0.6, wear=((0.5, 0.5, 0.5), 1, 0.3), worn=0.4), [pipe([bar(q) for q in x], 0.0111 + 0.0064 * smooth((0.115 - np.abs(x)) / 0.075), 40)])
    for s in (1, -1):
        out = unit(bar(0.34 * s) - bar(0.24 * s)); f_ = unit(np.cross(out * s, (0, 0, 1.0)) * -1); f_ = f_ * np.sign(-f_[1]); u_ = unit(np.cross(out, f_)); u_ *= np.sign(u_[2]); t = np.radians(28); f_, u_ = f_ * np.cos(t) - u_ * np.sin(t), u_ * np.cos(t) + f_ * np.sin(t); on = lambda a, f=0.0, u=0.0: bar(s * a) + f * f_ + u * u_; q = np.stack([out * s, f_, u_], 1); N = lambda a, f, u, size: box(on(a, f, u), size, q)
        a, c = np.meshgrid(np.linspace(0.262, 0.396, 340), np.linspace(0, 2 * np.pi, 97), indexing='ij'); inside = smooth((a - 0.272) / 0.002) * smooth((0.388 - a) / 0.002); row = np.floor((a - 0.262) / 0.0062); lump = smooth((0.36 - np.abs(np.mod((a - 0.262) / 0.0062, 1) - 0.5)) / 0.08) * smooth((0.36 - np.abs(np.mod(c * 11 / np.pi + 0.5 * row, 1) - 0.5)) / 0.10); r = 0.0150 + 0.0014 * inside * lump
        add(rubbery(), [loft(A([on(v) for v in a[:, 0]])[:, None] + r[..., None] * (np.cos(c)[..., None] * u_ + np.sin(c)[..., None] * f_))])
        for v in (0.266, 0.392): add(hard, [lathe([(0.0112, -0.0052), (0.0176, -0.0052), (0.0180, -0.004), (0.0180, 0.004), (0.0176, 0.0052), (0.0112, 0.0052)], on(v), out, 48)], bevel=0.0003); add(steel(), bolt(on(v, 0.0165, 0.004), f_, 0.0022, 0.003))
        add(hard, [lathe([(0, 0.004), (0.0155, 0.003), (0.0172, 0), (0.0160, -0.004), (0, -0.004)], on(0.3985), out, 40)])
        # The brake: a cylinder along the bar melted into its clamp, a flat reservoir on it, a short lever on a pin.
        add(casting(), [pipe([on(0.150, 0.030), on(0.236, 0.033)], [0.0098, 0.0112], 30), lathe([(0.0112, -0.0075), (0.0168, -0.0075), (0.0168, 0.0075), (0.0112, 0.0075)], on(0.222), out, 44), N(0.222, 0.019, 0, (0.015, 0.024, 0.017)), N(0.200, 0.031, 0.010, (0.062, 0.022, 0.012)), N(0.238, 0.040, 0, (0.020, 0.018, 0.020))], cast=0.0007, even=5, fewer=0.45); add(casting(), [N(0.200, 0.031, 0.0175, (0.064, 0.024, 0.0040))], bevel=0.0016)
        for e in (1, -1): add(steel(), bolt(on(0.200 + 0.026 * e, 0.031, 0.0195), u_, 0.0026, 0.0016)); add(steel(), bolt(on(0.222, -0.0160, 0.006 * e), -f_, 0.0024, 0.003))
        add(steel(), bolt(on(0.240, 0.045, 0.0105), u_, 0.0046, 0.0022) + bolt(on(0.240, 0.045, -0.0105), -u_, 0.0046, 0.0022)); w = line([on(0.240, 0.045), on(0.256, 0.056), on(0.280, 0.060, -0.002), on(0.305, 0.056, -0.003), on(0.322, 0.052, -0.004), on(0.334, 0.056, -0.004)], 50, 6); e = np.linspace(0, 1, 50); add(hard, [blade(w, 0.0118 + 0.003 * np.exp(-(e / 0.2) ** 2), 0.0066 + 0.0030 * np.exp(-(e / 0.2) ** 2) + 0.0014 * np.exp(-((e - 1) / 0.08) ** 2), 24)], bevel=0.0004)
        add(steel(), [pipe([on(0.150, 0.030), on(0.141, 0.0295)], 0.0052, 6)]); add(rubbery(), [pipe([on(0.142, 0.0295), on(0.128, 0.029)], [0.0052, 0.0034], 20)])
        way = [on(0.130, 0.029), on(0.095, 0.034, 0.004), A([0.045 * s, -0.105, 0.075]), A([0.012 * s + 0.02, -0.118, 0.010]), at(0.052, 0.120, 0.052), at(0.058, 0.200, 0.030)] if s > 0 else [on(0.130, 0.029), on(0.090, 0.040, 0.010), A([-0.040, -0.110, 0.090]), A([0.010, -0.104, 0.060]), A([0.040, -0.040, 0.010]), A([0.034, 0.030, -0.040]), A([0.030, 0.100, -0.10])]
        if s > 0: way += [at(0.052, 0.270, 0.012), at(0.050, 0.36, -0.020), at(0.054, 0.46, -0.040), at(0.050, 0.515, -0.052)]
        add(mould(), [hose(way, 0.0026, 200, 14)]); [add(black(), [hose([on(v, 0.016), on(v, 0.0135, 0.010), on(v, 0, 0.0145), on(v, -0.0135, 0.004)], 0.0016, 30, 8)]) for v in (0.105,)]
        if s < 0:  # what shifts the gears, below, and its cable
            add(mould(), [N(0.168, 0.012, -0.020, (0.040, 0.034, 0.018)), pipe([on(0.176, 0.010, -0.016), on(0.176, 0.010, -0.032)], 0.017, 36), N(0.200, 0.002, -0.026, (0.040, 0.012, 0.006))], cast=0.0008, even=5, fewer=0.4); add(mould(), [hose([on(0.146, 0.014, -0.022), on(0.110, 0.034, -0.026), A([-0.040, -0.098, 0.030]), A([0.012, -0.090, 0.020]), A([0.050, -0.020, -0.030]), A([0.040, 0.060, -0.09])], 0.0023, 160, 12)])
    # The brake's jaws on the disc, bolted behind the left leg.
    add(hard, [B(0.052, 0.527, -0.050, (0.034, 0.030, 0.066)), pipe([at(0.034, 0.512, -0.052), at(0.070, 0.512, -0.052)], 0.0145, 28), pipe([at(0.034, 0.543, -0.052), at(0.070, 0.543, -0.052)], 0.0145, 28), B(0.070, 0.527, -0.034, (0.014, 0.022, 0.090))], cast=0.0009, even=4, fewer=0.4); [add(steel(), bolt(at(0.070, 0.527 + 0.037 * e, -0.045), -AHEAD, 0.0042, 0.004)) for e in (1, -1)]
    # Lettering down the outer sides of both legs.
    for s in (1, -1): raised('BAGEL', at((W + 0.0232) * s, 0.400, 0.004), 0.030, np.stack([DOWN * s * -1, X * -s, -AHEAD], 1) if s > 0 else np.stack([DOWN * -1, X, AHEAD], 1), white)
    K.bake(f'{G.OUT}/close_cycle.npz')


def cycle_wheel():
    """The wheel in it, about x at the origin: a tyre with knobs that lean and are cut across, a deep rim, spokes that cross, hub and disc."""
    K.fresh(); radius, rim, wide = 0.372, 0.302, 0.031; tall = (radius - 0.0075 - rim) / 2; spun = lambda profile, steps=240: (lambda q: (q[0][:, [2, 0, 1]], q[1]))(turned(profile, steps)); tread = K.stuff('tread', (0.020, 0.019, 0.018), 0, 0.80, dust=0.75, grain=(1300, 0.00008), scratch=0.0, wear=((0.055, 0.050, 0.044), 0, 0.85), worn=0.5)
    add(tread, [spun([(rim + tall + tall * np.cos(q), wide * np.sin(q)) for q in np.linspace(-2.5, 2.5, 41)])])
    def knob(a, across, along, side, up, lean=0.0, slit=False):
        q = across * 1.45; r = rim + tall + tall * np.cos(q); n = A([np.sin(q) * tall / wide, 0, np.cos(q)]); n /= np.linalg.norm(n); e = np.cross((0, 1.0, 0), n); p = []
        for low, k in ((-0.0025, 1.16), (up * 0.80, 1.0), (up, 0.94)):
            for u, v in ((-1, -1), (1, -1), (1, 1), (-1, 1)): p.append(A([wide * np.sin(q), 0, r]) + n * low + e * (u * side * k / 2) + A([0, 1.0, 0]) * (v * along * k / 2 + lean * u * along + (0.0014 if v > 0 and low > 0 else 0)))
        f = [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7), (4, 5, 9, 8), (5, 6, 10, 9), (6, 7, 11, 10), (7, 4, 8, 11)]
        c, s = np.cos(a), np.sin(a); R = A([[1, 0, 0], [0, c, s], [0, -s, c]]); return A(p) @ R.T, f + [(8, 9, 10, 11), (3, 2, 1, 0)]
    blocks = []
    for k in range(64):
        a = 2 * np.pi * k / 64; g = np.pi / 64
        if k % 2: blocks += [knob(a + 0.010 * e, 0.20 * e, 0.0072, 0.0098, 0.0062, 0.12 * e) for e in (1, -1)] + [knob(a - 0.026 + 0.010 * e, 0.20 * e, 0.0052, 0.0092, 0.0062, 0.12 * e) for e in (1, -1)]
        else: blocks += [knob(a, 0.13 * e, 0.0130, 0.0058, 0.0062) for e in (1, -1)] + [knob(a + 0.012, 0.46 * e, 0.0085, 0.0070, 0.0054, -0.25 * e) for e in (1, -1)]
        blocks += [knob(a + (g if k % 2 else 0.2 * g) * e, (0.80 if k % 2 else 0.76) * e, 0.0125, 0.0105, 0.0066, 0.10 * e) for e in (1, -1)] + [knob(a + 0.5 * g * e, 1.13 * e, 0.0040, 0.0052, 0.0014) for e in (1, -1)]
    add(tread, blocks, bevel=0.0007, segments=2)
    hard = K.stuff('hoop', (0.017, 0.017, 0.018), 0.4, 0.34, dust=0.45, grain=(1200, 0.00003), scratch=0.6, wear=((0.5, 0.5, 0.5), 1, 0.3), worn=0.5); add(hard, [spun([(0.304, -0.0165), (0.3085, -0.0165), (0.3085, -0.0135), (0.300, -0.0125), (0.296, 0), (0.300, 0.0125), (0.3085, 0.0135), (0.3085, 0.0165), (0.304, 0.0165), (0.294, 0.0145), (0.282, 0.0065), (0.280, 0), (0.282, -0.0065), (0.294, -0.0145), (0.304, -0.0165)])], bevel=0.0006)
    ends = []; nips = []
    for k in range(32):
        s = 1 if k % 2 else -1; a = 2 * np.pi * k / 32; b = a + 0.55 * (1 if k % 4 < 2 else -1) * np.pi / 2; p, q = A([0.024 * s, 0.028 * np.sin(b), 0.028 * np.cos(b)]), A([0.003 * s, 0.283 * np.sin(a), 0.283 * np.cos(a)]); ends.append(pipe([p, q], 0.0010, 8)); nips.append(pipe([q + (p - q) * 0.052, q], 0.0021, 8))
    add(steel(), ends); add(polish(), nips); add(hard, [spun([(0, -0.052), (0.010, -0.052), (0.010, -0.032), (0.020, -0.030), (0.032, -0.026), (0.032, -0.021), (0.016, -0.018), (0.015, 0.018), (0.032, 0.021), (0.032, 0.026), (0.020, 0.030), (0.024, 0.034), (0.024, 0.038), (0.010, 0.040), (0.010, 0.052), (0, 0.052)], 72)], bevel=0.0005)
    ring = lambda a, b, n, x, wave=0.0: (np.concatenate([np.stack([np.full(n, x + h), (r + wave * np.cos(np.arange(n) * 2 * np.pi * 14 / n) * (r > 0.08)) * np.sin(t), (r + wave * np.cos(np.arange(n) * 2 * np.pi * 14 / n) * (r > 0.08)) * np.cos(t)], 1) for t in [np.arange(n) * 2 * np.pi / n] for h, r in ((-0.0009, a), (-0.0009, b), (0.0009, b), (0.0009, a))]), [(u * n + i, u * n + (i + 1) % n, ((u + 1) % 4) * n + (i + 1) % n, ((u + 1) % 4) * n + i) for u in range(4) for i in range(n)])
    holes = [pipe([(0.030, r * np.sin(t), r * np.cos(t)), (0.050, r * np.sin(t), r * np.cos(t))], 0.0034, 14) for k in range(42) for t, r in [(2 * np.pi * k / 42, 0.087 + 0.006 * (k % 3 - 1))]]
    add(steel(), [ring(0.077, 0.0995, 336, 0.040, 0.0016)], hole=holes); add(hard, [pipe([(0.040, 0.020 * np.sin(t), 0.020 * np.cos(t)), (0.040, 0.079 * np.sin(t + 0.5), 0.079 * np.cos(t + 0.5))], [0.0048, 0.0030], 8) for t in np.arange(6) * np.pi / 3], bevel=0.0004); [add(steel(), bolt((0.041, 0.022 * np.sin(t), 0.022 * np.cos(t)), (1, 0, 0), 0.0032, 0.0022)) for t in np.arange(6) * np.pi / 3]
    K.bake(f'{G.OUT}/close_cycle_wheel.npz')


def steer():
    K.fresh(); hands(); middle(); plate(); K.bake(f'{G.OUT}/close_steer.npz')


if __name__ == '__main__':
    for job in JOBS: globals()[job]()
