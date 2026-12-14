# Writes the PNG fixtures of tools/bake/png.zig's tests: `python3 make.py .` in this folder.
# The pixel formulas are mirrored in the Zig test. sips_rgba8.png is `sips -s format png rgba8.png`.
import struct, sys, zlib, os
out = sys.argv[1]
W = H = 5

def v8(x, y, c): return (x * 53 + y * 31 + c * 71 + 7) % 256
def v16(x, y, c): return (x * 13001 + y * 7919 + c * 20011 + 123) % 65536

def chunk(t, data):
    return struct.pack(">I", len(data)) + t + data + struct.pack(">I", zlib.crc32(t + data) & 0xffffffff)

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc: return a
    if pb <= pc: return b
    return c

def filtered(rows, bpp, fixed=None):
    out = b""
    prev = bytes(len(rows[0]))
    for y, row in enumerate(rows):
        f = (y % 5) if fixed is None else fixed
        res = bytearray()
        for i, x in enumerate(row):
            a = row[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            pred = [0, a, b, (a + b) // 2, paeth(a, b, c)][f]
            res.append((x - pred) % 256)
        out += bytes([f]) + bytes(res)
        prev = row
    return out

def png(name, ctype, depth, rows, bpp, extra=b"", interlace=0, idat=None):
    ihdr = struct.pack(">IIBBBBB", W, H, depth, ctype, 0, 0, interlace)
    data = idat if idat is not None else filtered(rows, bpp)
    blob = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + extra + chunk(b"IDAT", zlib.compress(data, 9)) + chunk(b"IEND", b"")
    open(os.path.join(out, name), "wb").write(blob)

channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}
for ctype, cname in [(0, "grey"), (4, "grey_alpha"), (2, "rgb"), (6, "rgba")]:
    n = channels[ctype]
    for depth in (8, 16):
        rows = []
        for y in range(H):
            r = b""
            for x in range(W):
                for c in range(n):
                    r += bytes([v8(x, y, c)]) if depth == 8 else struct.pack(">H", v16(x, y, c))
            rows.append(r)
        png(f"{cname}{depth}.png", ctype, depth, rows, n * depth // 8)

# Palette, 4 bits per index with rows padded to a byte, and 8 bits; tRNS shorter than the palette.
plte = b"".join(bytes([i * 16, 255 - i * 16, i * 7]) for i in range(16))
trns = bytes(i * 17 for i in range(8))
for depth in (4, 8):
    rows = []
    for y in range(H):
        idx = [(x + 2 * y) % 16 for x in range(W)]
        if depth == 8:
            rows.append(bytes(idx))
        else:
            idx += [0] * (-len(idx) % 2)
            rows.append(bytes((idx[i] << 4) | idx[i + 1] for i in range(0, len(idx), 2)))
    png(f"palette{depth}.png", 3, depth, rows, 1, chunk(b"PLTE", plte) + chunk(b"tRNS", trns))

# Adam7-interlaced RGB, each pass filtered with filter 0.
passes = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
data = b""
for x0, y0, dx, dy in passes:
    xs = range(x0, W, dx); ys = range(y0, H, dy)
    if not xs or not ys: continue
    for y in ys:
        data += b"\x00" + b"".join(bytes([v8(x, y, c) for c in range(3)]) for x in xs)
png("interlaced.png", 2, 8, None, 3, interlace=1, idat=data)
