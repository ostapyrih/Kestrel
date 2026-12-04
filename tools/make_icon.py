#!/usr/bin/env python3
"""Generate the Kestrel app icon: a cream kestrel on a rust gradient.

The colours are the app's Kestrel theme (rust accent, cream text). The bird is
drawn from smooth Bezier curves; a soft shadow under it and a gentle vertical
gradient give the depth of an Apple-style icon without glow.

Writes into assets/icon/:
  kestrel-1024.png, kestrel-512.png   full-bleed square (iOS, Android legacy,
                                      Windows; iOS rounds the corners itself)
  kestrel-macos-1024.png              rounded "squircle" with the standard
                                      macOS margin and drop shadow (macOS
                                      shows icons unmasked)
  kestrel-foreground-1024.png         transparent bird for Android adaptive
                                      icons (background colour in pubspec)
  kestrel.svg                         the same design as a vector

Requires Pillow: pip install pillow
"""
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

TOP = (226, 122, 76)  # gradient top, a lighter rust
BOTTOM = (178, 78, 42)  # gradient bottom, a deeper rust
BIRD_TOP = (255, 248, 238)
BIRD_BOTTOM = (240, 224, 204)

# Right half of a kestrel seen from below, wings spread, in a 1024 box:
# cubic segments (p0, c1, c2, p3), head on the axis at the top, tail on the
# axis at the bottom. The left half is the mirror image.
RIGHT = [
    ((512, 276), (536, 276), (550, 294), (549, 318)),  # crown
    ((549, 318), (548, 338), (554, 352), (576, 362)),  # nape to shoulder
    ((576, 362), (690, 318), (830, 290), (952, 300)),  # leading edge
    ((952, 300), (866, 352), (750, 452), (646, 494)),  # primaries
    ((646, 494), (604, 510), (580, 528), (572, 556)),  # trailing edge in
    ((572, 556), (566, 620), (582, 700), (602, 776)),  # flank to tail
    ((602, 776), (574, 790), (544, 794), (512, 794)),  # tail tip
]


def bezier(p0, c1, c2, p3, n=48):
    pts = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        pts.append((
            u**3 * p0[0] + 3 * u * u * t * c1[0] + 3 * u * t * t * c2[0] + t**3 * p3[0],
            u**3 * p0[1] + 3 * u * u * t * c1[1] + 3 * u * t * t * c2[1] + t**3 * p3[1],
        ))
    return pts


def outline():
    right = []
    for seg in RIGHT:
        right += bezier(*seg)[(1 if right else 0):]
    left = [(1024 - x, y) for x, y in reversed(right[1:-1])]
    return right + left


