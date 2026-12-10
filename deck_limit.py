"""Limit watch: tokens used in the current 5-hour Claude window, from local transcripts.
Writes limit.json next to this file. Window = ccusage style: starts at the first message
(floored to the hour), lasts 5h; a gap over 5h starts a new one. No % (the plan cap is not
public), only tokens and the reset time. Reads only files touched in the last 12h."""
import glob, json, os, sys, time
from datetime import datetime, timezone, timedelta

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(os.path.expanduser("~"), ".claude", "projects")
WIN = timedelta(hours=5)


def events(now, hours=12):
    cut = now - timedelta(hours=hours)
    seen = set()
    for f in glob.glob(os.path.join(ROOT, "*", "*.jsonl")):
        try:
            if datetime.fromtimestamp(os.path.getmtime(f), timezone.utc) < cut:
                continue
            with open(f, encoding="utf-8", errors="ignore") as fh:
                for line in fh:
                    if '"usage"' not in line:
                        continue
                    try:
                        d = json.loads(line)
                        u = d["message"]["usage"]
                        ts = datetime.fromisoformat(d["timestamp"].replace("Z", "+00:00"))
                    except Exception:
                        continue
                    key = (d["message"].get("id"), d.get("requestId"))
                    if key != (None, None):
                        if key in seen:
                            continue
                        seen.add(key)
                    if ts >= cut:
                        yield ts, int(u.get("input_tokens", 0)) + int(u.get("output_tokens", 0)) \
                            + int(u.get("cache_creation_input_tokens", 0))
        except OSError:
            continue


def compute(now=None):
    now = now or datetime.now(timezone.utc)
    ev = sorted(events(now))
    start, tot, msgs, last = None, 0, 0, None
    for ts, n in ev:
        if start is None or ts >= start + WIN or (last and ts - last > WIN):
            start, tot, msgs = ts.replace(minute=0, second=0, microsecond=0), 0, 0
        tot += n; msgs += 1; last = ts
    if start is None or now >= start + WIN:
        return {"active": False, "tokens": 0, "msgs": 0, "reset": "", "checked": now.isoformat()}
    return {"active": True, "tokens": tot, "msgs": msgs, "start": start.isoformat(),
            "reset": (start + WIN).astimezone().strftime("%I:%M%p").lstrip("0").lower(),
            "mins_left": int((start + WIN - now).total_seconds() // 60), "checked": now.isoformat()}


if __name__ == "__main__":
    r = compute()
    tmp = os.path.join(HERE, "limit.json.tmp")
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(r, fh)
    os.replace(tmp, os.path.join(HERE, "limit.json"))
    if "--print" in sys.argv:
        print(r)
