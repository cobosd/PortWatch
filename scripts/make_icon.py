"""Draws the PortWatch logo and writes the app icon, menu bar glyph and README logo.

Run from the repo root:  uv run --with pillow python scripts/make_icon.py
"""
import os
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFilter

S = 4  # supersampling factor
ROWS = [  # status dot colour, label bar length
    ("#3DDC84", 300),
    ("#F5B83D", 220),
    ("#5B6B85", 140),
]


def app_icon(size=1024):
    n = size * S
    u = n / 1024  # one unit of the 1024 grid
    box = [100 * u, 100 * u, 924 * u, 924 * u]
    radius = 186 * u

    mask = Image.new("L", (n, n), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius, fill=255)

    shadow = Image.new("L", (n, n), 0)
    ImageDraw.Draw(shadow).rounded_rectangle([box[0], box[1] + 14 * u, box[2], box[3] + 14 * u], radius, fill=110)
    shadow = shadow.filter(ImageFilter.GaussianBlur(18 * u))
    icon = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    icon.paste(Image.new("RGBA", (n, n), (0, 0, 0, 255)), mask=shadow)

    top, bottom = (36, 56, 88), (12, 20, 34)
    column = Image.new("RGB", (1, 2))
    column.putpixel((0, 0), top)
    column.putpixel((0, 1), bottom)
    gradient = column.resize((n, n), Image.BILINEAR).convert("RGBA")
    icon.paste(gradient, mask=mask)

    # soft glow behind the live port
    glow = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    gx, gy = 322 * u, 332 * u
    ImageDraw.Draw(glow).ellipse([gx - 70 * u, gy - 70 * u, gx + 70 * u, gy + 70 * u], fill=(61, 220, 132, 120))
    glow = glow.filter(ImageFilter.GaussianBlur(34 * u))
    glow.putalpha(Image.composite(glow.getchannel("A"), Image.new("L", (n, n), 0), mask))
    icon = Image.alpha_composite(icon, glow)

    # Translucent shapes go on their own layer: drawing them straight onto the icon would replace
    # its pixels (alpha included) instead of blending.
    layer = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for i, (colour, length) in enumerate(ROWS):
        cy = (332 + i * 180) * u
        d.rounded_rectangle([232 * u, cy - 62 * u, 792 * u, cy + 62 * u], 62 * u, fill=(255, 255, 255, 26))
        d.ellipse([322 * u - 36 * u, cy - 36 * u, 322 * u + 36 * u, cy + 36 * u], fill=colour)
        d.rounded_rectangle([402 * u, cy - 17 * u, (402 + length) * u, cy + 17 * u], 17 * u,
                            fill=(255, 255, 255, 235 if i == 0 else 150 if i == 1 else 80))
    icon = Image.alpha_composite(icon, layer)
    return icon.resize((size, size), Image.LANCZOS)


def menu_glyph(px):
    """Black-on-clear template image on an 18pt grid."""
    n = px * S * 4
    u = n / 18
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for i, length in enumerate([9.5, 7, 4.5]):
        cy = (4 + i * 5) * u
        d.ellipse([1.5 * u, cy - 1.7 * u, 4.9 * u, cy + 1.7 * u], fill=(0, 0, 0, 255))
        d.rounded_rectangle([6.6 * u, cy - 1.2 * u, (6.6 + length) * u, cy + 1.2 * u], 1.2 * u, fill=(0, 0, 0, 255))
    return img.resize((px, px), Image.LANCZOS)


master = app_icon()
os.makedirs("Resources", exist_ok=True)
os.makedirs("assets", exist_ok=True)
master.resize((256, 256), Image.LANCZOS).save("assets/logo.png")
menu_glyph(18).save("Resources/MenuIcon.png")
menu_glyph(36).save("Resources/MenuIcon@2x.png")
with tempfile.TemporaryDirectory() as tmp:
    iconset = os.path.join(tmp, "AppIcon.iconset")
    os.makedirs(iconset)
    for pt in (16, 32, 128, 256, 512):
        master.resize((pt, pt), Image.LANCZOS).save(os.path.join(iconset, f"icon_{pt}x{pt}.png"))
        master.resize((pt * 2, pt * 2), Image.LANCZOS).save(os.path.join(iconset, f"icon_{pt}x{pt}@2x.png"))
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", "Resources/AppIcon.icns"], check=True)
print("wrote Resources/AppIcon.icns, Resources/MenuIcon*.png, assets/logo.png")
