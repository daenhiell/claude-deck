"""Adds the Antigravity critter to critters.png / critters.json (user, 2026-12-09: the Antigravity
logo as a pixel critter with Claude-style eyes, animated). Safe to run again: old "agy" rows are
replaced. The arch and its colours were sampled from the Antigravity logo onto the sheet's 4 px grid."""
import json, os
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
B = 4
COLORS = [[None, None, None, None, None, None, [232, 174, 66], [238, 135, 46], [238, 119, 73], None, None, None, None, None, None], [None, None, None, None, None, [191, 191, 77], [196, 164, 61], [207, 138, 66], [223, 109, 68], [234, 96, 76], None, None, None, None, None], [None, None, None, None, [154, 200, 113], [135, 181, 92], [139, 161, 105], [166, 138, 103], [185, 113, 106], [211, 95, 90], [226, 104, 104], None, None, None, None], [None, None, None, None, [114, 189, 124], [88, 171, 135], [85, 154, 158], [97, 137, 173], [136, 117, 159], [173, 102, 133], [202, 96, 117], None, None, None, None], [None, None, None, [147, 204, 184], [79, 174, 149], [60, 158, 179], [58, 145, 204], [68, 134, 215], [94, 123, 206], [128, 114, 182], [164, 103, 154], [190, 128, 161], None, None, None], [None, None, None, [100, 181, 177], [58, 160, 185], [49, 147, 216], [48, 138, 236], [54, 134, 241], [69, 129, 236], [93, 124, 220], [123, 119, 198], [150, 119, 178], None, None, None], [None, None, None, [76, 164, 197], [51, 146, 219], [49, 138, 240], [48, 133, 248], [52, 133, 249], [55, 132, 248], [70, 131, 243], [91, 130, 232], [121, 134, 216], None, None, None], [None, None, [127, 187, 221], [49, 145, 217], [47, 139, 241], [62, 142, 245], None, None, None, [77, 143, 244], [70, 135, 248], [88, 136, 240], [140, 168, 229], None, None], [None, None, [86, 162, 227], [45, 138, 238], [57, 139, 246], None, None, None, None, None, [75, 144, 247], [70, 137, 250], [103, 152, 241], None, None], [None, None, [60, 146, 236], [46, 135, 249], [94, 158, 243], None, None, None, None, None, [100, 157, 239], [59, 136, 252], [73, 142, 247], None, None], [None, [93, 161, 234], [47, 135, 248], [67, 142, 245], None, None, None, None, None, None, None, [79, 147, 246], [56, 137, 253], [93, 154, 244], None], [None, [57, 139, 246], [60, 139, 247], None, None, None, None, None, None, None, None, None, [69, 143, 247], [57, 136, 251], None], [[76, 144, 240], [68, 142, 246], None, None, None, None, None, None, None, None, None, None, None, [82, 152, 245], [78, 147, 243]]]  # 15 x 13 blocks, None = empty
EYE = (247, 244, 236); INK = (12, 12, 12); DOT = (255, 77, 0); SPARK = (251, 188, 4)
SLEEP_BODY = (232, 228, 218); SLEEP_INK = (150, 150, 150)
LOOKS = ["agy run", "agy think", "agy celebrate", "agy wait", "agy idle"]


