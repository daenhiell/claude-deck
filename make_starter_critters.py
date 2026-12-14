"""Starter critters for people who download Claude Deck (2026-12-14). The deck's own sheet (critters.png) is
agents-deck art with no license, so it stays local and is never published; without it the deck loads
starter/critters.png, made here: one round pixel blob of our own, a different colour per look, with the same
animations as the Antigravity critter in make_agy_critters.py, plus the Antigravity and Codex critters drawn there
(user, 2026-12-14: "Blobs + your 10"). Run again to remake: python make_starter_critters.py"""
import json, os
from PIL import Image
import make_agy_critters as agy

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "starter")
FW, FH, TICKS = 90, 61, [0, 3, 6, 10, 12, 16, 22]
SHAPE = ["....#######....", "..###########..", ".#############.", "###############", "###############",
         "###############", "###############", "###############", "###############", ".#############.",
         "..###########..", "...##.....##...", "...##.....##..."]
# The deck's pose names, the animation each plays, and its body colour.
POSES = [("run", "run", (255, 122, 69)), ("think", "think", (120, 170, 255)), ("read", "run", (95, 205, 160)),
         ("write", "think", (240, 190, 70)), ("bash", "run", (180, 130, 245)), ("web", "think", (80, 200, 220)),
         ("plan", "wait", (245, 120, 170)), ("delegate", "run", (150, 210, 90)), ("celebrate", "celebrate", (255, 160, 60)),
         ("hungry", "wait", (255, 110, 80)), ("wait", "wait", (230, 90, 90)), ("error", "wait", (210, 70, 70)),
         ("idle", "idle", (232, 228, 218)), ("starting", "think", (200, 200, 200))]


def strip(pose, dark):
    row = Image.new("RGBA", (7 * FW, FH), (0, 0, 0, 0))
    for k in range(7): row.paste(agy.draw(FW, FH, pose, k, dark), (k * FW, 0))
    return row


def main():
    os.makedirs(OUT, exist_ok=True)
    arch = agy.COLORS
    names = [p[0] for p in POSES] + agy.LOOKS + agy.CX_LOOKS
    rows = []
    for dark in (False, True):
        for name, anim, col in POSES:
            agy.COLORS = [[col if ch == "#" else None for ch in r] for r in SHAPE]
            rows.append(strip("agy " + anim, dark))
        agy.COLORS = arch
        rows += [strip(p, dark) for p in agy.LOOKS + agy.CX_LOOKS]
    sheet = Image.new("RGBA", (7 * FW, len(rows) * FH), (0, 0, 0, 0))
    for i, r in enumerate(rows): sheet.paste(r, (0, i * FH))
    sheet.save(os.path.join(OUT, "critters.png"))
    json.dump({"poses": names, "ticks": TICKS, "tickMs": 50, "frameW": FW, "frameH": FH,
               "darkRowOffset": len(names), "centerX": 48, "source": "make_starter_critters.py"},
              open(os.path.join(OUT, "critters.json"), "w"))
    logo = rows[names.index("hungry")].crop((0, 0, FW, FH)).crop((14, 0, 78, 61))
    sq = Image.new("RGBA", (64, 64), (0, 0, 0, 0)); sq.paste(logo, (0, 2))
    sq.save(os.path.join(OUT, "logo.png")); sq.save(os.path.join(OUT, "logo.ico"), sizes=[(16, 16), (32, 32), (48, 48), (64, 64)])
    assert sheet.size == (7 * FW, 2 * len(names) * FH)
    print("starter sheet", sheet.size, "poses", len(names))


if __name__ == "__main__":
    main()
