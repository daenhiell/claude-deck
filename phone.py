# Claude Deck phone page: every chat on your phone over your home Wi-Fi.
# The user picked the phone over a Bluetooth board, 2026-12-03.
# Started and stopped by the deck (General > Phone page). Standard library only.
#
# Safety: only private (LAN) addresses get an answer. A phone pairs once with
# the 6-digit PIN shown in the deck (5 wrong tries and the PIN changes, with a
# 30 s wait); after that it holds a long random key in a cookie, and only the
# key's hash is kept on disk. It can do three things: see the chats, answer a
# chat's open question, and send a chat a message. Permission prompts stay in
# the Claude app (the org's security plugin keeps them there). Plain http, so
# home Wi-Fi only. Stops when the deck that started it stops.
import argparse
import ctypes
import glob
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import sys
import socket
import threading
import time
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

ap = argparse.ArgumentParser()
ap.add_argument("--port", type=int, default=8790)
ap.add_argument("--host", default="0.0.0.0")
ap.add_argument("--dir", required=True)
ap.add_argument("--stores", required=True)
ap.add_argument("--parent", type=int, default=0)
# Where chat transcripts live, ';'-separated (Claude chats: <root>/<project>/<id>.jsonl).
ap.add_argument("--projects", default="")
ap.add_argument("--agy-brain", default=os.path.join(os.path.expanduser("~"), ".gemini", "antigravity", "brain"))
args = ap.parse_args()
args.projects = args.projects or os.path.join(os.path.expanduser("~"), ".claude", "projects")
AGY_BRAIN = args.agy_brain

DECK = args.dir
ANSWERS = os.path.join(DECK, "answers")
SAY = os.path.join(DECK, "say")
STATE = os.path.join(DECK, "phone.json")
DEVICES = os.path.join(DECK, "phone-devices.json")
GONE_MS = 60000
ID_RE = re.compile(r"^[A-Za-z0-9-]{8,64}$")
ASK_RE = re.compile(r"^[a-z0-9-]{8,64}$")
lock = threading.Lock()
pin = {"code": "", "bad": 0, "wait_until": 0.0}


def write_json(path, obj):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f)
    os.replace(tmp, path)


def new_pin(error=""):
    pin["code"] = f"{secrets.randbelow(10**6):06d}"
    pin["bad"] = 0
    state = {"pin": pin["code"], "port": args.port, "pid": os.getpid(), "started": int(time.time() * 1000)}
    if error:
        state["error"] = error
    write_json(STATE, state)


def devices():
    try:
        with open(DEVICES, encoding="utf-8") as f:
            return set(json.load(f))
    except Exception:
        return set()


def key_hash(k):
    return hashlib.sha256(k.encode()).hexdigest()


def agents():
    now = time.time() * 1000
    out = {}
    for d in args.stores.split(";"):
        if not d:
            continue
        for path in glob.glob(os.path.join(d, "session-deck*.json")):
            try:
                with open(path, encoding="utf-8-sig") as f:
                    data = json.load(f)
            except Exception:
                continue
            for k, a in data.items():
                if not k.startswith("agent:") or not isinstance(a, dict):
                    continue
                if now - float(a.get("updatedAt") or 0) > GONE_MS:
                    continue
                ask = a.get("ask") if isinstance(a.get("ask"), dict) else None
                keep = ("id", "kind", "tool", "detail", "description", "questions", "open", "chatOnly", "askedAt")
                out[str(a.get("id"))] = {
                    "id": a.get("id"),
                    "label": a.get("label"),
                    "status": a.get("status"),
                    "activity": a.get("activity"),
                    "model": a.get("model"),
                    "contextPct": a.get("contextPct"),
                    "since": a.get("since"),
                    "ask": {k2: ask.get(k2) for k2 in keep} if ask else None,
                }
    # The deck's own view of each chat (sidebar name, status line, critter row),
    # so the phone draws the same tiles as the PC (user, 2026-12-03).
    try:
        with open(os.path.join(DECK, "phone-view.json"), encoding="utf-8-sig") as f:
            view = {str(v.get("id")): v for v in (json.load(f).get("chats") or []) if isinstance(v, dict)}
        have_view = True
    except Exception:
        view = {}
        have_view = False
    for k, a in out.items():
        v = view.get(k)
        if v:
            a["label"] = v.get("label") or a["label"]
            a["line"] = v.get("line")
            a["row"] = v.get("row")
            a["sleeping"] = bool(v.get("sleeping"))
    # Synced with the PC deck (user, 2026-12-03: "dapat synced sa claude deck"):
    # the deck's view decides which chats show and in what order, so hidden
    # chats stay hidden and chats added by hand show too. The store only adds
    # what the phone needs for answering.
    if have_view:
        synced = []
        for v in view.values():
            k = str(v.get("id"))
            a = out.get(k) or {"id": k, "activity": "", "model": "", "contextPct": 0, "since": None, "ask": None,
                               "label": v.get("label"), "line": v.get("line"), "row": v.get("row"), "sleeping": bool(v.get("sleeping"))}
            a["status"] = v.get("status") or a.get("status")
            a["kind"] = v.get("kind") or "claude"
            synced.append(a)
        return synced
    order = {"needs": 0, "working": 1, "done": 2, "idle": 3}
    return sorted(out.values(), key=lambda a: (order.get(a["status"], 9), str(a.get("label") or "")))


