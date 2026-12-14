"""Claude critters for the starter sheet (user, 2026-12-14: "must be exactly like this just change the hat").
The orange Claude body (48 x 24 px, nub arms, see-through eyes, four legs) at the size and place the deck's
critters use, drawn here in code; the hats and the small orange signs beside it are our own.
make_starter_critters.py calls draw(); run that to remake starter/critters.png."""
from PIL import Image

BODY = (255, 77, 0); INK = (22, 17, 15); WHITE = (247, 244, 236); GREY = (150, 150, 150); SPARK = (251, 188, 4)
P = {"K": (62, 58, 72), "W": WHITE, "R": (214, 52, 52), "Y": (233, 182, 70), "G": (104, 184, 110),
     "B": (108, 142, 230), "b": (72, 102, 184), "T": (79, 179, 166), "t": (47, 127, 117), "U": (156, 128, 222),
     "C": (238, 226, 200), "P": (230, 140, 180), "S": GREY, "L": (120, 200, 240), "O": BODY}
# Hats in 4 px blocks, bottom row resting on the body's top edge; "." is empty. x is in blocks from the body's left.
HATS = {
    "run":       (-2, ["..RRRRRRRRRRRR", "RR.........."]),        # headband, tails flying back (overlaps the top)
    "think":     (0, [".KKKKKKKKKK.", "KKKKKKKKKKKK", "...KKKKKK.Y.", "..........Y."]),   # mortarboard + tassel
    "read":      (2, ["...W....", "..GGGG..", ".GGGGGG.", "GGGGGGGG"]),           # bobble beanie
    "write":     (2, ["...K.....", ".UUUUUU..", "UUUUUUUUU"]),                    # beret
    "bash":      (1, ["...YYYY...", ".YYYYWYYY.", "YYYYYYYYYY"]),                 # hard hat
    "web":       (3, ["..L...", "..K...", ".TTTT.", "TTTTTT"]),                   # antenna cap
    "plan":      (2, ["..KKKK..", "..KKKK..", "..RRRR..", "KKKKKKKK"]),          # top hat
    "delegate":  (2, ["Y..Y..Y.", "YYYYYYYY", "YRYYYBYY"]),                       # crown
    "celebrate": (4, ["..Y..", "..P..", ".PYP.", "PYPYP"]),                       # party cone
    "hungry":    (2, ["..W..W....", "..WWWW....", ".BBBBBB...", "BBBBBBBBbbbbb"]),  # propeller cap, brim to the right
    "wait":      (2, ["...WW...", ".PPPPPP.", "PPPPPPPP", "WWWWWWWW"]),           # pink beanie
    "error":     (3, [".WWW.", "WRWWW"]),                                         # bandage
    "idle":      (1, ["........BW", "..BBBBBB..", "BWBWBWBWBW"]),                 # nightcap, tip flopped over
    "starting":  (1, ["C.C.CC.C.C", "CCCCCCCCCC"]),                               # egg shell top
}
# Signs right of the body in 2 px dots, like the deck's critters; "o" = orange, letters = P colours.
SIGNS = {
    "run":       [["o..o...", ".o..o..", "..o..o.", ".o..o..", "o..o..."]],
    "think":     [[".ooo.", "o...o", "...o.", "..o..", ".....", "..o.."]],
    "read":      [["oooooo", "o..o.o", "o..o.o", "oooooo"]],
    "write":     [["....oo", "...oo.", "..oo..", ".oo...", "o....."], ["......", "....oo", "...oo.", "..oo..", ".oo..."]],
    "bash":      [["o.....", ".o....", "o..ooo"], ["o.....", ".o....", "o....."]],
    "web":       [[".oooo.", "o.oo.o", "oooooo", "o.oo.o", ".oooo."]],
    "plan":      [["o.ooo", ".....", "o.ooo", ".....", "o.ooo"]],
    "delegate":  [["...o.", "....o", "ooooo", "....o", "...o."], ["..o..", "...o.", ".oooo", "...o.", "..o.."]],
    "hungry":    [[".oooo.", "o.oo.o", "oooooo", "oo.ooo", ".oooo."], [".oooo.", "o.oo..", "oooo..", "oo.o..", ".ooo.."]],
    "wait":      [["ooooo", ".o.o.", "..o..", ".o.o.", "ooooo"], ["ooooo", ".ooo.", "..o..", ".o.o.", "ooooo"]],
    "error":     [["o", "o", "o", ".", "o"], []],
}
# Body bob per frame (px).
BOB = {"run": [0, 0, -4, 0, 0, -4, 0], "celebrate": [0, 0, -8, 0, -8, 0, -8], "delegate": [0, 0, -4, -4, 0, 0, 0],
       "bash": [0, 0, 0, -4, 0, 0, 0], "hungry": [0, 0, -2, 0, 0, -2, 0]}


def tint(col, f):
    """f < 1 darkens toward black, f > 1 lightens toward white."""
    return tuple(round(c * f) if f <= 1 else min(255, round(c + (255 - c) * (f - 1))) for c in col)


