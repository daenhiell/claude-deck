"""Stats card data: today's sessions, projects, tokens, messages, an hourly graph, the active
session and the 3 most recent, from local Claude transcripts. Writes stats.json next to this file.
Tokens = input + output + cache creation (same as limit.json). No $ figure: the plan is Pro, so
there is no real per-token price. Reads only files touched today (local time)."""
import glob, json, os, sys
from datetime import datetime, timezone, timedelta

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(os.path.expanduser("~"), ".claude", "projects")


def scan(path, day0):
    """One transcript -> dict for today's events, or None."""
    title, proj, model, toks, msgs, hours, last, seen = "", "", "", 0, 0, [0] * 24, None, set()
    mhours, ohours = [0] * 24, [0] * 24
    with open(path, encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            if '"custom-title"' in line or '"ai-title"' in line:
                try:
                    d = json.loads(line)
                    title = d.get("customTitle") or d.get("aiTitle") or title
                except Exception:
                    pass
                continue
            if '"usage"' not in line:
                continue
            try:
                d = json.loads(line)
                u = d["message"]["usage"]
                ts = datetime.fromisoformat(d["timestamp"].replace("Z", "+00:00")).astimezone()
            except Exception:
                continue
            key = (d["message"].get("id"), d.get("requestId"))
            if key != (None, None):
                if key in seen:
                    continue
                seen.add(key)
            if d.get("cwd"):
                proj = os.path.basename(d["cwd"].rstrip("\\/")) or proj
            if ts < day0:
                continue
            n = int(u.get("input_tokens", 0)) + int(u.get("output_tokens", 0)) + int(u.get("cache_creation_input_tokens", 0))
            toks += n; msgs += 1; hours[ts.hour] += n; last = ts
            mhours[ts.hour] += 1; ohours[ts.hour] += int(u.get("output_tokens", 0))
            model = d["message"].get("model") or model
    if not msgs:
        return None
    return {"id": os.path.basename(path)[:-6], "title": title or proj or "session", "project": proj or "?",
            "model": model, "tokens": toks, "msgs": msgs, "hours": hours, "mhours": mhours, "ohours": ohours, "last": last}


def ago(m):
    return "just now" if m < 1 else f"{m}m ago" if m < 60 else f"{m // 60}h ago"


def compute(now=None):
    now = (now or datetime.now(timezone.utc)).astimezone()
    day0 = now.replace(hour=0, minute=0, second=0, microsecond=0)
    ss = []
    for f in glob.glob(os.path.join(ROOT, "*", "*.jsonl")):
        try:
            if datetime.fromtimestamp(os.path.getmtime(f), timezone.utc).astimezone() < day0:
                continue
            s = scan(f, day0)
            if s:
                ss.append(s)
        except OSError:
            continue
    ss.sort(key=lambda s: s["last"], reverse=True)
    hours = [sum(s["hours"][h] for s in ss) for h in range(24)]
    mhours = [sum(s["mhours"][h] for s in ss) for h in range(24)]
    ohours = [sum(s["ohours"][h] for s in ss) for h in range(24)]
    for s in ss:
        s["mins"] = int((now - s["last"]).total_seconds() // 60); s["ago"] = ago(s["mins"]); del s["hours"], s["mhours"], s["ohours"], s["last"]
    act = ss[0] if ss and ss[0]["mins"] < 10 else None
    # Bar segments for the Stats card: biggest sessions today, the rest folded into "Other".
    big = sorted((x for x in ss if x["tokens"] > 0), key=lambda x: x["tokens"], reverse=True)
    parts = [{"title": x["title"], "project": x["project"], "tokens": x["tokens"], "msgs": x["msgs"], "ago": x["ago"]} for x in big[:6]]
    if len(big) > 6:
        rest_t = sum(x["tokens"] for x in big[6:])
        parts.append({"title": "Other", "project": "%d more sessions" % (len(big) - 6), "tokens": rest_t, "msgs": sum(x["msgs"] for x in big[6:]), "ago": ""})
    rest = [s for s in ss if s is not act][:3]
    return {"sessions": len(ss), "projects": len({s["project"] for s in ss}), "tokens": sum(hours),
            "msgs": sum(s["msgs"] for s in ss), "hours": hours[: now.hour + 1], "mhours": mhours[: now.hour + 1], "ohours": ohours[: now.hour + 1], "active": act, "recent": rest,
            "parts": parts, "checked": now.isoformat()}


HIGGS_POOL_LIMIT = 1000000  # shortcut: the workspace monthly credits, same story as the daily limit
HIGGS_DAILY_LIMIT = 2000  # shortcut: your personal daily limit, set by the team admin and not exposed by the CLI; change here if it changes


def higgs(old):
    """Your own Higgsfield spend today (UTC day, which is what the daily limit follows), from `higgsfield account transactions`.
    The email in the CLI output is never stored."""
    import subprocess, collections
    exe = os.path.expandvars(r"%APPDATA%\npm\higgsfield.cmd")
    today = datetime.now(timezone.utc).date().isoformat()
    spent, gens, models, cur = 0.0, 0, collections.Counter(), None
    try:
        for _ in range(12):
            a = [exe, "account", "transactions", "--size", "100", "--json"] + (["--cursor", cur] if cur else [])
            d = json.loads(subprocess.run(a, capture_output=True, text=True, timeout=25).stdout)
            items = d.get("items") or []
            for i in items:
                if i["created_at"][:10] == today and i.get("action") == "spend":
                    spent += -i["credits"]; gens += 1; models[i["display_name"]] += -i["credits"]
            if not items or items[-1]["created_at"][:10] < today or not d.get("cursor"):
                break
            cur = d["cursor"]
        pool = json.loads(subprocess.run([exe, "account", "status", "--json"], capture_output=True, text=True, timeout=25).stdout).get("credits")
    except Exception:
        return old  # keeps the last good value if the CLI is slow or signed out
    reset = (datetime.now(timezone.utc) + timedelta(days=1)).replace(hour=0, minute=0, second=0, microsecond=0).astimezone()
    return {"spent": round(spent, 2), "limit": HIGGS_DAILY_LIMIT, "left": round(max(HIGGS_DAILY_LIMIT - spent, 0), 2), "gens": gens,
            "top": [[k, round(v, 1)] for k, v in models.most_common(3)], "resets": reset.strftime("%I:%M %p").lstrip("0").lower(),
            "pool": pool, "pool_limit": HIGGS_POOL_LIMIT, "day": today, "at": datetime.now().isoformat()}



# Other AI credits (user, 2026-12-14). Keys come from env vars or keys.json next to this file, which is
# gitignored: the repo is public, so a key must never be written anywhere else. No key -> no row.
AI = [  # label, env var, keys.json name, url, header, how to read the answer
    ("Kie.ai", "KIE_API_KEY", "kie", "https://api.kie.ai/api/v1/chat/credit", "Authorization", "Bearer "),
    ("ElevenLabs", "ELEVENLABS_API_KEY", "elevenlabs", "https://api.elevenlabs.io/v1/user/subscription", "xi-api-key", ""),
]


def ai_row(label, data, old_top):
    """One LIMITS row from an API answer: credits left, bar = left / the most we've seen (Kie has no cap)."""
    if label == "Kie.ai":
        left = float(data["data"])
        top = max(left, old_top or 0)
        return {"label": label, "left": left, "frac": left / top if top else 0, "top": top, "note": "credits"}
    left = float(data["character_limit"]) - float(data["character_count"])
    reset = datetime.fromtimestamp(int(data.get("next_character_count_reset_unix") or 0)).strftime("%b %d")
    return {"label": label, "left": left, "frac": left / float(data["character_limit"] or 1), "note": "chars, resets " + reset}


def ai_credits(old):
    import urllib.request
    try:
        with open(os.path.join(HERE, "keys.json"), encoding="utf-8") as fh:
            keys = json.load(fh)
    except Exception:
        keys = {}
    tops = {o.get("label"): o.get("top") for o in (old or [])}
    rows = []
    for label, env, name, url, head, pre in AI:
        key = os.environ.get(env) or keys.get(name)
        if not key:
            continue
        try:
            req = urllib.request.Request(url, headers={head: pre + key, "User-Agent": "claude-deck"})
            with urllib.request.urlopen(req, timeout=15) as r:
                rows.append(ai_row(label, json.load(r), tops.get(label)))
        except Exception as e:  # bad key or offline: show the row with the reason, never the key
            rows.append({"label": label, "left": None, "frac": 0, "note": type(e).__name__})
    return rows


if __name__ == "__main__" and "--test" in sys.argv:
    k = ai_row("Kie.ai", {"code": 200, "data": 50}, 200)
    assert k["left"] == 50 and k["frac"] == 0.25 and k["top"] == 200
    e = ai_row("ElevenLabs", {"character_count": 2500, "character_limit": 10000, "next_character_count_reset_unix": 1767225600}, None)
    assert e["left"] == 7500 and e["frac"] == 0.75
    print("ok"); sys.exit()


if __name__ == "__main__":
    r = compute()
    try:
        with open(os.path.join(HERE, "stats.json"), encoding="utf-8") as fh:
            prev = json.load(fh)
    except Exception:
        prev = {}
    r["higgs"] = higgs(prev.get("higgs"))
    r["ai"] = ai_credits(prev.get("ai"))
    tmp = os.path.join(HERE, "stats.json.tmp")
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(r, fh)
    os.replace(tmp, os.path.join(HERE, "stats.json"))
    if "--print" in sys.argv:
        print(json.dumps(r, indent=1)[:1500])