# ---- Chat view (user, 2026-12-07: "make me access sa chats dito sa claude code") ----
# The phone reads a chat's own transcript: only your messages and the AI's text,
# no tool calls or tool output. Only chats the deck shows can be read.
SYS_RE = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
KEEP_MSGS = 60
MAX_TEXT = 20000


def tail_lines(path, limit=800000):
    with open(path, "rb") as f:
        f.seek(0, 2)
        size = f.tell()
        f.seek(max(0, size - limit))
        data = f.read()
    lines = data.split(b"\n")
    return lines[1:] if size > limit else lines  # the first line of a cut tail is partial


def claude_messages(path):
    out = []
    for raw in tail_lines(path):
        try:
            e = json.loads(raw)
        except Exception:
            continue
        t = e.get("type")
        if t not in ("user", "assistant") or e.get("isMeta") or e.get("isSidechain"):
            continue
        c = (e.get("message") or {}).get("content")
        if isinstance(c, str):
            parts = [c]
        elif isinstance(c, list):
            parts = [b.get("text") or "" for b in c if isinstance(b, dict) and b.get("type") == "text"]
        else:
            continue
        text = SYS_RE.sub("", "\n".join(p for p in parts if p)).strip()
        # Tool results have no text block; "<...>" user lines are app notices, not you.
        if not text or (t == "user" and text.startswith("<")):
            continue
        out.append({"role": "you" if t == "user" else "ai", "text": text, "at": e.get("timestamp")})
    return out


def agy_messages(path):
    out = []
    for raw in tail_lines(path):
        try:
            e = json.loads(raw)
        except Exception:
            continue
        c = e.get("content")
        role = {"USER_EXPLICIT": "you", "MODEL": "ai"}.get(e.get("source"))
        if role and isinstance(c, str) and c.strip():
            out.append({"role": role, "text": c.strip(), "at": e.get("created_at")})
    return out


def merged(msgs):
    m = []
    for x in msgs:
        if m and m[-1]["role"] == x["role"]:
            m[-1]["text"] += "\n\n" + x["text"]
            m[-1]["at"] = x["at"] or m[-1]["at"]
        else:
            m.append(dict(x))
    m = m[-KEEP_MSGS:]
    for x in m:
        if len(x["text"]) > MAX_TEXT:
            x["text"] = x["text"][-MAX_TEXT:]
            x["cut"] = True
    return m


def chat_messages(chat):
    cid = str(chat["id"])  # already checked against ID_RE, so no glob characters
    if chat.get("kind") == "codex":
        return None  # shortcut: Codex messages are not read yet; the tile only shows its status
    if chat.get("kind") == "agy":
        p = os.path.join(AGY_BRAIN, cid, ".system_generated", "logs", "transcript.jsonl")
        return merged(agy_messages(p)) if os.path.isfile(p) else None
    for root in args.projects.split(";"):
        if root:
            hits = glob.glob(os.path.join(root, "*", cid + ".jsonl"))
            if hits:
                return merged(claude_messages(hits[0]))
    return None


PAGE_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "phone_page.html")


def page():
    # Read on every request, so a page edit shows on the next reload without a restart.
    with open(PAGE_FILE, "rb") as f:
        return f.read()


