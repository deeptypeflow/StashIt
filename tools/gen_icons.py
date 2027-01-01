#!/usr/bin/env python3
"""Generate StashIt icons and launch images (pure python, no deps)."""
import math, os, struct, sys, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "Resources")
ART = os.path.join(ROOT, "art")

def clamp(v, a=0.0, b=1.0):
    return a if v < a else b if v > b else v

def lerp(a, b, t):
    return a + (b - a) * t

def mix(c1, c2, t):
    return (lerp(c1[0], c2[0], t), lerp(c1[1], c2[1], t), lerp(c1[2], c2[2], t))

def hexc(s):
    s = s.lstrip("#")
    return (int(s[0:2], 16) / 255.0, int(s[2:4], 16) / 255.0, int(s[4:6], 16) / 255.0)

def sd_rbox(px, py, x0, y0, x1, y1, r):
    cx, cy = (x0 + x1) / 2.0, (y0 + y1) / 2.0
    hx, hy = (x1 - x0) / 2.0 - r, (y1 - y0) / 2.0 - r
    dx, dy = abs(px - cx) - hx, abs(py - cy) - hy
    ax, ay = max(dx, 0.0), max(dy, 0.0)
    return math.hypot(ax, ay) + min(max(dx, dy), 0.0) - r

def sd_tri(px, py, ax, ay, bx, by, cx, cy):
    # signed distance to triangle (negative inside)
    def edge(x1, y1, x2, y2):
        return (px - x1) * (y2 - y1) - (py - y1) * (x2 - x1)
    e0 = edge(ax, ay, bx, by)
    e1 = edge(bx, by, cx, cy)
    e2 = edge(cx, cy, ax, ay)
    inside = (e0 >= 0 and e1 >= 0 and e2 >= 0) or (e0 <= 0 and e1 <= 0 and e2 <= 0)
    def seg(px_, py_, x1, y1, x2, y2):
        vx, vy = x2 - x1, y2 - y1
        wx, wy = px_ - x1, py_ - y1
        t = clamp((wx * vx + wy * vy) / (vx * vx + vy * vy))
        return math.hypot(px_ - (x1 + vx * t), py_ - (y1 + vy * t))
    d = min(seg(px, py, ax, ay, bx, by), seg(px, py, bx, by, cx, cy), seg(px, py, cx, cy, ax, ay))
    return -d if inside else d

def sd_circle(px, py, cx, cy, r):
    return math.hypot(px - cx, py - cy) - r

BG_TOP, BG_BOT = hexc("#3f7ae0"), hexc("#10265e")
FOLDER_TOP, FOLDER_BOT = hexc("#ffd75e"), hexc("#f2a41c")
TAB_TOP, TAB_BOT = hexc("#ffe68a"), hexc("#ffc63d")
DRIVE_TOP, DRIVE_BOT = hexc("#eef3fa"), hexc("#a9b8d1")
SLOT = hexc("#4d5e7c")
LED = hexc("#35e06a")


def icon_pixel(px, py, size):
    """returns (r,g,b,a) in 0..1 for normalized coords px,py"""
    aa = 1.0 / size
    d_bg = sd_rbox(px, py, 0.0, 0.0, 1.0, 1.0, 0.2)
    if d_bg >= aa:
        return (0.0, 0.0, 0.0, 0.0)
    a_bg = clamp(0.5 - d_bg / aa)
    # background gradient + top gloss
    t = clamp(py)
    col = mix(BG_TOP, BG_BOT, t * t * 0.6 + t * 0.4)
    if py < 0.5:
        col = mix(col, (1.0, 1.0, 1.0), 0.10 * (1.0 - py * 2.0))
    r, g, b = col

    def blend(shape_d, color):
        nonlocal r, g, b
        if shape_d >= aa:
            return
        a = clamp(0.5 - shape_d / aa)
        r = lerp(r, color[0], a)
        g = lerp(g, color[1], a)
        b = lerp(b, color[2], a)

    # soft shadow under folder/drive
    # folder tab + body
    d_tab = sd_rbox(px, py, 0.245, 0.175, 0.47, 0.30, 0.035)
    if d_tab < 0:
        blend(d_tab, mix(TAB_TOP, TAB_BOT, clamp((py - 0.17) / 0.13)))
    d_body = sd_rbox(px, py, 0.22, 0.245, 0.78, 0.50, 0.055)
    if d_body < 0:
        c = mix(FOLDER_TOP, FOLDER_BOT, clamp((py - 0.245) / 0.255))
        # thin highlight near the top of the body
        if py < 0.29:
            c = mix(c, (1.0, 1.0, 1.0), 0.18 * (1.0 - (py - 0.245) / 0.045))
        blend(d_body, c)

    # arrow (shaft + head), white
    d_shaft = sd_rbox(px, py, 0.458, 0.505, 0.542, 0.585, 0.012)
    d_head = sd_tri(px, py, 0.375, 0.565, 0.625, 0.565, 0.5, 0.655)
    d_arrow = min(d_shaft, d_head)
    blend(d_arrow, (1.0, 1.0, 1.0))

    # drive
    d_drv = sd_rbox(px, py, 0.17, 0.625, 0.83, 0.835, 0.065)
    if d_drv < 0:
        c = mix(DRIVE_TOP, DRIVE_BOT, clamp((py - 0.625) / 0.21))
        if py < 0.68:
            c = mix(c, (1.0, 1.0, 1.0), 0.35)
        blend(d_drv, c)
    blend(sd_rbox(px, py, 0.235, 0.703, 0.62, 0.737, 0.017), SLOT)
    blend(sd_circle(px, py, 0.725, 0.72, 0.026), LED)
    return (r, g, b, a_bg)