def gradient(size, top, bottom):
    g = Image.new("RGB", (1, 256))
    for y in range(256):
        t = y / 255
        g.putpixel((0, y), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return g.resize((size, size), Image.BICUBIC)


def bird_layer(n, scale, dy=0.0):
    """The bird (RGBA) and its shadow (RGBA) on an n x n canvas."""
    k = n / 1024

    def tx(p):
        return ((512 + (p[0] - 512) * scale) * k, (512 + (p[1] - 512) * scale + dy) * k)

    poly = [tx(p) for p in outline()]
    mask = Image.new("L", (n, n), 0)
    ImageDraw.Draw(mask).polygon(poly, fill=255)

    fill = gradient(n, BIRD_TOP, BIRD_BOTTOM).convert("RGBA")
    bird = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    bird.paste(fill, (0, 0), mask)

    shadow_mask = mask.filter(ImageFilter.GaussianBlur(26 * k * scale))
    shadow_mask = ImageChops.offset(shadow_mask, 0, round(22 * k * scale))
    shadow = Image.new("RGBA", (n, n), (70, 24, 8, 0))
    shadow.putalpha(shadow_mask.point(lambda v: v * 0.42))
    return bird, shadow


def square(size, scale=0.84):
    ss = 4
    n = size * ss
    img = gradient(n, TOP, BOTTOM).convert("RGBA")
    bird, shadow = bird_layer(n, scale, dy=-4)
    img = Image.alpha_composite(img, shadow)
    img = Image.alpha_composite(img, bird)
    return img.resize((size, size), Image.LANCZOS)


def squircle_mask(n, box, radius_frac=0.25, exp=2.6):
    """A superellipse-cornered rounded square (Apple's continuous corners)."""
    x0, y0, x1, y1 = box
    w = x1 - x0
    r = w * radius_frac
    mask = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(mask)
    pts = []

    corners = [(x1 - r, y0 + r, 0), (x1 - r, y1 - r, 1), (x0 + r, y1 - r, 2), (x0 + r, y0 + r, 3)]
    for cx, cy, q in corners:
        for i in range(0, 41):
            a = (q - 1) * math.pi / 2 + i * (math.pi / 2) / 40
            c, s = math.cos(a), math.sin(a)
            x = cx + r * math.copysign(abs(c) ** (2 / exp), c)
            y = cy + r * math.copysign(abs(s) ** (2 / exp), s)
            pts.append((x, y))
    d.polygon(pts, fill=255)
    return mask


def macos(size=1024):
    # Apple's macOS grid: an 824 px tile in a 1024 canvas, 100 px margin.
    ss = 4
    n = size * ss
    tile = round(size * 824 / 1024)
    off = (size - tile) // 2
    mask = squircle_mask(n, (off * ss, off * ss, (off + tile) * ss, (off + tile) * ss))
    mask = mask.resize((size, size), Image.LANCZOS)
    face = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    face.paste(square(tile), (off, off))
    face.putalpha(mask)

    drop = mask.filter(ImageFilter.GaussianBlur(size * 0.012))
    drop = ImageChops.offset(drop, 0, round(size * 0.010))
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow.putalpha(drop.point(lambda v: v * 0.30))
    return Image.alpha_composite(shadow, face)


def foreground(size=1024):
    ss = 4
    n = size * ss
    bird, shadow = bird_layer(n, 0.62)
    img = Image.alpha_composite(shadow, bird)
    return img.resize((size, size), Image.LANCZOS)


def svg():
    def path():
        d = f"M{RIGHT[0][0][0]},{RIGHT[0][0][1]}"
        for _, c1, c2, p3 in RIGHT:
            d += f" C{c1[0]},{c1[1]} {c2[0]},{c2[1]} {p3[0]},{p3[1]}"
        for p0, c1, c2, _ in reversed(RIGHT):
            m = lambda p: f"{1024 - p[0]},{p[1]}"
            d += f" C{m(c2)} {m(c1)} {m(p0)}"
        return d + " Z"

    hexc = lambda c: "#%02X%02X%02X" % c
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
        '<defs>'
        f'<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{hexc(TOP)}"/><stop offset="1" stop-color="{hexc(BOTTOM)}"/></linearGradient>'
        f'<linearGradient id="bird" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{hexc(BIRD_TOP)}"/><stop offset="1" stop-color="{hexc(BIRD_BOTTOM)}"/></linearGradient>'
        '<filter id="sh" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="26"/><feOffset dy="22"/><feComponentTransfer><feFuncA type="linear" slope="0.42"/></feComponentTransfer></filter>'
        '</defs>'
        '<rect width="1024" height="1024" fill="url(#bg)"/>'
        f'<g transform="translate(512 508) scale(0.84) translate(-512 -512)">'
        f'<path d="{path()}" fill="#46180A" filter="url(#sh)"/>'
        f'<path d="{path()}" fill="url(#bird)"/>'
        '</g></svg>\n'
    )


def main():
    out = Path(__file__).resolve().parent.parent / "assets" / "icon"
    out.mkdir(parents=True, exist_ok=True)
    (out / "kestrel.svg").write_text(svg(), encoding="utf-8")
    square(1024).convert("RGB").save(out / "kestrel-1024.png", optimize=True)
    square(512).convert("RGB").save(out / "kestrel-512.png", optimize=True)
    macos().save(out / "kestrel-macos-1024.png", optimize=True)
    foreground().save(out / "kestrel-foreground-1024.png", optimize=True)


if __name__ == "__main__":
    main()