class Handler(BaseHTTPRequestHandler):
    server_version = "ClaudeDeck"
    sys_version = ""

    def log_message(self, *a):
        pass

    def lan(self):
        try:
            ip = ipaddress.ip_address(self.client_address[0])
        except ValueError:
            return False
        if getattr(ip, "ipv4_mapped", None):
            ip = ip.ipv4_mapped
        return (ip.is_private or ip.is_loopback) and host_ok(self.headers.get("Host") or "")

    def key_ok(self):
        m = re.search(r"(?:^|;\s*)deck=([A-Za-z0-9_-]{20,})", self.headers.get("Cookie") or "")
        return bool(m) and key_hash(m.group(1)) in devices()

    def reply(self, code, body, ctype="application/json", extra=None):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy",
                         "default-src 'none'; manifest-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src 'self'; frame-ancestors 'none'")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            return None
        if n <= 0 or n > 20000:
            return None
        try:
            return json.loads(self.rfile.read(n))
        except Exception:
            return None

    def do_GET(self):
        if not self.lan():
            return self.reply(403, {"error": "home network only"})
        path = self.path.split("?")[0]
        if path in ("/", "/index.html"):
            return self.reply(200, page(), "text/html")
        if path == "/manifest.json":
            # shortcut: home-screen install only, no offline cache; upgrade if push or offline is wanted
            m = {"name": "Claude Deck", "short_name": "Deck", "start_url": "/", "display": "standalone",
                 "background_color": "#262624", "theme_color": "#262624",
                 "icons": [{"src": "/icon-512.png", "sizes": "512x512", "type": "image/png", "purpose": "any"}]}
            return self.reply(200, m, "application/manifest+json")
        if path in ("/logo.png", "/icon-512.png", "/claude.png", "/critters.png", "/critters.json"):
            name = path[1:]
            try:
                p = os.path.join(DECK, name)
                if not os.path.exists(p): p = os.path.join(DECK, "starter", name)   # downloaded copies: the starter art
                if not os.path.exists(p) and name == "icon-512.png": p = os.path.join(DECK, "starter", "logo.png")
                with open(p, "rb") as f:
                    return self.reply(200, f.read(), "image/png" if name.endswith(".png") else "application/json")
            except OSError:
                return self.reply(404, {"error": "not found"})
        if path == "/api/state":
            if not self.key_ok():
                return self.reply(401, {"error": "pair this phone"})
            return self.reply(200, {"chats": agents()})
        if path == "/api/chat":
            if not self.key_ok():
                return self.reply(401, {"error": "pair this phone"})
            cid = (parse_qs(urlparse(self.path).query).get("id") or [""])[0]
            if not ID_RE.match(cid):
                return self.reply(400, {"error": "bad chat id"})
            chat = next((c for c in agents() if str(c["id"]) == cid), None)
            if not chat:
                return self.reply(404, {"error": "That chat is gone."})
            try:
                msgs = chat_messages(chat)
            except OSError:
                msgs = None
            kind = chat.get("kind") or "claude"
            return self.reply(200, {"id": cid, "kind": kind, "canSend": kind not in ("agy", "codex"),
                                    "found": msgs is not None, "messages": msgs or []})
        return self.reply(404, {"error": "not found"})

    def do_POST(self):
        if not self.lan():
            return self.reply(403, {"error": "home network only"})
        # A header a page on another site cannot send without asking first.
        if self.headers.get("X-Deck") != "1":
            return self.reply(403, {"error": "bad request"})
        b = self.body()
        if not isinstance(b, dict):
            return self.reply(400, {"error": "bad request"})
        path = self.path.split("?")[0]
        if path == "/api/pair":
            return self.pair(b)
        if not self.key_ok():
            return self.reply(401, {"error": "pair this phone"})
        if path == "/api/answer":
            return self.answer(b)
        if path == "/api/say":
            return self.say(b)
        if path == "/api/seen":
            return self.seen(b)
        return self.reply(404, {"error": "not found"})

    def seen(self, b):
        # A done chat opened on the phone: the deck reads this and marks it checked, as on the PC.
        cid = str(b.get("id") or "")
        if not ID_RE.match(cid):
            return self.reply(400, {"error": "bad id"})
        with lock:
            f = os.path.join(DECK, "phone-seen.json")
            try:
                with open(f, encoding="utf-8") as fh:
                    d = json.load(fh)
                d = d if isinstance(d, dict) else {}
            except Exception:
                d = {}
            d[cid] = int(time.time() * 1000)
            d = dict(sorted(d.items(), key=lambda kv: kv[1])[-200:])
            write_json(f, d)
        return self.reply(200, {"ok": True})

    def pair(self, b):
        with lock:
            if time.time() < pin["wait_until"]:
                return self.reply(429, {"error": "Too many tries. Wait 30 seconds, then use the new PIN."})
            given = str(b.get("pin") or "")
            if not hmac.compare_digest(given.encode(), pin["code"].encode()):
                pin["bad"] += 1
                if pin["bad"] >= 5:
                    pin["wait_until"] = time.time() + 30
                    new_pin()
                time.sleep(1)
                return self.reply(403, {"error": "Wrong PIN."})
            key = secrets.token_urlsafe(32)
            d = devices()
            d.add(key_hash(key))
            write_json(DEVICES, sorted(d))
            new_pin()  # one PIN, one phone
        cookie = f"deck={key}; Max-Age=31536000; Path=/; HttpOnly; SameSite=Strict"
        return self.reply(200, {"ok": True}, extra={"Set-Cookie": cookie})

    def answer(self, b):
        ask_id = str(b.get("askId") or "")
        answers = b.get("answers")
        if not ASK_RE.match(ask_id) or not isinstance(answers, dict):
            return self.reply(400, {"error": "bad answer"})
        chat = next((c for c in agents() if c["ask"] and c["ask"].get("id") == ask_id), None)
        if not chat:
            return self.reply(404, {"error": "That question is gone."})
        ask = chat["ask"]
        if ask.get("kind") != "question" or ask.get("chatOnly") or not ask.get("open"):
            return self.reply(409, {"error": "Answer this one in the Claude app."})
        texts = [q.get("question") for q in (ask.get("questions") or []) if isinstance(q, dict)]
        clean = {}
        for q in texts:
            v = answers.get(q)
            if not isinstance(v, str) or not v.strip() or len(v) > 2000:
                return self.reply(400, {"error": "Answer every question."})
            clean[q] = v.strip()
        os.makedirs(ANSWERS, exist_ok=True)
        write_json(os.path.join(ANSWERS, ask_id + ".json"), {"answers": clean, "askId": ask_id})
        return self.reply(200, {"ok": True})

    def say(self, b):
        chat_id = str(b.get("id") or "")
        text = b.get("text")
        if not ID_RE.match(chat_id) or not isinstance(text, str) or not text.strip() or len(text) > 4000:
            return self.reply(400, {"error": "bad message"})
        chat = next((c for c in agents() if str(c["id"]) == chat_id), None)
        if not chat:
            return self.reply(404, {"error": "That chat is gone."})
        if chat.get("kind") in ("agy", "codex"):
            return self.reply(409, {"error": "Antigravity and Codex chats are view only."})
        os.makedirs(SAY, exist_ok=True)
        now = int(time.time() * 1000)
        msg = {"n": uuid.uuid4().hex, "text": text.strip(), "at": now, "from": "phone"}
        # One file per message, same queue as the deck's talk panel (<id>.<ms>-<rand>.json, oldest sent first).
        write_json(os.path.join(SAY, f"{chat_id}.{now}-{secrets.token_hex(3)}.json"), msg)
        return self.reply(200, {"ok": True})


