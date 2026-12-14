"""Pixel notification badge for the Deck's done bell (user, 2026-12-14: like a red '20+' pill, but pixel and
changing colour; later 'must be exactly like this' about this first version). badge.png: 6 rows (pill for 1, 2, 3
characters; rows 0-2 red for done, rows 3-5 orange for needs-you, 2026-12-14) x 24 colour frames, each frame 17 x 9. digits.png: 0-9 and + as 3 x 5 white glyphs, 4 px apart."""
import colorsys
import math
from PIL import Image

N, FW, FH = 24, 17, 9
GLYPHS = {
    "0": "111101101101111", "1": "010110010010111", "2": "111001111100111", "3": "111001111001111",
    "4": "101101111001001", "5": "111100111001111", "6": "111100111101111", "7": "111001010010010",
    "8": "111101111101111", "9": "111101111001111", "+": "000010111010000",
}
OUT = (40, 6, 14, 255)


def pill(w, hue):
    """Rounded pill w x 9: dark outline, light top row, dark bottom row, cut corners."""
    im = Image.new("RGBA", (FW, FH))
    rgb = lambda l, s: tuple(round(c * 255) for c in colorsys.hls_to_rgb(hue, l, s)) + (255,)
    for y in range(FH):
        inset = 2 if y in (0, FH - 1) else (1 if y in (1, FH - 2) else 0)  # round ends
        for x in range(inset, w - inset):
            edge = y in (0, FH - 1) or x in (inset, w - inset - 1) or (inset == 1 and x in (1, w - 2))
            if y in (1, FH - 2) and x in (inset, w - inset - 1):
                edge = True
            c = OUT if edge else (rgb(.72, .95) if y == 1 or y == 2 and x < 4 else rgb(.40, .85) if y == FH - 2 else rgb(.55, .90))
            im.putpixel((x, y), c)
    return im


sheet = Image.new("RGBA", (FW * N, FH * 6))
for row, chars in enumerate((1, 2, 3)):
    for k in range(N):
        # red -> pink -> orange -> red: hue swings between orange (0.03) and pink (0.92) through red
        hue = (0.985 + 0.06 * math.sin(2 * math.pi * k / N)) % 1
        sheet.paste(pill(4 * chars + 5, hue), (k * FW, row * FH))
        # needs-you pill: the same pill on an orange base, swinging between red-orange and amber
        sheet.paste(pill(4 * chars + 5, 0.065 + 0.025 * math.sin(2 * math.pi * k / N)), (k * FW, (row + 3) * FH))
sheet.save("badge.png")
dg = Image.new("RGBA", (4 * len(GLYPHS), 5))
for i, bits in enumerate(GLYPHS.values()):
    for j, b in enumerate(bits):
        if b == "1":
            dg.putpixel((i * 4 + j % 3, j // 3), (255, 255, 255, 255))
dg.save("digits.png")
print("badge", sheet.size, "digits", dg.size)
