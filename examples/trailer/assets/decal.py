"""decal.py OUT_FOLDER BODY_FOLDER: the prints on the gear that is right before the lens, our own, as PNGs that close.py lays on."""
import math
import sys
import glob
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = sys.argv[1]
# Inter (SIL Open Font License), as Blender ships it.
FONT = glob.glob('/Applications/Blender.app/Contents/Resources/*/datafiles/fonts/Inter.woff2')[0]


def words(image, text, at, high, colour, turn=0.0, slant=0.0, wide=1.0, weight='Black', gap=0.0):
    """`text` on `image`, its middle at `at` and its capitals `high`, turned by `turn` degrees."""
    font = ImageFont.truetype(FONT, 400); font.set_variation_by_name(weight); x = [0]
    for c in text: x.append(x[-1] + font.getlength(c) + gap * 400)
    m = Image.new('L', (int(x[-1]) + 200, 700)); d = ImageDraw.Draw(m)
    for c, q in zip(text, x): d.text((100 + q, 500), c, 255, font, anchor='ls')
    k = high / 291; w, h = m.size; m = m.transform((w + 300, h), Image.AFFINE, (1, slant, -150 - slant * 355, 0, 1, 0), Image.BICUBIC); m = m.resize((int((w + 300) * k * wide), int(h * k)), Image.LANCZOS).rotate(turn, Image.BICUBIC, expand=True)
    # The capitals' middle is 5 below that of the strip.
    image.paste(Image.new('RGB', m.size, colour), (int(at[0] - m.width / 2), int(at[1] - m.height / 2 - 5 * k)), m)


def boxed(image, text, at, high, colour, turn, line=0.16, wide=0.8):
    """`text` in a frame."""
    m = Image.new('RGB', image.size); a = Image.new('L', image.size); d = ImageDraw.Draw(a); font = ImageFont.truetype(FONT, 400); font.set_variation_by_name('Black'); half = font.getlength(text) / 291 * high * wide / 2 + high * 0.38; t = high * line
    b = Image.new('RGB', image.size); words(b, text, at, high, (255, 255, 255), 0, 0, wide)
    d.rectangle((at[0] - half, at[1] - high * 0.86, at[0] + half, at[1] + high * 0.86), outline=255, width=int(t)); a = Image.fromarray(np.maximum(np.asarray(a), np.asarray(b)[..., 0])).rotate(turn, Image.BICUBIC, center=at); image.paste(Image.new('RGB', image.size, colour), (0, 0), a)


def ear(d, at, long, turn, colour):
    """An ear of wheat."""
    s, c = math.sin(math.radians(turn)), math.cos(math.radians(turn)); P = lambda x, y: (at[0] + x * c - y * s, at[1] + x * s + y * c)
    for k in range(6):
        for q in (1, -1):
            y = -long * (0.15 + 0.14 * k); d.polygon([P(0, y), P(q * long * 0.13, y - long * 0.06), P(q * long * 0.12, y - long * 0.19), P(q * long * 0.02, y - long * 0.12)], colour)
    d.polygon([P(-long * 0.015, long * 0.1), P(long * 0.015, long * 0.1), P(long * 0.01, -long), P(-long * 0.01, -long)], colour)


def ring(d, at, r, colour, thick=0.42): d.ellipse((at[0] - r, at[1] - r, at[0] + r, at[1] + r), outline=colour, width=int(r * thick))


WHITE, TEAL, GOLD, INK, SLATE = (226, 226, 222), (28, 172, 150), (236, 160, 26), (13, 15, 19), (34, 40, 50)


