"""Claude critters for the starter sheet (user, 2026-12-14: "must be exactly like this just change the hat",
"i want exact animations", "add a critter like that"). Two orange Claude critters, classic and invader, with the
deck's moves at the size and place the deck's
critters use, drawn here in code; the hats and the small orange signs beside it are our own.
make_starter_critters.py calls draw(); run that to remake starter/critters.png."""
from PIL import Image

BODY = (255, 77, 0); INK = (22, 17, 15); WHITE = (247, 244, 236); GREY = (150, 150, 150); SPARK = (251, 188, 4)
P = {"K": (62, 58, 72), "W": WHITE, "R": (214, 52, 52), "Y": (233, 182, 70), "G": (104, 184, 110),
     "B": (108, 142, 230), "b": (72, 102, 184), "T": (79, 179, 166), "t": (47, 127, 117), "U": (156, 128, 222),
     "C": (238, 226, 200), "P": (230, 140, 180), "S": GREY, "L": (120, 200, 240), "O": BODY}
# Hats in 4 px blocks, bottom row resting on the body's top edge; "." is empty. x is in blocks from the body's left.
HATS = {   # bottom row is the band; the body's top is 8 blocks wide (cols 2..9)
    "run":       (0, ["..RRRRRRRR", "RR........"]),                                # headband, tails flying back
    "think":     (1, ["KKKKKKKKKK", "..KKKKKK.Y", "........Y."]),                  # mortarboard + tassel
    "read":      (2, ["...WW...", "..GGGG..", ".GGGGGG.", "GGGGGGGG"]),            # bobble beanie
    "write":     (1, ["....K....", ".UUUUUUU.", "UUUUUUUUU"]),                     # beret
    "bash":      (1, ["...YYYY...", "..YYYYYY..", "YYYYYYYYYY"]),                  # hard hat
    "web":       (2, ["....L...", "....K...", "..TTTT..", ".TTTTTT.", "TTTTTTTT"]),  # antenna cap
    "plan":      (2, ["..KKKK..", "..KKKK..", "..KKKK..", "..RRRR..", "KKKKKKKK"]),  # top hat
    "delegate":  (2, ["Y..YY..Y", "YYYYYYYY", "YRYYYYBY"]),                        # crown
    "celebrate": (2, ["...YY...", "...PP...", "..PYYP..", ".PYPPYP.", "PYPYYPYP"]),  # party cone
    "hungry":    (2, ["..W..W..", "...WW...", "..BBBB..", ".BBBBBB.", "BBBBBBBBbbb"]),  # propeller cap, brim to the right
    "wait":      (2, ["...WW...", "..PPPP..", ".PPPPPP.", "WWWWWWWW"]),            # pink beanie
    "error":     (3, [".WWW.", "WRWWW"]),                                          # bandage
    "idle":      (2, [".......BW", "...BBBB..", "..BBBBBB.", "BWBWBWBW."]),        # nightcap, tip flopped over
    "starting":  (2, ["C..CC..C", "CCCCCCCC"]),                                    # egg shell top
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
# The deck's critter animations, per look and frame (user, 2026-12-14: "i want exact animations"):
# hop = body 2 px up with the legs stepping in; jump = 6 px up, legs and all; arms = top of each nub arm below
# the body's top (None = no arms); eyes = (x of each eye from the body's left, top, height).
HOP = {"run": (2, 5), "delegate": (2, 5), "write": (1, 2, 3, 6), "bash": (1, 2, 3, 6)}
JUMP = {"celebrate": (2, 4, 6)}
# Two critters (user, 2026-12-15: "dont remove the original, add a critter like that"): "classic" (wide body, nub
# arms, four legs) and "invader" (narrow top, arms out on a low row, gap at the bottom, two thick legs). All orange.
EYES = {"classic": {"think": lambda k: ((8, 28) if k < 4 else (16, 36), 2, 6),
                    "read": lambda k: ((8, 28) if k in (2, 3) else (16, 36) if k == 6 else (12, 32), 6, 8),
                    "web": lambda k: ((14, 34), 2, 8), "hungry": lambda k: ((14, 34), 2, 8), "wait": lambda k: ((12, 32), 2, 8),
                    None: lambda k: ((12, 32), 6, 8)},
        "invader": {"think": lambda k: ((8, 28) if k < 4 else (16, 36), 5, 6),
                    "read": lambda k: ((8, 28) if k in (2, 3) else (16, 36) if k == 6 else (12, 32), 8, 6),
                    "web": lambda k: ((14, 34), 6, 6), "hungry": lambda k: ((14, 34), 6, 6), "wait": lambda k: ((12, 32), 6, 6),
                    None: lambda k: ((12, 32), 8, 6)}}


def tint(col, f):
    """f < 1 darkens toward black, f > 1 lightens toward white."""
    return tuple(round(c * f) if f <= 1 else min(255, round(c + (255 - c) * (f - 1))) for c in col)


def shade(im, Y, body, top, nrows, dark):
    """No body shading (user, 2026-12-15: "clean boxes and must be exact orange"): the body stays the deck's exact
    orange, flat. (Hats keep their own volume in draw().)"""
    return


def draw(pose, k, dark, shape="classic"):
    im = Image.new("RGBA", (90, 61), (0, 0, 0, 0)); px = im.load()
    def rect(x, y, w, h, col):
        if col is not None and dark: col = INK if col != WHITE else WHITE
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                if 0 <= xx < 90 and 0 <= yy < 61: px[xx, yy] = (0, 0, 0, 0) if col is None else tuple(col) + (255,)
    hop = k in HOP.get(pose, ()); jump = k in JUMP.get(pose, ())
    dy = -2 if hop else -6 if jump else 0
    body = (232, 228, 220) if pose == "idle" else BODY       # sleeping chats turn white (user, 2026-12-15)
    X, Y = 16, 27 + dy                                        # body's top-left; feet end at y 56
    if shape == "classic":
        rect(X, Y, 48, 24, body)                              # body
        if pose == "error": arms = (0, 0)                     # arms up in alarm
        elif pose == "celebrate": arms = None
        elif pose in ("run", "delegate", "think"): arms = (4, 8) if hop else (8, 4)   # arms swap on each hop
        else: arms = (8, 8)
        if arms: rect(X - 4, Y + arms[0], 4, 8, body); rect(X + 48, Y + arms[1], 4, 8, body)
        legs = [8, 16, 28, 36] if hop else [4, 12, 32, 40]
        for lx in legs: rect(X + lx, Y + 24 + (2 if hop else 0), 4, 6, body)   # four legs; in a hop they step in
    else:
        rect(X + 8, Y, 32, 4, body)                                           # narrow top
        rect(X, Y + 4, 48, 14, body)                                          # the block
        if pose == "error": rect(X - 4, Y + 4, 4, 8, body); rect(X + 48, Y + 4, 4, 8, body); rect(X, Y + 18, 48, 2, body)   # arms up
        elif pose == "celebrate": rect(X, Y + 18, 48, 2, body)              # arms away (cheering)
        else:
            rect(X - 4, Y + 18, 56, 2, body)                                  # arms row
            lift = pose in ("run", "delegate", "think") and (hop or k % 3 == 1)
            rect(X - 4, Y + 20 - (6 if lift else 0), 16, 2, body); rect(X + 36, Y + 20, 16, 2, body)   # hands (one waves)
            if lift: rect(X, Y + 20, 12, 2, body)
        rect(X, Y + 20, 12, 6, body); rect(X + 36, Y + 20, 12, 6, body)     # bottom, gap in the middle
        legs = [14, 26] if hop else [10, 30]
        for lx in legs: rect(X + lx, Y + 26, 8, 6, body)                     # two thick legs; in a hop they step in
    inv = 2 if shape == "invader" else 0                      # the invader's eyes sit 2 px lower
    # Eyes: see-through holes (white on the dark copy so they still show).
    eye = WHITE if dark else None
    if pose in ("idle", "starting"):
        for x in (10, 30): rect(X + x, Y + 11, 8, 2, eye)                  # shut (both)
    elif pose == "celebrate":
        for x in (8, 28):                                                  # ^ ^
            for i, (a, w) in enumerate(((5, 2), (4, 4), (3, 6), (2, 8), (1, 10))): rect(X + x + a, Y + 5 + inv + i, w, 1, eye)
            rect(X + x, Y + 10 + inv, 4, 2, eye); rect(X + x + 8, Y + 10 + inv, 4, 2, eye)
    elif pose == "error":
        for x in (7, 27):                                                  # X X
            for i in range(5): rect(X + x + 2 * i, Y + 4 + 2 * i, 2, 2, eye); rect(X + x + 8 - 2 * i, Y + 4 + 2 * i, 2, 2, eye)
    else:
        ex, ey, eh = EYES[shape].get(pose, EYES[shape][None])(k)
        for x in ex: rect(X + x, Y + ey, 4, eh, eye)
    if pose == "hungry":                                                   # chomp
        if shape == "classic": rect(X + 21, Y + 15, 9, 6, eye) if k in (0, 1, 4, 5) else rect(X + 21, Y + 17, 9, 2, eye)
        else: rect(X + 20, Y + 14, 8, 4, eye) if k in (0, 1, 4, 5) else rect(X + 20, Y + 15, 8, 2, eye)
    # Hat, its bottom row on the body's top edge.
    hx, rows = HATS[pose]
    top = Y - 4 * len(rows) + (4 if pose == "run" else 0)
    for r, row in enumerate(rows):
        for c, ch in enumerate(row):
            if ch == ".": continue
            if pose == "hungry" and r < 2 and k % 2: ch = "S"            # propeller spins
            if pose == "web" and r == 0 and k % 3 == 2: continue           # antenna blinks
            if pose == "run" and r == 1 and k % 2 and c == 0: continue    # tails flutter
            col = P[ch]
            if not dark and ch not in "WS":                    # volume (user, 2026-12-14, like the deck's hats)
                last = r == len(rows) - 1 or (r + 1 < len(rows) and (c >= len(rows[r + 1]) or rows[r + 1][c] == "."))
                col = tint(col, 0.72 if last and len(rows) > 1 else 1.14 if r == 0 or rows[r - 1][c:c + 1] in ("", ".") else 1.0)
            rect(X + (hx + c) * 4, top + r * 4, 4, 4, col)
    shine = {"read": (3, 1), "write": (2, 1), "bash": (3, 1), "web": (3, 2), "plan": (3, 0), "hungry": (3, 3),
             "wait": (3, 1), "think": (2, 0), "idle": (4, 1)}.get(pose)
    if shine and not dark:
        sc, sr = shine
        if (pose != "hungry" or not k % 2) and rows[sr][sc] != ".":
            rect(X + (hx + sc) * 4 + 1, top + sr * 4 + 1, 3, 3, WHITE)
    # Sign on the right, in 2 px dots.
    frames = SIGNS.get(pose)
    if frames:
        g = frames[(k // 2) % len(frames)]
        for r, row in enumerate(g):
            for c, ch in enumerate(row):
                if ch != ".": rect(72 + c * 2, 12 + r * 2, 2, 2, BODY if ch == "o" else P[ch])
    if pose == "idle":                                        # z Z Z, clean (user, 2026-12-15: "make it clean")
        zs = [(70, 22, 1), (74, 13, 2), (80, 1, 2)]           # small, medium, big, up a neat diagonal
        for (zx, zy, u) in zs[:[1, 1, 2, 2, 3, 3, 0][k]]:     # appear one by one, then start over
            col = (236, 236, 244)
            for c in range(4): rect(zx + c * u, zy, u, u, col); rect(zx + c * u, zy + 3 * u, u, u, col)
            rect(zx + 2 * u, zy + u, u, u, col); rect(zx + u, zy + 2 * u, u, u, col)
    if pose == "starting":                                    # . . . filling in
        for i in range(min(3, k // 2 + 1)): rect(72 + i * 5, 22, 3, 3, BODY)
    shade(im, Y, body, top, len(rows), dark)
    if pose == "celebrate":                                   # confetti
        for (x, y) in [[(4, 10), (76, 6)], [(8, 4), (80, 14)], [(2, 18), (74, 22)]][k % 3]:
            rect(x, y, 2, 2, SPARK); rect(x + 4, y + 4, 2, 2, P["P"])
    return im
