"""Microsoft Store logos from the app icon.

Writes packaging/msstore/images/: the 9:16 poster (1440x2160, with the name),
the 1:1 box art (2160x2160) and the 300/150/71 tile icons.
Run from the repository root: python tools/store/make_logos.py (needs Pillow).
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ICON = Path("assets/icon/kestrel-1024.png")
BIRD = Path("assets/icon/kestrel-foreground-1024.png")
FONTS = Path("app/assets/fonts/inter")
OUT = Path("packaging/msstore/images")


def main() -> None:
    icon = Image.open(ICON).convert("RGBA")
    # the icon's own gradient ends and the bird's colour
    top = icon.getpixel((512, 4))[:3]
    bottom = icon.getpixel((512, 1019))[:3]
    cream = icon.getpixel((512, 560))[:3]
    fg = Image.open(BIRD).convert("RGBA")
    bird = fg.crop(fg.getbbox())

    def gradient(w: int, h: int) -> Image.Image:
        im = Image.new("RGB", (w, h))
        d = ImageDraw.Draw(im)
        for y in range(h):
            t = y / (h - 1)
            d.line([(0, y), (w, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
        return im.convert("RGBA")

    def place(im: Image.Image, width: int, cx: int, cy: int) -> int:
        b = bird.resize((width, int(bird.height * width / bird.width)), Image.LANCZOS)
        im.alpha_composite(b, (cx - b.width // 2, cy - b.height // 2))
        return b.height

    OUT.mkdir(parents=True, exist_ok=True)
    box = gradient(2160, 2160)
    place(box, 1300, 1080, 1080)
    box.convert("RGB").save(OUT / "boxart-2160.png")

    poster = gradient(1440, 2160)
    h = place(poster, 1000, 720, 900)
    d = ImageDraw.Draw(poster)
    d.text((720, 900 + h // 2 + 230), "Kestrel", font=ImageFont.truetype(str(FONTS / "Inter-Bold.ttf"), 200), fill=cream, anchor="mm")
    d.text((720, 900 + h // 2 + 400), "Messenger", font=ImageFont.truetype(str(FONTS / "Inter-Medium.ttf"), 64), fill=cream, anchor="mm")
    poster.convert("RGB").save(OUT / "poster-1440x2160.png")

    for s in (300, 150, 71):
        icon.resize((s, s), Image.LANCZOS).convert("RGB").save(OUT / f"tile-{s}.png")


if __name__ == "__main__":
    main()
