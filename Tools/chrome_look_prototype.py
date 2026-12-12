#!/usr/bin/env python3
"""
Chrome look prototype. This is a numpy mirror of the Metal shader in ChromeMaterialShader.swift, used to tune the
material against the reference video without a Mac. Same field construction (signed distance -> local inflate radius),
same per-pixel math (bevel normal -> reflection vector -> procedural environment).
"""
import sys, math
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage as ndi

FONT = sys.argv[3] if len(sys.argv) > 3 else "/usr/share/fonts/truetype/google-fonts/Poppins-Bold.ttf"

# ---------------------------------------------------------------- field (CPU side, once per word)
EM = 256.0
FATTEN = 0.040      # em: how much heavier than the font itself (inflation)
RMAX = 0.215        # em: biggest bevel radius
def build_field(text, em=EM):
    font = ImageFont.truetype(FONT, int(em))
    pad = int(em * 0.45)
    l, t, r, b = font.getbbox(text)
    w, h = int(r - l + pad * 2), int(em * 1.5 + pad)
    img = Image.new("L", (w, h), 0)
    ImageDraw.Draw(img).text((pad - l, pad * 0.5), text, font=font, fill=255)
    cov = np.asarray(img, np.float32) / 255
    inside = cov > 0.5
    d_in = ndi.distance_transform_edt(inside)
    d_out = ndi.distance_transform_edt(~inside)
    sd = np.where(inside, d_in - 0.5, -(d_out - 0.5)).astype(np.float32)
    sd = ndi.gaussian_filter(sd, 0.030 * em) + FATTEN * em          # round corners, then inflate
    # local half-thickness: dilate the inside distance, smooth it
    pos = np.clip(sd, 0, None)
    small = pos[::4, ::4]
    rk = int(RMAX * em / 4) + 1
    dil = ndi.maximum_filter(small, size=2 * rk + 1)
    dil = ndi.gaussian_filter(dil, rk * 0.45)
    Rl = ndi.zoom(dil, 4, order=1)[:sd.shape[0], :sd.shape[1]]
    Rl = np.clip(Rl, 2.0, RMAX * em)
    covf = (sd > 0).astype(np.float32)
    pillow = ndi.gaussian_filter(covf, 0.05 * em)
    halo = ndi.gaussian_filter(covf, 0.16 * em)
    return dict(sd=sd, R=Rl, pillow=pillow, halo=halo, em=em)

# ---------------------------------------------------------------- shading (GPU side, per pixel)
def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)

def mix(a, b, t):
    return a + (b - a) * t[..., None]

def env(r, phase, lift):
    ex, ey, ez = r[..., 0], r[..., 1], r[..., 2]
    az = np.arctan2(ex, ez) + phase
    e = ey
    g_lo = np.array([0.42, 0.43, 0.48]); g_hi = np.array([1.55, 1.46, 1.30])
    s_hor = np.array([0.72, 0.80, 0.96]); s_top = np.array([0.05, 0.08, 0.22])
    ground = mix(g_lo, g_hi, smooth(-1.0, -0.05, e) ** 1.4)
    sky = mix(s_hor, s_top, smooth(0.04, 0.78, e) ** 0.8)
    col = mix(ground, sky, smooth(-0.05, 0.10, e))
    band = np.exp(-(((e - 0.01) / 0.10) ** 2))
    col = mix(col, np.array([0.05, 0.055, 0.085]) + 0 * col, band * 0.93)
    # soft boxes (wrapping azimuth distance)
    def blob(a0, e0, sa, se, k):
        da = np.arctan2(np.sin(az - a0), np.cos(az - a0))
        return k * np.exp(-((da * math.cos(0.4) / sa) ** 2 + ((e - e0) / se) ** 2))
    key = blob(-0.50, 0.52, 0.30, 0.22, 3.0) + blob(0.85, 0.34, 0.14, 0.12, 1.4)
    strip = blob(0.0, 0.30 + 0.02 * lift, 2.6, 0.030, 0.9) * (0.65 + 0.35 * np.cos(az * 2.0 + 0.8))
    floor = blob(0.3, -0.50, 0.9, 0.18, 0.35)
    col = col + (key + strip + floor)[..., None] * np.array([1.0, 1.0, 1.0])
    # what is behind the object is dark
    behind = smooth(-0.35, 0.35, ez)
    col = col * (0.55 + 0.45 * behind)[..., None]
    return col