def draw(fw, fh, pose, k, dark):
    im = Image.new("RGBA", (fw, fh), (0, 0, 0, 0)); px = im.load()
    def blk(x0, y0, col, s=B):
        for y in range(y0, y0 + s):
            for x in range(x0, x0 + s):
                if 0 <= x < fw and 0 <= y < fh: px[x, y] = tuple(col) + (255,)
    dy = {"agy run": [0, 0, -4, -4, 0, 0, 0], "agy celebrate": [0, -4, -8, -8, -4, 0, 0]}.get(pose, [0] * 7)[k]
    ox, oy = 18, 6 + dy
    air = dy < 0
    for r, row in enumerate(COLORS):
        for c, col in enumerate(row):
            if col is None: continue
            if air and r == 12: continue          # feet tuck in mid-jump
            if pose == "agy idle": col = SLEEP_BODY
            if dark: col = INK
            blk(ox + c * B, oy + r * B, col)
    # Eyes like the Claude critters: two white blocks, 1 wide and 2 tall.
    ex, ey = [5, 9], 4
    eye = EYE if pose != "agy idle" else SLEEP_INK
    if pose == "agy think" and 2 <= k <= 5: ey = 3
    if pose == "agy wait": ex = [4, 8] if k < 3 else [6, 10] if k < 6 else [5, 9]
    if pose == "agy idle" or (pose == "agy run" and k == 6):
        for c in ex: blk(ox + (c - 1) * B, oy + 5 * B, eye); blk(ox + c * B, oy + 5 * B, eye)   # shut: a flat line
    elif pose == "agy celebrate":
        for c in ex: blk(ox + c * B, oy + 4 * B, eye); blk(ox + (c - 1) * B, oy + 5 * B, eye); blk(ox + (c + 1) * B, oy + 5 * B, eye)  # ^ ^
    else:
        for c in ex: blk(ox + c * B, oy + ey * B, eye); blk(ox + c * B, oy + (ey + 1) * B, eye)
    fx = INK if dark else None
    if pose == "agy think":   # "..." like the Claude critters
        for i in range([1, 2, 3, 3, 3, 2, 1][k]): blk(70 + i * 6, 6, fx or DOT)
    if pose == "agy wait" and k % 2 == 0:   # "!"
        blk(80, 2, fx or DOT); blk(80, 6, fx or DOT); blk(80, 14, fx or DOT)
    if pose == "agy celebrate":
        for (x, y) in [[(8, 10), (76, 6)], [(4, 22), (80, 14)], [(10, 4), (74, 22)]][k % 3]:
            c = fx or SPARK; blk(x, y, c, 2); blk(x - 2, y + 2, c, 2); blk(x + 2, y + 2, c, 2); blk(x, y + 4, c, 2)
    if pose == "agy idle":    # z z
        s = 2; col = fx or SLEEP_INK
        for (zx, zy, on) in [(72, 12, k >= 1), (80, 2, k >= 3)]:
            if not on: continue
            for i in range(3): blk(zx + i * s, zy, col, s); blk(zx + i * s, zy + 4 * s // 2 * 2, col, s)
            blk(zx + 2 * s, zy + s, col, s); blk(zx + s, zy + 2 * s, col, s)
    return im


def main():
    meta = json.load(open(os.path.join(HERE, "critters.json")))
    sheet = Image.open(os.path.join(HERE, "critters.png")).convert("RGBA")
    fw, fh, off = meta["frameW"], meta["frameH"], meta["darkRowOffset"]
    keep = [i for i, p in enumerate(meta["poses"]) if not p.startswith("agy ")]
    light = [sheet.crop((0, i * fh, 7 * fw, (i + 1) * fh)) for i in keep]
    darkr = [sheet.crop((0, (i + off) * fh, 7 * fw, (i + off + 1) * fh)) for i in keep]
    for dark, rows in ((False, light), (True, darkr)):
        for pose in LOOKS:
            row = Image.new("RGBA", (7 * fw, fh), (0, 0, 0, 0))
            for k in range(7): row.alpha_composite(draw(fw, fh, pose, k, dark), (k * fw, 0))
            rows.append(row)
    n = len(light)
    out = Image.new("RGBA", (7 * fw, 2 * n * fh), (0, 0, 0, 0))
    for i, r in enumerate(light + darkr): out.alpha_composite(r, (0, i * fh))
    meta["poses"] = [meta["poses"][i] for i in keep] + LOOKS
    meta["darkRowOffset"] = n
    out.save(os.path.join(HERE, "critters.png"))
    json.dump(meta, open(os.path.join(HERE, "critters.json"), "w"))
    print("rows", n, "x2, darkRowOffset", n)


if __name__ == "__main__":
    main()
