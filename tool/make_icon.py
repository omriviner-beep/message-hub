"""Draws the app icon and writes every Android / iOS size.

    python3 tool/make_icon.py

Envelope (mail) + orange chat bubble (messages) + sparkles (cleanup),
on the app's blue. Needs Pillow.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
BLUE_TOP = (52, 128, 235)
BLUE_BOTTOM = (24, 78, 170)
ORANGE = (240, 135, 40)
WHITE = (255, 255, 255)
S = 1024  # master size


def gradient(size):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(BLUE_TOP, BLUE_BOTTOM))
    return img


def sparkle(d, cx, cy, r, fill):
    w = r * 0.28
    d.polygon([(cx, cy - r), (cx + w, cy - w), (cx + r, cy), (cx + w, cy + w),
               (cx, cy + r), (cx - w, cy + w), (cx - r, cy), (cx - w, cy - w)], fill=fill)


def glyph(size, scale=1.0):
    """Transparent layer with the foreground artwork, drawn inside a centred box of size*scale."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    u = size * scale / 100  # artwork units: 100 x 100 box
    ox = oy = size * (1 - scale) / 2

    def p(x, y):
        return (ox + x * u, oy + y * u)

    # soft shadow under the envelope and bubble
    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle([p(12, 24), p(76, 70)], radius=7 * u, fill=(0, 0, 0, 70))
    sd.ellipse([p(50, 50), p(92, 88)], fill=(0, 0, 0, 70))
    shadow = shadow.filter(ImageFilter.GaussianBlur(size * 0.012))
    layer.alpha_composite(shadow, (0, round(size * 0.012)))

    # envelope
    d.rounded_rectangle([p(10, 20), p(74, 66)], radius=7 * u, fill=WHITE)
    line = max(2, round(4.2 * u))
    d.line([p(14, 25), p(42, 46), p(70, 25)], fill=BLUE_BOTTOM, width=line, joint="curve")

    # chat bubble with tail and three dots
    d.ellipse([p(48, 46), p(90, 84)], fill=ORANGE)
    d.polygon([p(56, 77), p(50, 92), p(66, 82)], fill=ORANGE)
    for x in (59, 69, 79):
        d.ellipse([p(x - 3.6, 61.4), p(x + 3.6, 68.6)], fill=WHITE)

    # cleanup sparkles
    sparkle(d, *p(84, 18), 9 * u, WHITE)
    sparkle(d, *p(93, 34), 4.5 * u, WHITE)
    return layer


def master(rounded):
    img = gradient(S).convert("RGBA")
    img.alpha_composite(glyph(S, 0.80))
    if rounded:
        mask = Image.new("L", (S, S), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=S * 0.22, fill=255)
        img.putalpha(mask)
    return img


def save(img, path, size):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path)


def main():
    res = ROOT / "android/app/src/main/res"
    legacy = master(rounded=True)
    densities = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    for name, k in densities.items():
        save(legacy, res / f"mipmap-{name}/ic_launcher.png", round(48 * k))
        # adaptive foreground: 108dp canvas, artwork kept inside the 66dp safe zone
        save(glyph(S, 0.58), res / f"mipmap-{name}/ic_launcher_foreground.png", round(108 * k))

    (res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
    (res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@drawable/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '</adaptive-icon>\n')
    (res / "drawable/ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <gradient android:angle="315" android:startColor="#%02X%02X%02X" android:endColor="#%02X%02X%02X" />\n'
        '</shape>\n' % (*BLUE_TOP, *BLUE_BOTTOM))

    # iOS: square, no transparency (the system rounds the corners)
    ios = master(rounded=False).convert("RGB")
    icons = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for f in icons.glob("Icon-App-*.png"):
        dims, mult = f.stem.removeprefix("Icon-App-").split("@")
        save(ios, f, round(float(dims.split("x")[0]) * int(mult.rstrip("x"))))

    master(rounded=True).save(ROOT / "assets/icon.png") if (ROOT / "assets").exists() else None
    legacy.resize((512, 512), Image.LANCZOS).save(ROOT / "tool/icon-preview.png")
    print("icons written")


if __name__ == "__main__":
    main()