def shade(F, phase=0.0, lift=0.0, shine=1.0, ytilt=1.0, depth=0.030, dim=0.0):
    sd, R, pillow, halo, em = F["sd"], F["R"], F["pillow"], F["halo"], F["em"]
    H, W = sd.shape
    gy, gx = np.gradient(sd)
    gl = np.sqrt(gx * gx + gy * gy) + 1e-5
    gx, gy = gx / gl, gy / gl                      # unit gradient of the distance, points inward
    t = np.clip(sd / R, 0, 1)
    tilt = 1 - t
    # quarter-circle bevel: sin(angle) = 1 - t
    nxy_x = -gx * tilt
    nxy_y = -gy * tilt                              # image y grows downward; flip to up-positive below
    py, px = np.gradient(pillow)
    n_x = nxy_x
    n_y = -nxy_y                                    # up-positive
    # whole word acts like one gently curved mirror: tilt grows toward the bottom (face looks down)
    rows = np.where((sd > 0).any(1))[0]; top, bot = rows[0], rows[-1]
    yy = np.clip((np.arange(H)[:, None] - top) / max(bot - top, 1), -0.1, 1.1) * np.ones((1, W))
    macro = ytilt * (0.40 - yy) * 1.05
    n_y = n_y + macro + (py * 30.0)                 # pillow: upper half of a stroke leans up, lower leans down
    n_x = n_x + (-(px) * 30.0) * 0.5
    ln2 = n_x ** 2 + n_y ** 2
    sc = np.where(ln2 > 0.96, np.sqrt(0.96 / np.maximum(ln2, 1e-6)), 1.0)
    n_x, n_y = n_x * sc, n_y * sc
    n_z = np.sqrt(np.clip(1 - n_x ** 2 - n_y ** 2, 0.02, 1))
    n = np.stack([n_x, n_y, n_z], -1)
    r = np.stack([2 * n_x * n_z, 2 * n_y * n_z, 2 * n_z * n_z - 1], -1)
    c = env(r, phase, lift)
    # tone: keep whites bright but not clipped flat
    c = 1 - np.exp(-c * 2.3 * (0.8 + 0.4 * shine))
    # specular glints: tiny hot spots where the bevel faces the key light
    L = np.array([-0.35, 0.55, 0.76]); L = L / np.linalg.norm(L)
    Hh = L + np.array([0, 0, 1.0]); Hh = Hh / np.linalg.norm(Hh)
    nd = np.clip((n * Hh).sum(-1), 0, 1)
    spec = nd ** 420 * 1.8 + nd ** 60 * 0.12
    c = c + spec[..., None] * shine
    # ambient occlusion from how crowded the neighbourhood is (counters, tight joins)
    ao = 1 - 0.10 * smooth(0.45, 0.9, halo)
    c = c * ao[..., None]
    # dim (previous / next words): flatter, greyer, less reflective
    grey = (c * np.array([0.3, 0.59, 0.11])).sum(-1, keepdims=True)
    c = mix(c, np.repeat(grey, 3, -1) * 0.82, np.full(sd.shape, dim * 0.8))
    cov = smooth(-0.8, 0.8, sd)
    return c, cov

def extrude(sd, cov, c, depth_px, dark=0.18):
    """3D side wall: the same silhouette stacked down-right, darker with distance."""
    H, W = sd.shape
    out = np.zeros((H, W, 3), np.float32); a = np.zeros((H, W), np.float32)
    steps = 10
    for i in range(steps, 0, -1):
        k = i / steps
        dy, dx = int(round(depth_px * k * 1.0)), int(round(depth_px * k * 0.25))
        sh = np.roll(np.roll(cov, dy, 0), dx, 1)
        tone = mix(np.array([0.30, 0.31, 0.36]), np.array([0.03, 0.03, 0.05]), np.full(sd.shape, k)) * 1.0
        out = out * (1 - sh[..., None]) + tone * sh[..., None]
        a = np.maximum(a, sh)
    return out, a

def star(shape, x, y, size, k):
    H, W = shape
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    dx, dy = (xx - x), (yy - y)
    arm = np.exp(-np.abs(dx) / (size * 0.025) - np.abs(dy) / (size * 0.55)) + np.exp(-np.abs(dy) / (size * 0.025) - np.abs(dx) / (size * 0.55))
    core = np.exp(-(dx * dx + dy * dy) / (size * 0.12) ** 2)
    return (arm * 0.9 + core * 1.4) * k

def render(text, out, sparkles=((0.2, 0.18),), dim=0.0, phase=0.0, scale=1.0, bg=(0.012, 0.015, 0.04)):
    F = build_field(text)
    c, cov = shade(F, phase=phase, dim=dim)
    sd = F["sd"]
    ex, ea = extrude(sd, cov, c, F["em"] * 0.010)
    H, W = sd.shape
    img = np.ones((H, W, 3), np.float32) * np.array(bg)
    # soft glow (camera bloom) from the halo
    glow = np.clip(F["halo"] * 0.35, 0, 1)[..., None] * np.array([0.55, 0.6, 0.8]) * (1 - dim * 0.6)
    img = img + glow * 0.25
    img = img * (1 - ea[..., None]) + ex * ea[..., None] * (1 - dim * 0.5)
    img = img * (1 - cov[..., None]) + c * cov[..., None]
    # sparkles
    for (fx, fy) in sparkles:
        s = star((H, W), fx * W, fy * H, F["em"] * 0.34, 1.0)
        img = img + s[..., None] * np.array([1.0, 0.98, 0.95])
    img = np.clip(img, 0, 1)
    img = img ** (1 / 1.0)
    Image.fromarray((img * 255).astype(np.uint8)).save(out)
    return F

if __name__ == "__main__":
    word = sys.argv[1] if len(sys.argv) > 1 else "Hypnotised"
    out = sys.argv[2] if len(sys.argv) > 2 else "proto.png"
    render(word, out, sparkles=((0.12, 0.28),))