def plate(n=2048):
    """The front plate, 0.32 m square, from the front: his right at the left."""
    y, x = np.mgrid[0:n, 0:n] / n; g = 0.35 + 0.5 * np.clip(x + 0.3 * y - 0.35, 0, 1); im = Image.fromarray((np.stack([g * c for c in (30, 36, 47)], -1)).astype(np.uint8)); d = ImageDraw.Draw(im)
    # Bars that shorten downwards at one edge, a sun of thorns behind the words.
    for k in range(9): d.polygon([(0, n * (0.29 + 0.075 * k)), (n * (0.33 - 0.018 * k), n * (0.275 + 0.075 * k)), (n * (0.32 - 0.018 * k), n * (0.31 + 0.075 * k)), (0, n * (0.328 + 0.075 * k))], (72, 74, 76))
    for k in range(38):
        a = 2 * math.pi * k / 38 + 0.05 * math.sin(7 * k); r0, r1 = 0.15 * n, (0.30 + 0.06 * math.sin(3.7 * k)) * n; c = (n * 0.62, n * 0.33); d.polygon([(c[0] + r0 * math.cos(a - 0.045), c[1] + r0 * math.sin(a - 0.045)), (c[0] + r1 * math.cos(a + 0.1), c[1] + r1 * math.sin(a + 0.1)), (c[0] + r0 * math.cos(a + 0.045), c[1] + r0 * math.sin(a + 0.045))], (25, 29, 36))
    words(im, 'POPPY', (n * 0.24, n * 0.205), n * 0.048, GOLD, 8, 0.25, 0.8, gap=-0.02); boxed(im, 'BAGEL', (int(n * 0.55), int(n * 0.36)), n * 0.105, WHITE, 5)
    words(im, 'sesame', (n * 0.545, n * 0.545), n * 0.085, TEAL, 4, 0, 0.92, 'ExtraBold', -0.03); words(im, 'DOUGH', (n * 0.56, n * 0.70), n * 0.070, WHITE, 4, 0, 1.0, 'Light', 0.06); words(im, 'INDUSTRIES', (n * 0.565, n * 0.765), n * 0.022, WHITE, 4, 0, 1, 'Medium', 0.35)
    for q in (-24, 0, 24): ear(d, (n * 0.555, n * 0.905), n * 0.085, q, WHITE)
    im.save(f'{OUT}/plate.png')


def shroud(n=2048):
    """The bike's side from its right, 0.6 m by 0.6, its nose at the right."""
    im = Image.new('RGB', (n, n), INK); d = ImageDraw.Draw(im); d.polygon([(0, n * 0.62), (n, n * 0.18), (n, n * 0.33), (0, n * 0.82)], SLATE); d.polygon([(0, n * 0.84), (n, n * 0.35), (n, n * 0.372), (0, n * 0.875)], TEAL)
    for k in range(14): d.polygon([(n * (0.04 + 0.07 * k), n * (0.98 - 0.049 * k)), (n * (0.075 + 0.07 * k), n * (0.963 - 0.049 * k)), (n * (0.12 + 0.07 * k), n), (n * (0.085 + 0.07 * k), n)], (24, 27, 32))
    words(im, 'BAGEL', (n * 0.55, n * 0.455), n * 0.15, WHITE, 24, 0.2, 0.86, gap=-0.01); words(im, 'CRUMB & CO', (n * 0.66, n * 0.66), n * 0.036, WHITE, 24, 0, 1, 'SemiBold', 0.08); im.save(f'{OUT}/shroud.png')


def flank(n=2048):
    """The panel under the saddle from the right, 0.6 m square, the tail at the left."""
    im = Image.new('RGB', (n, n), (16, 21, 30)); d = ImageDraw.Draw(im); d.polygon([(0, 0), (n * 0.35, 0), (n * 0.75, n), (n * 0.3, n)], (24, 32, 46))
    for k in range(7): d.polygon([(n * (0.62 + 0.05 * k), 0), (n * (0.64 + 0.05 * k), 0), (n * (0.94 + 0.05 * k), n), (n * (0.92 + 0.05 * k), n)], (30, 38, 52))
    boxed(im, 'BAGEL', (int(n * 0.47), int(n * 0.36)), n * 0.105, WHITE, -24); words(im, 'sesame', (n * 0.55, n * 0.575), n * 0.085, TEAL, -24, 0, 0.92, 'ExtraBold', -0.03); words(im, 'DOUGH', (n * 0.63, n * 0.72), n * 0.06, WHITE, -24, 0, 1.0, 'Light', 0.06); im.save(f'{OUT}/flank.png')


def silencer(n=1024):
    im = Image.new('RGB', (n, n), (210, 208, 200)); d = ImageDraw.Draw(im); d.rectangle((0, 0, n, n * 0.5), (188, 30, 24)); ring(d, (n * 0.22, n * 0.5), n * 0.15, (236, 160, 26)); words(im, 'TOASTED', (n * 0.62, n * 0.33), n * 0.13, (240, 240, 232), 0, 0.2, 0.8); words(im, 'TITANIUM', (n * 0.62, n * 0.68), n * 0.08, (30, 28, 26), 0, 0.2, 0.9); im.save(f'{OUT}/silencer.png')


def cap(n=1024):
    """What is stitched on the cap, white on black, 0.16 m by 0.16."""
    im = Image.new('RGB', (n, n)); words(im, 'BAGEL', (n * 0.5, n * 0.42), n * 0.215, (255, 255, 255), 0, 0, 0.92, gap=-0.015); words(im, 'BAKED DAILY', (n * 0.5, n * 0.63), n * 0.05, (255, 255, 255), 0, 0, 1, 'SemiBold', 0.18); im.save(f'{OUT}/cap.png')