# ---- Phone notifications (user, 2026-12-09: "mag-notif siya kapag tapos na yung task mo") ----
# A push through ntfy (the ntfy app on the phone, subscribed to the topic in General) when a chat
# finishes or needs you. Works away from home Wi-Fi. ntfy.sh is public: anyone who knows the topic
# can read the pushes, so the topic is long and random and chat names are only sent if switched on.
SETTINGS = os.path.join(DECK, "settings.json")
TOPIC_RE = re.compile(r"^[A-Za-z0-9_-]{16,64}$")


def notify_settings():
    try:
        with open(SETTINGS, encoding="utf-8-sig") as f:
            s = json.load(f)
    except (OSError, ValueError):
        return None
    topic = str(s.get("notifyTopic") or "")
    if not s.get("phoneNotify") or not TOPIC_RE.match(topic):
        return None
    server = str(s.get("notifyServer") or "https://ntfy.sh").rstrip("/")
    if not server.startswith("https://"):
        return None
    return {"server": server, "topic": topic, "titles": bool(s.get("notifyTitles"))}


def host_ok(host):
    """The page is opened by address (http://<pc ip>:port/) or localhost, never by a name. Refusing every other
    Host stops DNS rebinding: a web page whose name points at this PC would otherwise pass the private-IP check."""
    h = host.strip().lower()
    if h.startswith("["):
        h = h[1:h.find("]")] if "]" in h else ""
    elif h.count(":") == 1:
        h = h.split(":")[0]
    if h == "localhost":
        return True
    try:
        ipaddress.ip_address(h)
        return True
    except ValueError:
        return False


