"""Codex chats for Claude Deck (user, 2026-12-11: "synced with Codex, click the pane, land on that chat").

The Codex desktop app keeps its threads in ~/.codex/state_5.sqlite and their turns in thread_history_1.sqlite;
the rollout .jsonl files the deck used to read stop being written once a thread lives in the app, so the deck
went stale. This reads both databases read-only and writes one card per recent thread into the deck's agy\\ folder,
in the same shape the deck already shows. Working = the newest turn is still in progress.
Run once per call (the deck calls it when the databases change). --test runs the self-check.
"""
import json
import os
import sqlite3
import sys
import time

DECK = os.path.dirname(os.path.abspath(__file__))
CARDS = os.path.join(DECK, "agy")
HOME = os.path.join(os.path.expanduser("~"), ".codex")
WINDOW_MS = 6 * 3600 * 1000  # same as the deck's $AgyGoneMs


def ro(path):
    return sqlite3.connect("file:%s?mode=ro" % path.replace("\\", "/"), uri=True, timeout=2)


def ms(v_ms, v_s):
    return int(v_ms) if v_ms else int(v_s or 0) * 1000


def is_subagent(source):
    return str(source or "").lstrip().startswith("{")  # guardian reviews and other helper threads


def status_of(turn_status, read=False):
    # read = Codex's own receipt says the newest turn was seen (first_unread_turn is empty)
    if turn_status == "inProgress":
        return "working"
    return "idle" if read else "done"


def card(t, turn_status, old, read=False):
    label = (t["name"] or t["title"] or "Codex chat").strip().replace("\n", " ")
    if len(label) > 60:
        label = label[:59] + "…"
    st = status_of(turn_status, read)
    upd = ms(t["updated_at_ms"], t["updated_at"])
    # Marked checked in the deck and nothing new in this thread since: keep it checked, don't turn it green again.
    if old and old.get("activity") == "checked" and st == "done" and upd <= (old.get("updatedAt") or 0):
        return old
    since = old["since"] if old and old.get("status") == st and old.get("since") else upd
    return {"id": t["id"], "kind": "codex", "label": label, "labelFrom": "codex", "status": st, "activity": st,
            "model": t["model"] or "", "cwd": t["cwd"] or "", "startedAt": ms(t["created_at_ms"], t["created_at"]),
            "since": since, "updatedAt": upd, "contextPct": 0}


def sync():
    now = int(time.time() * 1000)
    db = ro(os.path.join(HOME, "state_5.sqlite"))
    db.row_factory = sqlite3.Row
    rows = db.execute("select id, created_at, created_at_ms, updated_at, updated_at_ms, source, title, name, model, cwd, archived "
                      "from threads where coalesce(updated_at_ms, updated_at * 1000) > ?", (now - WINDOW_MS,)).fetchall()
    db.close()
    turns = {}
    try:
        h = ro(os.path.join(HOME, "thread_history_1.sqlite"))
        ids = [r["id"] for r in rows]
        if ids:
            q = ("select thread_id, status from thread_turns t where thread_id in (%s) and rollout_ordinal = "
                 "(select max(rollout_ordinal) from thread_turns where thread_id = t.thread_id)") % ",".join("?" * len(ids))
            turns = dict(h.execute(q, ids).fetchall())
        h.close()
    except sqlite3.Error:
        pass
    try:
        db = ro(os.path.join(HOME, "state_5.sqlite"))
        seen = dict(db.execute("select thread_id, first_unread_turn from thread_read_receipts").fetchall())
        db.close()
    except sqlite3.Error:
        seen = {}
    os.makedirs(CARDS, exist_ok=True)
    wrote = 0
    for t in rows:
        path = os.path.join(CARDS, t["id"] + ".json")
        if t["archived"] or is_subagent(t["source"]):
            if os.path.exists(path):
                os.remove(path)
            continue
        try:
            old = json.load(open(path, encoding="utf-8"))
        except (OSError, ValueError):
            old = None
        c = card(t, turns.get(t["id"]), old, t["id"] in seen and not seen[t["id"]])
        if c != old:
            tmp = path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(c, f, ensure_ascii=False, separators=(",", ":"))
            os.replace(tmp, path)
            wrote += 1
    return len(rows), wrote


def selftest():
    assert is_subagent('{"subagent":{"other":"guardian"}}') and not is_subagent("vscode")
    assert status_of("inProgress") == "working" and status_of("completed") == "done" and status_of(None) == "done"
    assert status_of("completed", True) == "idle" and status_of("inProgress", True) == "working"
    t = {"id": "x", "name": None, "title": "a" * 80, "updated_at_ms": 5000, "updated_at": 5, "created_at_ms": None,
         "created_at": 2, "model": None, "cwd": None}
    c = card(t, "inProgress", {"status": "working", "since": 1000})
    assert c["status"] == "working" and c["since"] == 1000 and len(c["label"]) == 60 and c["startedAt"] == 2000
    assert card(t, "completed", {"status": "working", "since": 1000})["since"] == 5000
    print("ok")


if __name__ == "__main__":
    if "--test" in sys.argv:
        selftest()
    else:
        try:
            print("threads %d, cards written %d" % sync())
        except sqlite3.Error as e:
            print("codex db busy or missing: %s" % e)
