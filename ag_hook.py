# Antigravity -> Claude Deck (user, 2026-12-07: "lagyan mo sa claude deck ng antigravity").
# Antigravity runs this on its hooks (~/.gemini/config/hooks.json): it gets the
# event as JSON on stdin and keeps one card per conversation in
# ~/.claude/claude-deck/agy/<conversationId>.json, which the deck shows as a tile.
# It never blocks Antigravity: it always exits 0, and on PreToolUse it answers
# "allow", which hands the call on to Antigravity's own permission rules.
# Standard library only.
import json
import os
import re
import sys
import time

AGY_DIR = os.environ.get("CLAUDE_DECK_AGY_DIR") or os.path.join(os.path.expanduser("~"), ".claude", "claude-deck", "agy")
ID_RE = re.compile(r"^[A-Za-z0-9-]{8,64}$")
# Antigravity tool names -> the deck's activity words (the deck turns them into one-word verbs).
TOOL_WORDS = [
    (r"run_command|terminal", "running a command"),
    (r"view_file|read|list_dir", "reading files"),
    (r"write|replace|edit", "editing files"),
    (r"search|grep|find", "searching"),
    (r"browser", "browsing"),
]


def cut(text, n):
    text = " ".join(str(text or "").split())
    return text if len(text) <= n else text[: n - 1] + "…"


def update(p, event, cid):
    path = os.path.join(AGY_DIR, cid + ".json")
    try:
        with open(path, encoding="utf-8") as f:
            card = json.load(f)
    except Exception:
        card = {}
    now = int(time.time() * 1000)
    old = card.get("status")
    status, act = old or "idle", card.get("activity") or ""
    if event == "SessionStart":
        status, act = "idle", "started"
    elif event in ("PreInvocation", "PostInvocation", "PostToolUse"):
        status, act = "working", (act if event == "PostToolUse" else "thinking")
    elif event == "PreToolUse":
        name = str((p.get("toolCall") or {}).get("name") or "a tool")
        status = "working"
        act = next((w for pat, w in TOOL_WORDS if re.search(pat, name, re.I)), "using " + name)
    elif event == "Stop":
        status, act = "done", "done"
    else:
        return
    paths = p.get("workspacePaths") or []
    cwd = str(paths[0] if paths else (p.get("cwd") or card.get("cwd") or ""))
    # Named after the first prompt, like the Claude chats; the folder name until there is one.
    label, label_from = card.get("label"), card.get("labelFrom")
    if label_from != "prompt" and p.get("lastUserInput"):
        label, label_from = cut(p.get("lastUserInput"), 60), "prompt"
    if not label:
        label, label_from = os.path.basename(cwd.rstrip("\\/")) or "Antigravity", "folder"
    card["labelFrom"] = label_from
    card.update({
        "id": cid, "kind": "agy", "label": label, "status": status, "activity": act,
        "model": str(p.get("modelName") or card.get("model") or ""),
        "cwd": cwd, "startedAt": card.get("startedAt") or now,
        "since": now if status != old else (card.get("since") or now),
        "updatedAt": now, "contextPct": 0,
    })
    os.makedirs(AGY_DIR, exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(card, f)
    os.replace(tmp, path)


def main():
    try:
        p = json.loads(sys.stdin.read() or "{}")
    except Exception:
        p = {}
    event = str(p.get("hookEventName") or "")
    cid = str(p.get("conversationId") or "")
    if ID_RE.match(cid):
        try:
            update(p, event, cid)
        except Exception:
            pass  # the deck is a nice-to-have; never get in Antigravity's way
    print(json.dumps({"decision": "allow"} if event == "PreToolUse" else {}))


if __name__ == "__main__":
    main()