def shade(im, Y, body, top, nrows, dark):
    """A little gradient (user, 2026-12-14): body lighter at the top, darker at the feet, in 4 px bands so it stays
    pixel art; each hat row a touch darker than the one above."""
    if dark: return
    px = im.load(); hats = set(P.values()) - {GREY}
    for y in range(61):
        for x in range(90):
            r, g, b, a = px[x, y]
            if not a: continue
            c = (r, g, b)
            if c == body:
                band = max(0, min(7, (y - Y) // 4))                # 0 = top band ... 7 = legs
                f = [1.10, 1.06, 1.02, 1.0, 0.96, 0.92, 0.86, 0.80][band]
                px[x, y] = tint(c, f) + (255,)
            elif c in hats and top <= y < Y:
                f = 1.08 - 0.08 * ((y - top) // 4) / max(1, nrows - 1) * 2
                px[x, y] = tint(c, f) + (255,)


def draw(pose, k, dark):
    im = Image.new("RGBA", (90, 61), (0, 0, 0, 0)); px = im.load()
    def rect(x, y, w, h, col):
        if col is not None and dark: col = INK if col != WHITE else WHITE
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                if 0 <= xx < 90 and 0 <= yy < 61: px[xx, yy] = (0, 0, 0, 0) if col is None else tuple(col) + (255,)
    dy = BOB.get(pose, [0] * 7)[k]
    dx = [0, 2, 0, -2, 0, 2, 0][k] if pose == "error" else 0
    body = (200, 196, 188) if pose == "idle" else BODY
    X, Y = 16 + dx, 27 + dy                                   # body's top-left
    rect(X, Y, 48, 24, body)                                  # body
    up = -4 if pose == "celebrate" and dy < 0 else 0
    rect(X - 4, Y + 8 + up, 4, 8, body); rect(X + 48, Y + 8 + up, 4, 8, body)   # nub arms
    legs = [4, 12, 32, 40]
    if pose in ("run", "delegate") and k % 2: legs = [8, 12, 32, 36]
    for lx in legs: rect(X + lx, Y + 24, 4, 6 if dy == 0 else 2, body)           # legs (tucked in a hop)
    # Eyes: see-through holes 4 x 8 (white on the dark copy so they still show).
    eye = WHITE if dark else None
    ex = [12, 32]
    if pose == "think" and 2 <= k <= 4: ex = [16, 36]        # glances aside
    if pose == "idle" or (pose == "starting" and k < 3) or (pose == "read" and k == 4):
        for x in ex: rect(X + x - 2, Y + 12, 8, 2, eye)       # shut
    elif pose == "celebrate":
        for x in ex: rect(X + x, Y + 6, 4, 2, eye); rect(X + x - 2, Y + 8, 2, 4, eye); rect(X + x + 4, Y + 8, 2, 4, eye)   # ^ ^
    elif pose == "error":
        for x in ex: rect(X + x - 2, Y + 6, 2, 2, eye); rect(X + x + 4, Y + 6, 2, 2, eye); rect(X + x, Y + 8, 4, 4, eye)   # v v
    else:
        for x in ex: rect(X + x, Y + 6, 4, 8, eye)
    if pose == "hungry" and k in (2, 3, 5): rect(X + 20, Y + 18, 8, 4, eye)   # chomp
    # Hat, its bottom row on the body's top edge.
    hx, rows = HATS[pose]
    top = Y - 4 * len(rows) + (4 if pose == "run" else 0)
    for r, row in enumerate(rows):
        for c, ch in enumerate(row):
            if ch == ".": continue
            if pose == "hungry" and r < 2 and k % 2: ch = "S"            # propeller spins
            if pose == "web" and r == 0 and k % 3 == 2: continue           # antenna blinks
            if pose == "run" and r == 1 and k % 2 and c == 0: continue    # tails flutter
            rect(X + (hx + c) * 4, top + r * 4, 4, 4, P[ch])
    # Sign on the right, in 2 px dots.
    frames = SIGNS.get(pose)
    if frames:
        g = frames[(k // 2) % len(frames)]
        for r, row in enumerate(g):
            for c, ch in enumerate(row):
                if ch != ".": rect(72 + c * 2, 12 + r * 2, 2, 2, BODY if ch == "o" else P[ch])
    if pose == "idle":                                        # z  Z
        for (zx, zy, s, on) in ((70, 20, 2, k >= 1), (78, 8, 2, k >= 3)):
            if on:
                for c in range(4): rect(zx + c * s, zy, s, s, GREY); rect(zx + c * s, zy + 3 * s, s, s, GREY)
                rect(zx + 2 * s, zy + s, s, s, GREY); rect(zx + s, zy + 2 * s, s, s, GREY)
    if pose == "starting":                                    # . . . filling in
        for i in range(min(3, k // 2 + 1)): rect(72 + i * 5, 22, 3, 3, BODY)
    shade(im, Y, body, top, len(rows), dark)
    if pose == "celebrate":                                   # confetti
        for (x, y) in [[(4, 10), (76, 6)], [(8, 4), (80, 14)], [(2, 18), (74, 22)]][k % 3]:
            rect(x, y, 2, 2, SPARK); rect(x + 4, y + 4, 2, 2, P["P"])
    return im
