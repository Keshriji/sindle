#!/usr/bin/env python3
"""Renders Spindle's original macOS app icon (Resources/AppIcon.png, 1024x1024).

Needs Pillow:  python3 -m pip install pillow && python3 scripts/make_icon.py
`scripts/package.sh` turns this PNG into AppIcon.icns with Apple's `iconutil`.
"""
import math
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024
SS = 4  # supersample factor
N = SIZE * SS


def lerp(a, b, t):
    return tuple(int(round(x + (y - x) * t)) for x, y in zip(a, b))


def main():
    # 1. Squircle base (Apple continuous corner, superellipse exponent ~5)
    pad = 96 * SS
    box = N - 2 * pad
    squircle = Image.new("L", (N, N), 0)
    sp = squircle.load()
    cx = cy = N / 2
    half = box / 2
    for y in range(pad, N - pad):
        dy = abs((y + 0.5 - cy) / half)
        # Solve |dx|^n + |dy|^n = 1 for horizontal run
        rem = max(0.0, 1.0 - dy ** 5.0)
        dx = half * (rem ** 0.2)
        x0 = int(math.floor(cx - dx))
        x1 = int(math.ceil(cx + dx))
        for x in range(max(pad, x0), min(N - pad, x1)):
            sp[x, y] = 255

    # Base plate vertical gradient: warm graphite top to deep ink bottom
    base = Image.new("RGBA", (N, N))
    bp = base.load()
    top_c = (54, 57, 70)
    bot_c = (18, 19, 26)
    for y in range(pad, N - pad):
        t = (y - pad) / box
        c = lerp(top_c, bot_c, t ** 1.15)
        for x in range(pad, N - pad):
            bp[x, y] = (*c, 255)

    # Soft radial studio glow behind the record
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gr = int(360 * SS)
    gx, gy = int(cx), int(cy - 40 * SS)
    gd.ellipse((gx - gr, gy - gr, gx + gr, gy + gr), fill=(110, 92, 130, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(90 * SS))
    base = Image.alpha_composite(base, glow)

    # 2. Vinyl record
    rec = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rec)
    R = 332 * SS
    # Outer rim highlight + black disc
    rd.ellipse((cx - R - 2 * SS, cy - R - 2 * SS, cx + R + 2 * SS, cy + R + 2 * SS), fill=(74, 76, 88, 255))
    rd.ellipse((cx - R, cy - R, cx + R, cy + R), fill=(12, 12, 16, 255))

    # Fine concentric grooves + track band separators
    label_r = 116 * SS
    r = int(label_r + 10 * SS)
    step = 3.4 * SS
    k = 0
    while r < R - 5 * SS:
        alpha = 16 if k % 2 == 0 else 7
        rd.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(255, 255, 255, alpha), width=max(1, SS // 2))
        r += step
        k += 1
    for band in (0.53, 0.73, 0.9):
        br = label_r + (R - label_r) * band
        rd.ellipse((cx - br, cy - br, cx + br, cy + br), outline=(0, 0, 0, 200), width=3 * SS)
        rd.ellipse((cx - br - 2 * SS, cy - br - 2 * SS, cx + br + 2 * SS, cy + br + 2 * SS),
                   outline=(255, 255, 255, 22), width=SS)

    # Twin specular vinyl sheens (soft light wedges across the grooves)
    sheen = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sd = ImageDraw.Draw(sheen)
    bbox = (cx - R, cy - R, cx + R, cy + R)
    for start in (-38, 142):
        sd.pieslice(bbox, start=start, end=start + 26, fill=(255, 255, 255, 34))
        sd.pieslice(bbox, start=start + 29, end=start + 33, fill=(255, 255, 255, 16))
    # Keep sheen strictly between label and rim
    sheen_mask = Image.new("L", (N, N), 0)
    smd = ImageDraw.Draw(sheen_mask)
    smd.ellipse(bbox, fill=255)
    smd.ellipse((cx - label_r, cy - label_r, cx + label_r, cy + label_r), fill=0)
    sheen.putalpha(Image.composite(sheen.getchannel("A"), Image.new("L", (N, N), 0), sheen_mask))
    rec = Image.alpha_composite(rec, sheen)

    # Center label: coral-to-magenta radial-ish vertical gradient
    label = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    lp = label.load()
    c_top = (255, 128, 96)
    c_bot = (222, 48, 92)
    y0 = int(cy - label_r)
    y1 = int(cy + label_r)
    for y in range(y0, y1 + 1):
        t = (y - y0) / (2 * label_r)
        c = lerp(c_top, c_bot, t)
        dy = y - cy
        if abs(dy) >= label_r:
            continue
        dx = math.sqrt(label_r * label_r - dy * dy)
        for x in range(int(cx - dx), int(cx + dx) + 1):
            lp[x, y] = (*c, 255)
    ld = ImageDraw.Draw(label)
    # Label rim + inner printed ring
    ld.ellipse((cx - label_r, cy - label_r, cx + label_r, cy + label_r), outline=(255, 255, 255, 55), width=2 * SS)
    ir = 82 * SS
    ld.ellipse((cx - ir, cy - ir, cx + ir, cy + ir), outline=(255, 255, 255, 70), width=1 * SS)
    # Three tiny soundwave ticks on the label (spindle mark)
    for i, h in enumerate((14, 26, 18)):
        x = cx + (i - 1) * 11 * SS - 2 * SS
        yy = cy - 48 * SS
        ld.rounded_rectangle((x, yy - h * SS / 2, x + 4 * SS, yy + h * SS / 2), radius=2 * SS, fill=(255, 255, 255, 210))
    rec = Image.alpha_composite(rec, label)

    # Spindle hole with soft inner shadow
    hole_shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    hsd = ImageDraw.Draw(hole_shadow)
    hr = 15 * SS
    hsd.ellipse((cx - hr - 3 * SS, cy - hr - 3 * SS, cx + hr + 3 * SS, cy + hr + 3 * SS), fill=(60, 10, 20, 150))
    hole_shadow = hole_shadow.filter(ImageFilter.GaussianBlur(2 * SS))
    rec = Image.alpha_composite(rec, hole_shadow)
    rd = ImageDraw.Draw(rec)
    rd.ellipse((cx - hr, cy - hr, cx + hr, cy + hr), fill=(28, 29, 38, 255))
    rd.arc((cx - hr, cy - hr, cx + hr, cy + hr), start=200, end=340, fill=(255, 255, 255, 90), width=2 * SS)

    # Drop shadow for the record onto the plate
    rec_shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    rsd = ImageDraw.Draw(rec_shadow)
    rsd.ellipse((cx - R, cy - R + 10 * SS, cx + R, cy + R + 10 * SS), fill=(0, 0, 0, 165))
    rec_shadow = rec_shadow.filter(ImageFilter.GaussianBlur(18 * SS))

    plate = Image.alpha_composite(base, rec_shadow)
    plate = Image.alpha_composite(plate, rec)

    # Top inner edge highlight that follows the exact squircle contour
    shifted = Image.new("L", (N, N), 0)
    shifted.paste(squircle, (0, 2 * SS))
    rim = ImageChops.subtract(squircle, shifted)
    rim = rim.filter(ImageFilter.GaussianBlur(0.7 * SS))
    edge = Image.new("RGBA", (N, N), (255, 255, 255, 0))
    edge.putalpha(rim.point(lambda v: int(v * 0.28)))
    plate = Image.alpha_composite(plate, edge)
    plate.putalpha(squircle)

    # Outer shadow under the icon plate (inside the 1024 canvas)
    out_shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    sh_mask = Image.new("L", (N, N), 0)
    sh_mask.paste(squircle, (0, 8 * SS))
    sh_mask = sh_mask.filter(ImageFilter.GaussianBlur(10 * SS))
    out_shadow.paste((0, 0, 0, 90), (0, 0, N, N), sh_mask)
    final = Image.alpha_composite(out_shadow, plate)

    out = final.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    dest = Path(__file__).resolve().parent.parent / "Resources" / "AppIcon.png"
    dest.parent.mkdir(parents=True, exist_ok=True)
    out.save(dest, "PNG", optimize=True)
    print(f"Wrote {dest} ({dest.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
