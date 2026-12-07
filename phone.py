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
import threading
import time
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
KEEP_MSGS = 40
MAX_TEXT = 6000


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
    if chat.get("kind") == "agy":
        p = os.path.join(AGY_BRAIN, cid, ".system_generated", "logs", "transcript.jsonl")
        return merged(agy_messages(p)) if os.path.isfile(p) else None
    for root in args.projects.split(";"):
        if root:
            hits = glob.glob(os.path.join(root, "*", cid + ".jsonl"))
            if hits:
                return merged(claude_messages(hits[0]))
    return None


PAGE = r"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#0B0B0B">
<link rel="icon" href="/logo.png">
<link rel="apple-touch-icon" href="/logo.png">
<title>Claude Deck</title>
<style>
:root{--bg:#0B0B0B;--side:#121212;--card:#181818;--line:#262626;--line2:#363636;--ink:#EEEEEE;--gray:#8D8D8D;--dim:#5D5D5D;--or:#FF5A0A}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.4 "Segoe UI",system-ui,-apple-system,Roboto,sans-serif;padding:0 16px 220px}
header{display:flex;align-items:center;justify-content:space-between;padding:16px 0 12px;border-bottom:1px solid var(--line);position:sticky;top:0;background:var(--bg);z-index:2}
h1{font-size:16px;margin:0;font-weight:600}
.counts{color:var(--gray);font-size:12px}
.counts b{color:var(--or)}
.label{font-size:10px;font-weight:700;letter-spacing:.06em;color:var(--dim);margin:20px 0 8px}
.chat{background:var(--card);border:1px solid var(--line);padding:12px 14px;margin-bottom:8px}
.chat.needs{border-color:var(--or)}
.row{display:flex;justify-content:space-between;align-items:center;gap:8px}
.name{font-weight:600;font-size:15px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.pill{font-size:10px;font-weight:700;padding:2px 7px;border:1px solid var(--line2);color:var(--gray);white-space:nowrap}
.pill.needs{background:var(--or);border-color:var(--or);color:#0A0A0A}
.pill.working{color:var(--ink)}
.act{color:var(--gray);font-size:12px;margin-top:3px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.q{margin-top:12px;border-top:1px solid var(--line);padding-top:10px}
.qh{font-size:10px;font-weight:700;color:var(--gray);text-transform:uppercase;letter-spacing:.06em}
.qt{font-size:16px;font-weight:600;margin:4px 0 8px}
.opt{display:block;width:100%;text-align:left;background:var(--bg);color:var(--ink);border:1px solid var(--line2);padding:10px 12px;margin-bottom:6px;font:inherit}
.opt.on{border-color:var(--ink);background:#202020}
.opt small{display:block;color:var(--gray);font-size:12px}
input,textarea,select{width:100%;background:var(--bg);color:var(--ink);border:1px solid var(--line2);padding:10px;font:inherit;border-radius:0}
textarea{min-height:64px;resize:vertical}
.btn{background:var(--ink);color:#121212;border:1px solid var(--ink);font:inherit;font-weight:600;padding:9px 16px;margin-top:8px}
.btn[disabled]{opacity:.4}
.note{color:var(--gray);font-size:12px;margin-top:8px}
.note.or{color:var(--or)}
.mono{font-family:"Cascadia Mono",Consolas,monospace;font-size:12px;background:var(--side);border:1px solid var(--line);padding:8px;margin-top:8px;word-break:break-all}
#talk{position:fixed;left:0;right:0;bottom:0;background:var(--side);border-top:1px solid var(--line);padding:12px 16px calc(12px + env(safe-area-inset-bottom))}
#talk .row{margin-top:8px}
#talk .btn{margin-top:0;flex:none}
#pair{max-width:360px;margin:40px auto}
#pair input{font-size:28px;letter-spacing:.3em;text-align:center;font-family:"Cascadia Mono",Consolas,monospace}
.hide{display:none}
/* The deck view: the same tiles as the floating deck on the PC, full screen. */
.tools{display:flex;gap:6px;align-items:center}
.tbtn{background:var(--bg);color:var(--ink);border:1px solid #444;font:inherit;font-size:12px;font-weight:600;padding:5px 10px}
.tbtn.on{background:var(--ink);color:#121212;border-color:var(--ink)}
#deck{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;padding-top:12px}
.tile{position:relative;background:var(--card);border:1px solid var(--line);aspect-ratio:1/0.97;display:flex;flex-direction:column;align-items:center;justify-content:flex-end;padding:0 8px 14px;overflow:hidden}
.tile.needs{background:var(--or);border-color:var(--or)}
.tile.done{background:#22C55E;border-color:#22C55E}
.tile canvas{width:62%;image-rendering:pixelated;image-rendering:crisp-edges;margin-bottom:auto;margin-top:12%}
.tile .nm{font-weight:600;font-size:15px;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.tile .ln{color:var(--gray);font-size:12px;max-width:100%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.tile.needs .nm,.tile.needs .ln,.tile.done .nm,.tile.done .ln{color:#0A0A0A}
.tile.sleep canvas{opacity:.55}
.tile.working::after{content:"";position:absolute;left:0;bottom:0;height:2px;width:40%;background:var(--ink);animation:run 1.6s linear infinite}
@keyframes run{from{transform:translateX(-100%)}to{transform:translateX(250%)}}
body.full{padding-bottom:0}
/* Fill the screen (user, 2026-12-03: "lakihan mo, full screen dapat ang
   masasakop, depende kung ilang chat"): the grid takes every pixel under the
   bar, and layoutDeck() picks columns and rows for the number of chats. */
body.full #deck{height:var(--deckH,70vh);grid-template-columns:var(--cols,1fr 1fr);grid-auto-rows:1fr;padding:8px 0}
body.full .tile{aspect-ratio:auto;justify-content:center;gap:2%}
body.full .tile canvas{width:auto;height:var(--critH,40%);margin:0 0 4%}
body.full .tile .nm{font-size:var(--nmF,16px)}
body.full .tile .ln{font-size:var(--lnF,12px)}
/* Phone on its side (user, 2026-12-03: "pede ba nakahiga landscape"): one
   slim top bar, wider and shorter tiles so two rows fit on the screen. */
/* Edge to edge (user, 2026-12-03: "sakop lahat ng space"): in the deck view
   the bar and margins go away and the tiles cover the whole screen. The small
   button in the corner brings the bar back over the tiles. */
body.full{padding:0}
body.full header,body.full #tools{display:none}
body.full #deck{gap:4px;padding:0}
body.full .tile{border:0}
#menu{display:none}
body.full #menu{display:block;position:fixed;top:calc(8px + env(safe-area-inset-top));right:calc(8px + env(safe-area-inset-right));z-index:6;width:36px;height:36px;border:0;background:rgba(0,0,0,.45);color:#fff;font:700 18px/36px "Segoe UI",system-ui,sans-serif;padding:0}
body.full.chrome header{display:flex;position:fixed;left:0;right:0;top:0;padding:10px 56px 10px 16px;background:rgba(11,11,11,.94);z-index:5}
body.full.chrome #tools{display:flex;position:fixed;top:54px;left:16px;z-index:5}
/* A chat's own messages, full screen (user, 2026-12-07). */
#chatv{position:fixed;inset:0;background:var(--bg);z-index:20;display:flex;flex-direction:column}
#chatv.hide,#reply.hide{display:none}
#chatv .top{display:flex;align-items:center;gap:10px;padding:calc(10px + env(safe-area-inset-top)) 14px 10px;border-bottom:1px solid var(--line)}
#chatv .top .name{flex:1;min-width:0}
#msgs{flex:1;overflow-y:auto;padding:12px 14px;-webkit-overflow-scrolling:touch}
.msg{max-width:88%;padding:9px 12px;margin:0 0 8px;white-space:pre-wrap;overflow-wrap:anywhere;border:1px solid var(--line);background:var(--card)}
.msg.you{margin-left:auto;background:#202020;border-color:var(--line2)}
.msg .who{font-size:10px;font-weight:700;color:var(--dim);letter-spacing:.06em;margin-bottom:3px}
#chatAsk{padding:0 14px;max-height:45vh;overflow-y:auto}
#chatAsk:empty{display:none}
#reply{border-top:1px solid var(--line);padding:10px 14px calc(10px + env(safe-area-inset-bottom));background:var(--side)}
#reply textarea{min-height:44px}
#reply .btn{margin-top:0;flex:none}
</style></head><body>
<header><h1><img src="/logo.png" alt="" style="width:26px;height:26px;vertical-align:middle;margin-right:8px;image-rendering:pixelated">claude deck</h1><span class="counts" id="counts"></span></header>
<div class="tools" id="tools" style="padding-top:10px"><button class="tbtn on" id="vDeck">deck</button><button class="tbtn" id="vList">list</button><button class="tbtn" id="vFull">full screen</button></div>
<section id="deck"></section>
<button id="menu" aria-label="menu">&#8943;</button>
<section id="pair" class="hide">
  <p class="label">PAIR THIS PHONE</p>
  <p>Type the PIN from the deck on your PC: <b>General, Phone page</b>.</p>
  <input id="pin" inputmode="numeric" maxlength="6" autocomplete="one-time-code">
  <button class="btn" id="pairBtn">pair</button>
  <p class="note" id="pairNote"></p>
</section>
<main id="list"></main>
<section id="talk" class="hide">
  <div class="label" style="margin-top:0">SEND A CHAT A MESSAGE</div>
  <select id="to"></select>
  <div class="row"><textarea id="say" maxlength="4000" placeholder="type, or tap your keyboard's mic and talk"></textarea></div>
  <div class="row"><span class="note" id="sayNote"></span><button class="btn" id="sayBtn">send</button></div>
</section>
<section id="chatv" class="hide">
  <div class="top"><button class="tbtn" id="back">&larr; back</button><span class="name" id="chatName"></span><span class="pill" id="chatPill"></span></div>
  <div id="msgs"></div>
  <div id="chatAsk"></div>
  <div id="reply"><div class="row"><textarea id="replyBox" maxlength="4000" placeholder="reply, or tap your keyboard's mic and talk"></textarea></div><div class="row"><span class="note" id="replyNote"></span><button class="btn" id="replyBtn">send</button></div></div>
</section>
<script>
"use strict";
const $ = id => document.getElementById(id);
const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = String(text); return e; };
let chats = [], sig = "", picks = {}, other = {}, sent = {}, to = localStorage.getItem("deckTo") || "";
async function api(path, body) {
  const r = await fetch(path, body ? { method: "POST", headers: { "Content-Type": "application/json", "X-Deck": "1" }, body: JSON.stringify(body), credentials: "same-origin" } : { credentials: "same-origin", cache: "no-store" });
  let j = {}; try { j = await r.json(); } catch (e) {}
  return { ok: r.ok, status: r.status, j };
}
let view = "deck"; try { view = localStorage.getItem("deckView") || "deck"; } catch (e) {}
let paired = false;
function showPair(on) {
  paired = !on;
  $("pair").classList.toggle("hide", !on);
  $("tools").classList.toggle("hide", on);
  $("deck").classList.toggle("hide", on || view !== "deck");
  $("list").classList.toggle("hide", on || view !== "list");
  $("talk").classList.toggle("hide", on || view !== "list");
  document.body.classList.toggle("full", view === "deck");
  $("vDeck").classList.toggle("on", view === "deck"); $("vList").classList.toggle("on", view === "list");
}
function setView(v) { view = v; try { localStorage.setItem("deckView", v); } catch (e) {} showPair(!paired); if (v === "deck") layoutDeck(); }
$("vDeck").onclick = () => { document.body.classList.remove("chrome"); setView("deck"); };
$("vList").onclick = () => { document.body.classList.remove("chrome"); setView("list"); };
$("menu").onclick = () => document.body.classList.toggle("chrome");
$("vFull").onclick = () => {
  const d = document.documentElement;
  if (document.fullscreenElement) document.exitFullscreen();
  else if (d.requestFullscreen) d.requestFullscreen().catch(() => {});
  else if (d.webkitRequestFullscreen) d.webkitRequestFullscreen();
};
// The critters: agents-deck's sheet, 7 frames per row drawn at 50 ms ticks.
const sheet = new Image(); let meta = null;
sheet.src = "/critters.png";
fetch("/critters.json", { cache: "no-store" }).then(r => r.json()).then(j => { meta = j; }).catch(() => {});
let tick = 0;
setInterval(() => {
  tick = (tick + 1) % 25;
  if (!meta || !sheet.complete || view !== "deck") return;
  let k = 0; meta.ticks.forEach((t, i) => { if (t <= tick) k = i; });
  for (const cv of document.querySelectorAll("#deck canvas")) {
    if (cv._k === k) continue; cv._k = k;
    const g = cv.getContext("2d"); g.imageSmoothingEnabled = false;
    g.clearRect(0, 0, cv.width, cv.height);
    const row = Number(cv.dataset.row) + (cv.dataset.dark === "1" ? meta.darkRowOffset : 0);
    g.drawImage(sheet, k * meta.frameW, row * meta.frameH, meta.frameW, meta.frameH, 0, 0, meta.frameW, meta.frameH);
  }
}, 50);
// Columns and rows that make the tiles as big as possible for this many chats.
function layoutDeck() {
  const box = $("deck"), n = Math.max(1, box.querySelectorAll(".tile").length);
  const top = box.getBoundingClientRect().top + window.scrollY;
  const full = view === "deck", W = box.clientWidth, gap = full ? 4 : 8;
  const H = Math.max(160, window.innerHeight - (full ? 0 : top)) + (full ? 16 : 0);
  let best = { c: 1, r: n, s: 0 };
  for (let c = 1; c <= n; c++) {
    const r = Math.ceil(n / c);
    const w = (W - gap * (c - 1)) / c, h = (H - 16 - gap * (r - 1)) / r;
    const s = Math.min(w, h * 1.25);
    if (s > best.s) best = { c, r, s, w, h };
  }
  const st = document.documentElement.style;
  st.setProperty("--deckH", H + "px");
  st.setProperty("--cols", "repeat(" + best.c + ",1fr)");
  st.setProperty("--critH", Math.round(Math.min(best.h * 0.48, best.w * 0.6 * 61 / 90)) + "px");
  st.setProperty("--nmF", Math.round(Math.max(13, Math.min(40, best.h * 0.085, best.w * 0.06))) + "px");
  st.setProperty("--lnF", Math.round(Math.max(11, Math.min(24, best.h * 0.055, best.w * 0.045))) + "px");
}
window.addEventListener("resize", () => { if (view === "deck") layoutDeck(); });
document.addEventListener("fullscreenchange", () => setTimeout(layoutDeck, 150));
function renderDeck() {
  const box = $("deck"); box.replaceChildren();
  if (!chats.length) { box.append(el("p", "note", "No chats running.")); return; }
  for (const c of chats) {
    const loud = c.status === "needs" || c.status === "done";
    const t = el("div", "tile " + (c.status || "") + (c.sleeping ? " sleep" : ""));
    const cv = el("canvas"); cv.width = meta ? meta.frameW : 90; cv.height = meta ? meta.frameH : 61;
    cv.dataset.row = String(Number(c.row) || 0); cv.dataset.dark = loud ? "1" : "0";
    t.append(cv, el("div", "nm", c.label || "chat"), el("div", "ln", c.line || c.activity || c.status || ""));
    // Tap a tile: that chat's messages, with its open question (if any) above the reply box.
    t.style.cursor = "pointer";
    t.onclick = () => openChat(c.id);
    box.append(t);
  }
  layoutDeck();
}
async function refresh() {
  const r = await api("/api/state");
  if (r.status === 401) { showPair(true); return; }
  if (!r.ok) { $("counts").textContent = "deck not answering"; return; }
  showPair(false);
  chats = r.j.chats || [];
  const n = s => chats.filter(c => c.status === s).length;
  $("counts").replaceChildren(el("b", "", n("needs") + " need you"), document.createTextNode(" · " + n("working") + " working · " + n("done") + " done"));
  const s = JSON.stringify(chats.map(c => [c.id, c.label, c.status, c.activity, c.line, c.row, c.sleeping, c.ask && c.ask.id, c.ask && c.ask.open]));
  if (s !== sig) { sig = s; render(); renderDeck(); fillTo(); if (openId) drawChatHead(); }
}
// ---- One chat's messages (user, 2026-12-07) ----
let openId = "", openSig = "", openTimer = null;
function rerender() { sig = ""; render(); if (openId) drawChatHead(); }
function openChat(id) {
  openId = id; openSig = "";
  $("chatv").classList.remove("hide");
  $("msgs").replaceChildren(el("p", "note", "loading..."));
  $("replyNote").textContent = "";
  drawChatHead(); loadChat(true);
  clearInterval(openTimer); openTimer = setInterval(() => loadChat(false), 3000);
  try { history.pushState({ chat: id }, ""); } catch (e) {}
}
function closeChat() { openId = ""; clearInterval(openTimer); $("chatv").classList.add("hide"); }
$("back").onclick = () => { if (history.state && history.state.chat) history.back(); else closeChat(); };
window.addEventListener("popstate", () => { if (openId) closeChat(); });
function drawChatHead() {
  const c = chats.find(x => x.id === openId);
  $("chatName").textContent = c ? (c.label || "chat") : "chat";
  $("chatPill").textContent = c ? (c.status === "needs" ? "NEEDS YOU" : String(c.status || "").toUpperCase()) : "GONE";
  $("chatPill").className = "pill " + (c ? c.status : "");
  const ask = $("chatAsk"); ask.replaceChildren();
  if (c && c.status === "needs" && c.ask) ask.append(askBox(c));
}
async function loadChat(first) {
  const id = openId; if (!id) return;
  const r = await api("/api/chat?id=" + encodeURIComponent(id));
  if (id !== openId) return;
  if (r.status === 401) { closeChat(); showPair(true); return; }
  if (!r.ok) { $("msgs").replaceChildren(el("p", "note or", r.j.error || "Could not load this chat.")); return; }
  $("reply").classList.toggle("hide", !r.j.canSend);
  const ms = r.j.messages || [], last = ms[ms.length - 1];
  const s = ms.length + "|" + (last ? last.at + "|" + last.text.length : "") + "|" + r.j.found;
  if (s === openSig) return; openSig = s;
  const box = $("msgs"), atEnd = first || box.scrollHeight - box.scrollTop - box.clientHeight < 80;
  box.replaceChildren();
  if (r.j.kind === "agy") box.append(el("p", "note", "Antigravity chat: view only."));
  if (!r.j.found) box.append(el("p", "note", "No transcript found for this chat yet."));
  else if (!ms.length) box.append(el("p", "note", "No messages yet."));
  for (const m of ms) {
    const b = el("div", "msg " + m.role);
    b.append(el("div", "who", m.role === "you" ? "YOU" : (r.j.kind === "agy" ? "ANTIGRAVITY" : "CLAUDE")));
    b.append(document.createTextNode((m.cut ? "... " : "") + m.text));
    box.append(b);
  }
  if (atEnd) box.scrollTop = box.scrollHeight;
}
$("replyBtn").onclick = async () => {
  const text = $("replyBox").value.trim(); if (!text || !openId) return;
  $("replyBtn").disabled = true;
  const r = await api("/api/say", { id: openId, text });
  $("replyBtn").disabled = false;
  if (r.ok) { $("replyBox").value = ""; $("replyNote").textContent = "Sent. It goes in when the chat is free."; }
  else $("replyNote").textContent = r.j.error || "Could not send.";
};
function render() {
  const list = $("list"); list.replaceChildren();
  if (!chats.length) { list.append(el("p", "note", "No chats running.")); return; }
  let last = "";
  for (const c of chats) {
    const group = c.status === "needs" ? "NEEDS YOU" : c.status === "done" ? "READY FOR YOU" : "THE REST";
    if (group !== last) { list.append(el("div", "label", group)); last = group; }
    const card = el("div", "chat" + (c.status === "needs" ? " needs" : ""));
    card.id = "c-" + c.id;
    const row = el("div", "row");
    row.append(el("span", "name", c.label || "chat"), el("span", "pill " + c.status, c.status === "needs" ? "NEEDS YOU" : String(c.status || "").toUpperCase()));
    row.style.cursor = "pointer";
    row.onclick = () => openChat(c.id);
    card.append(row, el("div", "act", c.activity || ""));
    if (c.status === "needs" && c.ask) card.append(askBox(c));
    list.append(card);
  }
}
function askBox(c) {
  const a = c.ask, box = el("div", "q");
  if (a.kind !== "question" || a.chatOnly || !a.open) {
    box.append(el("div", "note or", a.kind === "question" ? "The deck stopped waiting. Answer it in the Claude app." : "Wants to use " + (a.tool || "a tool") + ". Answer this one in the Claude app."));
    if (a.detail) box.append(el("div", "mono", a.detail));
    return box;
  }
  if (sent[a.id]) { box.append(el("div", "note", "Sent. The chat picks it up in a second.")); return box; }
  const qs = a.questions || [];
  picks[a.id] = picks[a.id] || qs.map(() => []);
  other[a.id] = other[a.id] || qs.map(() => "");
  const btn = el("button", "btn", "send");
  const ready = () => qs.every((q, i) => picks[a.id][i].length || other[a.id][i].trim());
  qs.forEach((q, qi) => {
    const wrap = el("div", qi ? "q" : "");
    if (q.header) wrap.append(el("div", "qh", q.header));
    wrap.append(el("div", "qt", q.question));
    (q.options || []).forEach((o, oi) => {
      const b = el("button", "opt" + (picks[a.id][qi].includes(oi) ? " on" : ""));
      b.append(document.createTextNode((oi + 1) + ". " + o.label));
      if (o.description) b.append(el("small", "", o.description));
      b.onclick = () => {
        const p = picks[a.id][qi];
        if (q.multiSelect) { const k = p.indexOf(oi); if (k >= 0) p.splice(k, 1); else p.push(oi); }
        else { picks[a.id][qi] = p[0] === oi ? [] : [oi]; other[a.id][qi] = ""; }
        rerender();
      };
      wrap.append(b);
    });
    const inp = el("input"); inp.placeholder = "or type your own answer"; inp.value = other[a.id][qi];
    inp.oninput = () => { other[a.id][qi] = inp.value; if (!q.multiSelect && inp.value.trim()) picks[a.id][qi] = []; btn.disabled = !ready(); };
    wrap.append(inp);
    box.append(wrap);
  });
  btn.disabled = !ready();
  btn.onclick = async () => {
    const answers = {};
    qs.forEach((q, qi) => {
      const labels = picks[a.id][qi].slice().sort((x, y) => x - y).map(i => q.options[i].label);
      const own = other[a.id][qi].trim();
      answers[q.question] = (q.multiSelect ? labels.concat(own ? [own] : []) : (own ? [own] : labels)).join(", ");
    });
    btn.disabled = true;
    const r = await api("/api/answer", { askId: a.id, answers });
    if (r.ok) { sent[a.id] = true; rerender(); } else { btn.disabled = false; alert(r.j.error || "Could not send."); }
  };
  box.append(btn);
  return box;
}
function fillTo() {
  const s = $("to"), keep = s.value || to;
  s.replaceChildren();
  for (const c of chats) { const o = el("option", "", (c.label || "chat") + " · " + c.status); o.value = c.id; s.append(o); }
  if (chats.some(c => c.id === keep)) s.value = keep;
  else { const needs = chats.find(c => c.status === "needs"); if (needs) s.value = needs.id; }
}
$("to").onchange = () => { to = $("to").value; try { localStorage.setItem("deckTo", to); } catch (e) {} };
$("sayBtn").onclick = async () => {
  const text = $("say").value.trim(), id = $("to").value;
  if (!text || !id) return;
  $("sayBtn").disabled = true;
  const r = await api("/api/say", { id, text });
  $("sayBtn").disabled = false;
  if (r.ok) { $("say").value = ""; $("sayNote").textContent = "Sent. It goes in when the chat is free."; }
  else $("sayNote").textContent = r.j.error || "Could not send.";
};
$("pairBtn").onclick = async () => {
  const r = await api("/api/pair", { pin: $("pin").value.trim() });
  if (r.ok) { $("pin").value = ""; $("pairNote").textContent = ""; sig = ""; refresh(); }
  else $("pairNote").textContent = r.j.error || "Wrong PIN.";
};
refresh();
setInterval(refresh, 2000);
</script></body></html>"""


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
        return ip.is_private or ip.is_loopback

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
                         "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; img-src 'self'; frame-ancestors 'none'")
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
            return self.reply(200, PAGE.encode(), "text/html")
        if path in ("/logo.png", "/critters.png", "/critters.json"):
            name = path[1:]
            try:
                with open(os.path.join(DECK, name), "rb") as f:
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
            return self.reply(200, {"id": cid, "kind": kind, "canSend": kind != "agy",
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
        return self.reply(404, {"error": "not found"})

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
        if chat.get("kind") == "agy":
            return self.reply(409, {"error": "Antigravity chats are view only."})
        os.makedirs(SAY, exist_ok=True)
        msg = {"n": uuid.uuid4().hex, "text": text.strip(), "at": int(time.time() * 1000), "from": "phone"}
        write_json(os.path.join(SAY, chat_id + ".json"), msg)
        return self.reply(200, {"ok": True})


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
    srv.serve_forever()


if __name__ == "__main__":
    main()