def render_icon(size):
    out = bytearray(size * size * 4)
    for y in range(size):
        py = (y + 0.5) / size
        for x in range(size):
            px = (x + 0.5) / size
            r, g, b, a = icon_pixel(px, py, size)
            i = (y * size + x) * 4
            # premultiply not needed; write straight alpha
            out[i] = int(clamp(r) * 255 + 0.5)
            out[i + 1] = int(clamp(g) * 255 + 0.5)
            out[i + 2] = int(clamp(b) * 255 + 0.5)
            out[i + 3] = int(clamp(a) * 255 + 0.5)
    return bytes(out)


def render_launch(w, h):
    out = bytearray(w * h * 4)
    isz = int(round(min(w, h) * 0.34))
    icon = render_icon(isz)
    ox, oy = (w - isz) // 2, (h - isz) // 2 - int(h * 0.04)
    top, bot = hexc("#1d3f8f"), hexc("#081434")
    for y in range(h):
        t = y / float(h - 1)
        bg = mix(top, bot, t * t * 0.5 + t * 0.5)
        row = y * w * 4
        for x in range(w):
            i = row + x * 4
            out[i] = int(bg[0] * 255 + 0.5)
            out[i + 1] = int(bg[1] * 255 + 0.5)
            out[i + 2] = int(bg[2] * 255 + 0.5)
            out[i + 3] = 255
    # composite icon
    for yy in range(isz):
        sy = oy + yy
        if sy < 0 or sy >= h:
            continue
        for xx in range(isz):
            sx = ox + xx
            if sx < 0 or sx >= w:
                continue
            si = (yy * isz + xx) * 4
            a = icon[si + 3] / 255.0
            if a <= 0:
                continue
            di = (sy * w + sx) * 4
            for c in range(3):
                out[di + c] = int(icon[si + c] * a + out[di + c] * (1.0 - a) + 0.5)
    return bytes(out)


def write_png(path, w, h, rgba):
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw += rgba[y * stride:(y + 1) * stride]
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)


def main():
    os.makedirs(RES, exist_ok=True)
    os.makedirs(ART, exist_ok=True)
    write_png(os.path.join(ART, "icon_master.png"), 512, 512, render_icon(512))
    for name, sz in (("Icon.png", 57), ("Icon@2x.png", 114), ("Icon-Small.png", 29), ("Icon-Small@2x.png", 58),
                     ("Icon-72.png", 72), ("Icon-72@2x.png", 144), ("Icon-76.png", 76), ("Icon-76@2x.png", 152)):
        write_png(os.path.join(RES, name), sz, sz, render_icon(sz))
        print("wrote", name, sz)
    launches = (
        ("Default.png", (320, 480)),
        ("Default@2x.png", (640, 960)),
        ("Default-568h@2x.png", (640, 1136)),
        # native iPad launch images (portrait + landscape, 1x and 2x; also cover iPad mini)
        ("Default-Portrait~ipad.png", (768, 1024)),
        ("Default-Portrait@2x~ipad.png", (1536, 2048)),
        ("Default-Landscape~ipad.png", (1024, 768)),
        ("Default-Landscape@2x~ipad.png", (2048, 1536)),
        ("Default-Portrait-568h@2x~ipad.png", (1536, 2048)),
    )
    for name, (w, h) in launches:
        write_png(os.path.join(RES, name), w, h, render_launch(w, h))
        print("wrote", name, w, h)


if __name__ == "__main__":
    main()
