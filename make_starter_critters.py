"""Starter critters for people who download Claude Deck (2026-12-14). The deck's own sheet (critters.png) is
agents-deck art with no license, so it stays local and is never published; without it the deck loads
starter/critters.png, made here: our own orange Claude critters from make_claude_critters.py (one hat and sign
per look; user, 2026-12-14: "redo the critters with that style"), plus the Antigravity and Codex critters from
make_agy_critters.py. Run again to remake: python make_starter_critters.py"""
import json, os
from PIL import Image
import make_agy_critters as agy
import make_claude_critters as claude

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "starter")
FW, FH, TICKS = 90, 61, [0, 3, 6, 10, 12, 16, 22]
POSES = list(claude.HATS)   # the deck's pose names, in sheet order


def strip(pose, dark):
    row = Image.new("RGBA", (7 * FW, FH), (0, 0, 0, 0))
    for k in range(7): row.paste(agy.draw(FW, FH, pose, k, dark), (k * FW, 0))
    return row


def main():
    os.makedirs(OUT, exist_ok=True)
    # The deck takes turns between "<pose>" and "codex <pose>" rows (its second Claude look), so the invader
    # critter goes there (user, 2026-12-15: add it, keep the original).
    names = POSES + ["codex " + p for p in POSES] + agy.LOOKS + agy.CX_LOOKS
    rows = []
    for dark in (False, True):
        for shape in ("classic", "invader"):
            for name in POSES:
                row = Image.new("RGBA", (7 * FW, FH), (0, 0, 0, 0))
                for k in range(7): row.paste(claude.draw(name, k, dark, shape), (k * FW, 0))
                rows.append(row)
        rows += [strip(p, dark) for p in agy.LOOKS + agy.CX_LOOKS]
    sheet = Image.new("RGBA", (7 * FW, len(rows) * FH), (0, 0, 0, 0))
    for i, r in enumerate(rows): sheet.paste(r, (0, i * FH))
    sheet.save(os.path.join(OUT, "critters.png"))
    json.dump({"poses": names, "ticks": TICKS, "tickMs": 50, "frameW": FW, "frameH": FH,
               "darkRowOffset": len(names), "centerX": 45, "source": "make_starter_critters.py"},
              open(os.path.join(OUT, "critters.json"), "w"))
    logo = rows[names.index("hungry")].crop((0, 0, FW, FH))
    logo.paste((0, 0, 0, 0), (70, 0, FW, 22))                     # no cookie sign on the logo, only the critter
    logo = logo.crop((12, 0, 76, 61))
    sq = Image.new("RGBA", (64, 64), (0, 0, 0, 0)); sq.paste(logo, (0, 2))
    sq.save(os.path.join(OUT, "logo.png")); sq.save(os.path.join(OUT, "logo.ico"), sizes=[(16, 16), (32, 32), (48, 48), (64, 64)])
    assert sheet.size == (7 * FW, 2 * len(names) * FH)
    print("starter sheet", sheet.size, "poses", len(names))


if __name__ == "__main__":
    main()