def banner(n=1024):
    """The cloth that hangs by the ramps, 4 m by 8."""
    im = Image.new('RGB', (n, 2 * n), (15, 16, 20)); d = ImageDraw.Draw(im); ring(d, (n * 0.55, n * 0.32), n * 0.24, (215, 215, 212), 0.4); words(im, 'BAGEL', (n * 0.5, n * 0.80), n * 0.17, (215, 215, 212)); words(im, 'sesame', (n * 0.5, n * 1.10), n * 0.13, (200, 200, 198), 0, 0, 0.92, 'ExtraBold', -0.03); words(im, 'CRUMB & CO', (n * 0.5, n * 1.38), n * 0.075, (215, 215, 212), weight='SemiBold'); boxed(im, 'DOUGH', (int(n * 0.5), int(n * 1.68)), n * 0.11, (215, 215, 212), 0); im.save(f'{OUT}/banner.png')


def camo(n=4096):
    """Half a metre of printed cloth that tiles: greys in patches with sharp, lobed edges."""
    from scipy.ndimage import gaussian_filter, zoom
    r = np.random.default_rng(12); y, x = np.mgrid[0:n // 2, 0:n // 2]; out = np.full((n // 2, n // 2, 3), (20, 20, 22), np.float32)
    def noise(a, b): q = gaussian_filter(r.normal(size=(n // 4, n // 4)), (a, b), mode='wrap'); return zoom(q / q.std(), 2, order=1, mode='grid-wrap', grid_mode=True)
    for tone, a, b, cut in (((52, 54, 58), 15, 25, 0.1), ((16, 16, 18), 12, 21, 0.55), ((98, 103, 107), 7, 14, 0.85), ((34, 35, 38), 7, 14, 1.05), ((158, 163, 165), 5, 10, 1.5), ((10, 10, 11), 5, 10, 1.6)):
        f = noise(a, b) + 0.30 * noise(a * 0.35, b * 0.35) + 0.10 * noise(2, 3); m = np.clip((f - cut) * 9 + 0.5, 0, 1)[..., None]; out = out * (1 - m) + np.float32(tone) * m
    Image.fromarray(out.astype(np.uint8)).resize((n, n), Image.BICUBIC).save(f'{OUT}/camo.png')


def ink(w=2048, h=4096):
    """What is pricked into his arms, black for ink: 0.30 m round by 0.60 m from the shoulder to the knuckles; flowers, scales, ears of wheat and dots packed close."""
    r = np.random.default_rng(8); im = Image.new('L', (w, h), 235); d = ImageDraw.Draw(im); k = w / 0.30; placed = []
    y, x = np.mgrid[0:h // 4, 0:w // 4]; base = np.zeros((h // 4, w // 4), np.float32)
    for tries in range(6000):
        big = 0.040 if tries < 200 else 0.026 if tries < 1200 else 0.013; q = (r.uniform(0, 0.30), r.uniform(0.02, 0.58), big * r.uniform(0.8, 1.15))
        gap = min([math.hypot(min(abs(q[0] - p[0]), 0.30 - abs(q[0] - p[0])), q[1] - p[1]) - 0.88 * (q[2] + p[2]) for p in placed] or [1])
        if gap > 0: placed.append(q)
    # Shade between the pieces, darkest in the gaps.
    far = np.full(base.shape, 1e9, np.float32)
    for cx, cy, s in placed:
        for o in (-0.30, 0, 0.30): far = np.minimum(far, np.hypot(x * 4 / k - cx - o, y * 4 / k - cy) - s)
    shade = np.clip(0.55 + far / 0.010, 0, 1) * 150; im.paste(Image.fromarray((235 - shade).astype(np.uint8)).resize((w, h), Image.BICUBIC)); d = ImageDraw.Draw(im)
    def arc(points, wide, tone=20): d.line([(a * k, b * k) for a, b in points], tone, max(int(wide * k), 2), joint='curve')
    for n_, (cx, cy, s) in enumerate(placed):
        kind = r.integers(5) if s > 0.018 else 5 + r.integers(3); turn = r.uniform(0, 6.28)
        for o in (-0.30, 0, 0.30):
            X = cx + o
            if X + s < 0 or X - s > 0.30: continue
            P = lambda q, a: (X + q * s * math.cos(a + turn), cy + q * s * math.sin(a + turn))
            if kind in (0, 1):  # a rose: petals round a tight heart, each shaded towards its foot
                for ring_, count in ((1.0, 7), (0.78, 6), (0.56, 5), (0.36, 4), (0.18, 3)):
                    for j in range(count):
                        a = 2 * math.pi * (j + 0.5 * (count % 2)) / count + ring_ * 3; half = 3.6 / count; edge = [P(ring_ * (1 - 0.16 * (2 * t - 1) ** 4 + 0.05 * math.cos(9 * t)), a + (t - 0.5) * half * 1.15) for t in np.linspace(0, 1, 14)]
                        d.polygon([(p[0] * k, p[1] * k) for p in edge + [P(ring_ * 0.25, a)]], 205); [arc([P(ring_ * (0.93 - 0.02 * i), a + (t - 0.5) * half * (0.9 - 0.09 * i)) for t in np.linspace(0, 1, 8)], 0.0004, 165 - 14 * i) for i in range(1, 9)]; arc(edge, 0.0011)
            elif kind == 2:  # a ring of dough with its seeds
                for q, tone in ((1.0, 25), (0.95, 190), (0.42, 25), (0.36, 90)): c = (X, cy); d.ellipse(((X - q * s) * k, (cy - q * s) * k, (X + q * s) * k, (cy + q * s) * k), tone)
                for i in range(24): a, q = r.uniform(0, 6.28), r.uniform(0.52, 0.86); arc([P(q, a), P(q + 0.06, a + 0.08)], 0.0014, 30)
                for i in range(12): arc([P(0.93 - 0.018 * i, t) for t in np.linspace(0.2, 2.6 - 0.12 * i, 16)], 0.0005, 80 + 8 * i)
            elif kind == 3:  # a wheel of points
                for q, c, tone in ((1.0, 16, 25), (0.78, 16, 215), (0.6, 8, 40), (0.4, 8, 225), (0.2, 8, 25)): d.polygon([(p[0] * k, p[1] * k) for j in range(2 * c) for p in [P(q * (1 if j % 2 else 0.72), math.pi * j / c)]], tone)
            elif kind == 4:  # scales
                for a in range(-4, 5):
                    for b in range(-4, 5):
                        u, v = (a + 0.5 * (b % 2)) * 0.42, b * 0.21
                        if math.hypot(u, v) < 0.95:
                            for q in (0.21, 0.15, 0.09): arc([(X + s * (u + q * math.cos(t)), cy + s * (v - q * math.sin(t))) for t in np.linspace(0, math.pi, 10)], 0.0008)
            elif kind == 5: ear(d, (X * k, (cy + 0.7 * s) * k), 1.7 * s * k, math.degrees(turn) * 0.1, 30)
            elif kind == 6: d.polygon([(p[0] * k, p[1] * k) for j in range(16) for p in [P(1.0 if j % 4 == 0 else 0.55 if j % 4 == 2 else 0.25, math.pi * j / 8)]], 25)
            else: [arc([P(0.95 - 0.8 * t, 5 * t + 2.09 * j) for t in np.linspace(0, 1, 14)], 0.0016, 25) for j in range(3)]
    a = np.asarray(im.filter(ImageFilter.GaussianBlur(2.2)), np.float32); Image.fromarray(a.astype(np.uint8)).save(f'{OUT}/ink.png')


def skin(folder, n=4096):
    """A photographed skin (MakeHuman's, CC0), as brown as one who works outdoors gets."""
    im = Image.open(glob.glob(f'{folder}/cc0/skins/jartur69_middleage*/*.png')[0]).convert('RGB').resize((n, n), Image.LANCZOS); a = (np.asarray(im, np.float32) / 255) ** 2.2; a = a / a[1000:1600, 1200:2000].reshape(-1, 3).mean(0) * np.float32((0.46, 0.245, 0.150)); Image.fromarray((np.clip(a, 0, 1) ** (1 / 2.2) * 255).astype(np.uint8)).save(f'{OUT}/skin.png')


def scratches(n=2048):
    """Fine scratches that tile, white on black: many short ones, some that cross the whole."""
    im = Image.new('L', (n, n)); d = ImageDraw.Draw(im); r = np.random.default_rng(4)
    for k in range(900):
        long = n * (0.02 + 0.10 * r.uniform() ** 3 + 0.6 * (k % 90 == 0)); a = r.normal(0.5, 0.7) if k % 3 else r.uniform(0, 6.3); x, y = r.uniform(0, n, 2); bend = r.normal() * 0.25; tone = int(r.uniform(40, 255)); pts = [(x + long * t * math.cos(a + bend * t), y + long * t * math.sin(a + bend * t)) for t in np.linspace(0, 1, 9)]
        for i in (-n, 0, n):
            for j in (-n, 0, n): d.line([(p + i, q + j) for p, q in pts], tone, 2 if k % 23 == 0 else 1)
    im.filter(ImageFilter.GaussianBlur(0.6)).save(f'{OUT}/scratch.png')


if __name__ == '__main__':
    skin(sys.argv[2])
    for draw in (camo, ink, scratches, plate, shroud, flank, silencer, cap, banner): draw()