def lan_ip():
    # The address the phone page is on (no packet is sent: UDP connect only picks the route).
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as u:
            u.connect(("10.255.255.255", 1))
            return u.getsockname()[0]
    except OSError:
        return ""


def push_text(events, titles):
    """(title, body, tags, priority, chat id or '') for a list of (status, label, id) that just changed."""
    needs = [e for e in events if e[0] == "needs"]
    done = [e for e in events if e[0] == "done"]
    first = (needs or done)[0]
    if len(events) == 1:
        name = first[1] if titles and first[1] else "A chat"
        if needs:
            return name + " needs you", "Tap to answer.", "raising_hand", "high", first[2]
        return name + " is done", "Tap to read it.", "white_check_mark", "default", first[2]
    parts = []
    if needs:
        parts.append(f"{len(needs)} need{'' if len(needs) > 1 else 's'} you")
    if done:
        parts.append(f"{len(done)} done")
    body = ", ".join(e[1] for e in events if e[1])[:300] if titles else "Tap to see them."
    return "Claude Deck: " + ", ".join(parts), body, "raising_hand" if needs else "white_check_mark", "high" if needs else "default", ""


def send_push(cfg, title, body, tags, prio, click):
    # JSON publish (to the server root), so chat names with emoji or accents arrive intact.
    msg = {"topic": cfg["topic"], "title": title, "message": body, "tags": [tags],
           "priority": 4 if prio == "high" else 3}
    if click:
        msg["click"] = click
    req = urllib.request.Request(cfg["server"], data=json.dumps(msg).encode("utf-8"),
                                 headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, timeout=8) as r:
        return r.status


def notify_loop():
    seen = None  # id -> status; None until the first look, so chats already done at start don't ping
    failed = False
    while True:
        time.sleep(3)
        try:
            cfg = notify_settings()
            now = {str(c["id"]): (str(c.get("status") or ""), str(c.get("label") or "")) for c in agents()}
            if seen is not None and cfg:
                events = [(st, lab, cid) for cid, (st, lab) in now.items()
                          if st in ("needs", "done") and seen.get(cid) != st]
                if events:
                    title, body, tags, prio, cid = push_text(events, cfg["titles"])
                    ip = lan_ip()
                    click = f"http://{ip}:{args.port}/" + (f"#/chat/{cid}" if cid else "") if ip else ""
                    seen = {k: v[0] for k, v in now.items()}   # first: a failed push is not retried every 3 s
                    send_push(cfg, title, body, tags, prio, click)
            seen = {k: v[0] for k, v in now.items()}
            failed = False
        except Exception as e:  # a failed push must not stop the page; log once per outage, not every 3 s
            if not failed:
                write_note(f"push failed: {e}")
            failed = True


def write_note(msg):
    try:
        with open(os.path.join(DECK, "ClaudeDeck.log"), "a", encoding="utf-8") as f:
            f.write(time.strftime("%Y-%m-%dT%H:%M:%S") + " phone " + msg + "\n")
    except OSError:
        pass


def watch_parent():
    # Stop with the deck that started this. (os.kill(pid, 0) would end it on Windows.)
    k = ctypes.windll.kernel32
    h = k.OpenProcess(0x00100000, False, args.parent)  # SYNCHRONIZE
    if h:
        k.WaitForSingleObject(h, 0xFFFFFFFF)
    try:
        os.remove(STATE)
    except OSError:
        pass
    os._exit(0)


def main():
    os.makedirs(DECK, exist_ok=True)
    if args.parent:
        threading.Thread(target=watch_parent, daemon=True).start()
    try:
        srv = ThreadingHTTPServer((args.host, args.port), Handler)
    except OSError as e:
        write_json(STATE, {"error": f"port {args.port} is busy ({e.strerror})", "pid": os.getpid()})
        sys.exit(1)
    new_pin()
    threading.Thread(target=notify_loop, daemon=True).start()
    srv.serve_forever()


if __name__ == "__main__":
    main()
