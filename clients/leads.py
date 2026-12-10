"""Client finder for Agent Bay: reads public job posts, scores them for scam signs and fit, keeps a leads list.

No Claude usage: plain HTTP and regex rules. Sources today: OnlineJobs.ph search pages (no account needed to read).
It reads and judges; it never applies, messages or signs in anywhere. The scam score is a rule check on the posting's
own words. It can't see the employer's ID proof score or the apply link: OnlineJobs.ph shows those after login.
"""
import datetime, html as htmllib, json, os, re, threading, time, urllib.parse, urllib.request, uuid

OLJ = "https://www.onlinejobs.ph"
UA = "Mozilla/5.0 (compatible; AgentBay-ClientFinder)"
DEFAULT_KEYWORDS = ["AI video", "UGC ads", "AI ads editor"]
STATUSES = ("new", "applied", "replied", "call", "client", "dropped")
AUTO_DAILY_CAP = 10   # most auto-applications per day, so the account never looks like spam
AUTO_STATES = ("queued", "applied", "failed", "needs_you")


# Message templates. {opener} is the word or phrase a post says to start your application with, {role} the job title.
DEFAULT_TEMPLATES = [
    {"id": "t1", "name": "Job application, short", "body":
     "{opener}\nHi! I saw your post for \"{role}\" on {platform}.\n\n"
     "I make AI video ads for {niche}: hooks, UGC-style videos and product shots, built with Higgsfield, Kling and Seedance.\n\n"
     "My work: {portfolio}\nMy rate: {rate}\n\n"
     "I can do a paid test first. When would you like me to start?\n\n{name}\n{agency}"},
    {"id": "t2", "name": "Agency pitch (project)", "body":
     "{opener}\nHi! I saw your post about \"{role}\".\n\n"
     "{agency} makes AI video ads for {niche} brands. Instead of one hire you get a small team: script, hooks, shots and edit, "
     "a new ad in 48 hours and revisions in 24.\n\n"
     "Samples: {portfolio}\nPrice for this project: {rate}\n\n"
     "Want me to send a short plan and a price for your ad?\n\n{name}"},
]
PLACEHOLDERS = ["opener", "role", "platform", "niche", "portfolio", "rate", "name", "agency", "availability"]

_APPLY_RX = re.compile(
    r"""(?:start|begin|open|head|mark)\w*\s+(?:your\s+|the\s+)?(?:application|message|reply|response|cover\s*letter|first\s+line)?\s*"""
    r"""(?:with|using|by\s+writing|by\s+typing)\s*[:\-]?\s*(?:the\s+(?:word|phrase)\s+)?["\u201c'\u2018]([^"\u201d'\u2019\n]{2,40})["\u201d'\u2019]""", re.I)


def apply_hint(text):
    """The word or phrase a post says your application must start with ("Hook First", "MULTIBAG"), or ''."""
    m = _APPLY_RX.search(text or "")
    return m.group(1).strip().rstrip(".,:;").strip() if m else ""


_ASKS = [
    (r"portfolio", "portfolio"),
    (r"(?:\b\d\b|three|five)\s*(?:of\s+your\s+)?(?:best\s+|top\s+)?(?:public\s+|recent\s+)?(?:ads|videos|samples|examples|ugc)", "ad samples"),
    (r"intro(?:duction)?\s+video|loom|video\s+introduction|short\s+video\s+(?:of|about)\s+yourself", "intro video"),
    (r"(?:expected|desired|monthly)\s+(?:rate|salary|pay)|your\s+(?:rate|price)|hourly\s+rate|rate\s+expectation", "your rate"),
    (r"availability|available\s+(?:hours|to\s+start)", "availability"),
    (r"(?:ai\s+)?tools\s+you\s+(?:use|have)|which\s+(?:ai\s+)?tools", "tools you use"),
    (r"\bresume\b|\bcv\b", "CV"),
]


def asks_for(text):
    """What a post asks applicants to include, as short labels."""
    t = text or ""
    return [label for rx, label in _ASKS if re.search(rx, t, re.I)]


# What to say back when an employer replies. One short piece per kind of question; the bay joins the ones that apply.
REPLY_SNIPPETS = {
    "offer": "Thank you, I'd love to work with you. Could you send the details, the start date and how payment works so I can confirm?",
    "details": "Happy to share more. I make AI video ads for {niche}: scripts, hooks, shots and the final edit, with revisions included.",
    "portfolio": "Here is my work: {portfolio}",
    "price": "My rate for this is {rate}. I can send a short breakdown of what is included if you'd like.",
    "test": "I'm happy to do a paid test. Please send the brief and what the test pays, and I'll confirm the turnaround.",
    "call": "A call works for me. I'm free {availability}. What time suits you?",
    "decline": "Thank you for letting me know. If another ad project comes up, I'd be glad to help.",
    "general": "Thank you for your reply! Tell me what you'd like to see next and I'll get it to you.",
}
REPLY_ORDER = ["offer", "details", "portfolio", "price", "test", "call"]

_INTENTS = [
    ("decline", r"unfortunately|not\s+(moving|going\s+to\s+move|proceeding)|decided\s+to\s+(go|move)\s+(forward\s+)?with\s+(another|someone)|position\s+(has\s+been\s+|is\s+)?filled|no\s+longer\s+(hiring|looking)|other\s+candidates|not\s+a\s+(good\s+)?fit"),
    ("offer", r"you'?re\s+hired|we'?d\s+like\s+to\s+(hire|offer|proceed)|offer\s+you|welcome\s+(aboard|to\s+the\s+team)|start\s+(on|next|monday|tomorrow)|let'?s\s+(proceed|move\s+forward)"),
    ("price", r"\b(rates?|pricing|price|how\s+much|budget|quote|salary|expected\s+(pay|rate|salary)|cost\s+per)\b"),
    ("test", r"\b(test|trial|sample\s+task|assignment|trial\s+task)\b"),
    ("call", r"\b(call|zoom|google\s+meet|meeting|interview|schedule|video\s+call)\b|available\s+(on|at|for)"),
    ("portfolio", r"\b(portfolio|samples?|examples?|previous\s+work|past\s+work|reel|your\s+work)\b"),
    ("details", r"tell\s+me\s+more|more\s+(info|information|details)|which\s+tools|what\s+tools|your\s+experience|how\s+many\s+(ads|videos)|turnaround"),
]
# patterns that show up in replies from scammers, on top of the post rules
_REPLY_SCAM = [
    (r"reimburs|we\s+will\s+send\s+(you\s+)?a\s+che(ck|que)|deposit\s+(the\s+)?che(ck|que)|buy\s+(your\s+)?(own\s+)?(equipment|laptop|software|gift)", "reimbursement or check pattern"),
    (r"\byou\b.{0,25}\b(pay|send|transfer)\b.{0,30}\b(fee|deposit|money|payment)\b|please\s+(pay|send|transfer)\s+(us|me)?\s*(a\s+)?(fee|deposit|money|payment)\b", "asks you to pay or send money"),
]


def classify_reply(text):
    """What an employer's reply asks for, and whether it looks safe. Returns {"intents": [...], "safety": {...}}."""
    t = text or ""
    found = [k for k, rx in _INTENTS if re.search(rx, t, re.I)]
    if "decline" in found:
        found = ["decline"]
    elif not found:
        found = ["general"]
    # asking to move to Telegram or WhatsApp is only "careful" in a reply: some real employers do it, scammers always do
    skip = [r for rx, r in SKIP if r != "moves you to Telegram or WhatsApp" and _hit(rx, t)] + [r for rx, r in _REPLY_SCAM if _hit(rx, t)]
    care = [r for rx, r in CAREFUL if _hit(rx, t)]
    if _hit(r"\b(telegram|whatsapp|wechat|signal)\b", t):
        care.append("wants to move off the platform")
    if "asks you to pay" in skip and "asks you to pay or send money" in skip:
        skip.remove("asks you to pay or send money")   # same warning twice
    verdict = "skip" if skip else "careful" if care else "safe"
    return {"intents": found, "safety": {"verdict": verdict, "reasons": list(dict.fromkeys(skip + care))}}


def fetch(url, timeout=20):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode("utf-8", "replace")


def clean(s):
    s = re.sub(r"(?is)<(script|style).*?</\1>", " ", s or "")
    s = re.sub(r"(?i)<br\s*/?>", "\n", s)
    s = re.sub(r"<[^>]+>", " ", s)
    s = htmllib.unescape(s).replace("�", "-").replace("\xa0", " ")
    return re.sub(r"[ \t]+", " ", re.sub(r"\n\s*\n+", "\n", s)).strip()


def parse_list(page):
    out = []
    for blk in re.findall(r"<!-- Start -->(.*?)<!-- End -->", page, re.S):
        m = re.search(r'href="(/jobseekers/job/[^"]+)"', blk)
        t = re.search(r"<h4[^>]*>(.*?)(?:<span class=\"badge|</h4>)", blk, re.S)
        if not (m and t):
            continue
        kind = re.search(r'<span class="badge ([a-z-]+)', blk)
        posted = re.search(r"Posted on ([0-9: -]+)", blk)
        pay = re.search(r'icon-round-dollar.*?<dd class="col">(.*?)</dd>', blk, re.S)
        desc = re.search(r'<div class="desc[^>]*>(.*?)<a href', blk, re.S)
        slug = m.group(1).rsplit("/", 1)[-1]
        out.append({"id": "olj" + slug.rsplit("-", 1)[-1], "source": "olj", "url": OLJ + m.group(1),
                    "title": clean(t.group(1)), "type": (kind.group(1) if kind else "").replace("-", " "),
                    "posted": posted.group(1).strip() if posted else "", "pay": clean(pay.group(1)) if pay else "",
                    "snippet": clean(desc.group(1))[:400] if desc else ""})
    return out


def parse_detail(page):
    d = re.search(r'id="job-description"[^>]*>(.*?)</p>\s*</div>', page, re.S)
    text = clean(d.group(1)) if d else ""
    def field(label):
        m = re.search(label + r"</h3>\s*<p[^>]*>(.*?)</p>", page, re.S | re.I)
        return clean(m.group(1)) if m else ""
    return {"text": text, "wage": field("WAGE / SALARY"), "hours": field("HOURS PER WEEK"), "work": field("TYPE OF WORK")}


NEG = re.compile(r"(won'?t|will not|do not|don'?t|never|not|no|without|instead of)\W+(\w+\W+){0,4}$", re.I)


def _hit(rx, text):
    for m in re.finditer(rx, text, re.I):
        if not NEG.search(text[max(0, m.start() - 45):m.start()]):
            return m.group(0)
    return None


# (regex, reason). skip = never apply; careful = ask first, in writing
SKIP = [
    (r"\b(registration|training|starter|admin|processing|application)\s+fee\b|\bpay\s+(a\s+)?(deposit|fee)\b|\b(buy|purchase)\s+(a\s+)?(starter|kit|course|software)\b", "asks you to pay"),
    (r"\b(bitcoin|usdt|binance|crypto\s*(wallet|payment|currency))\b", "crypto"),
    (r"(send|provide|submit|upload|share)\W+(\w+\W+){0,6}(passport|government\s*id|bank\s*(account|details)|ssn|social\s*security|credit\s*card)", "asks for ID or bank details"),
    (r"(contact|message|reach|chat|dm|add)\W+(\w+\W+){0,4}(telegram|whatsapp|wechat|signal)\b|t\.me/|wa\.me/", "moves you to Telegram or WhatsApp"),
    (r"\b(easy\s*money|get\s*rich|guaranteed\s*income|daily\s*payout|passive\s*income|gift\s*cards?)\b", "too-good-to-be-true wording"),
    (r"(earn|make)\s+\$?\d[\d,]*\+?\s*(/|per|a)\s*(day|week)", "pay per day sounds too good"),
]
CAREFUL = [
    (r"\bunpaid\s+(test|trial|task|work|sample)|\bfree\s+(test|trial|sample|task)\b", "unpaid test"),
    (r"commission[- ]only|no\s+base\s+(pay|salary)|performance[- ]only", "commission only"),
    (r"killers\s+only|only\s+\d+\s+(spots?|slots?)|apply\s+(now|asap)\b|\burgent(ly)?\b", "pressure wording"),
    (r"dropbox\.com|wetransfer\.com|bit\.ly|tinyurl\.com", "outside file link, open with care"),
]


def assess(lead, detail=None):
    """verdict safe|careful|skip, scam reasons, and notes (fit and price signals)."""
    text = " ".join([lead.get("title", ""), lead.get("snippet", ""), (detail or {}).get("text", "")])
    skip = [r for rx, r in SKIP if _hit(rx, text)]
    care = [r for rx, r in CAREFUL if _hit(rx, text)]
    if detail:
        tl = detail["text"]
        if re.search(r"paid\s+(test|trial)", tl, re.I) and not re.search(r"paid\s+(test|trial)[^.\n]{0,60}\$\s*\d|\$\s*\d[^.\n]{0,60}paid\s+(test|trial)", tl, re.I):
            care.append("paid test, amount not stated")
        if lead.get("pay") and detail.get("wage") and _num(lead["pay"]) and _num(detail["wage"]) and _num(lead["pay"]) != _num(detail["wage"]):
            care.append("pay differs from the listing")
        h = re.search(r"(\d{2})\s*(hours?|hrs?)\s*(/|per|a)\s*week", tl, re.I)
        if h and int(h.group(1)) > 45:
            care.append("over %s hours a week" % h.group(1))
    notes = []
    low = text.lower()
    if re.search(r"\bai\b.{0,30}(video|ugc|ad)|ai[- ]generated|higgsfield|kling|seedance|veo\b|sora\b|runway|heygen", low):
        notes.append("AI video")
    if "ugc" in low:
        notes.append("UGC")
    if re.search(r"video\s*edit|editor\b|capcut|premiere|after\s*effects|davinci|short[- ]form|reels?\b|shorts\b", low):
        notes.append("Video editing")
    if re.search(r"long[- ]term|ongoing|full[- ]time|retainer|\b(monthly|weekly)\s+(batch|videos?|content)", low):
        notes.append("Long term")
    if re.search(r"meta\s*ads|facebook|instagram|tiktok", low):
        notes.append("Meta/TikTok")
    if re.search(r"skincare|beauty|personal\s*care|cosmetic", low):
        notes.append("Beauty")
    head = " ".join([lead.get("title", ""), lead.get("snippet", ""), lead.get("pay", "")]).lower()   # a project is named up front, not deep in the text
    if re.search(r"\bgig\b|one[- ]time|single\s+(project|ad|video)|flat\s+fee", head) or lead.get("type") == "gig":
        notes.append("Project")
    if _low_pay(lead.get("pay", "")):
        notes.append("Low pay")
    verdict = "skip" if skip else "careful" if care else "safe"
    return {"verdict": verdict, "reasons": skip + care, "notes": notes}


def _num(s):
    m = re.findall(r"\d[\d,]*\.?\d*", s or "")
    return [float(x.replace(",", "")) for x in m][:2] if m else None


def _low_pay(pay):
    """True for pay that is too low to be worth an agency's time: under $5 an hour, $400 a month or $5 a video."""
    p = (pay or "").lower()
    n = _num(p)
    if not n or re.search(r"php|₱|rm\s*\d|£|€", p):
        return False
    v = sum(n) / len(n)
    if "per video" in p or "per finished" in p:
        return n[0] <= 5
    if re.search(r"/\s*h|per\s*hour|an\s*hour|/hr|\bhr\b|\bhour(ly)?\b", p):
        return v < 5
    return 0 < v < 400 and v >= 100


def _monthly(pay):
    """Rough USD per month from a pay string; None when the currency or unit isn't clear."""
    p = (pay or "").lower()
    n = _num(p)
    if not n or re.search(r"php|₱|rm\s*\d|£|€", p):
        return None
    v = sum(n) / len(n)
    if "per video" in p or "per finished" in p:
        return None
    if re.search(r"/\s*h|per\s*hour|an\s*hour|/hr|\bhr\b", p):
        return v * 160
    return v if v >= 100 else None


def _age_hours(posted):
    """Hours since a post went up. OnlineJobs.ph shows its times in Manila time (UTC+8). None if unreadable."""
    try:
        t = datetime.datetime.strptime((posted or "")[:19], "%Y-%m-%d %H:%M:%S").replace(tzinfo=datetime.timezone(datetime.timedelta(hours=8)))
        return max(0.0, (datetime.datetime.now(datetime.timezone.utc) - t).total_seconds() / 3600)
    except ValueError:
        return None


def rank(lead):
    """How good a lead is for an AI video ad agency: (score, reasons). Used for the Best match sort.
    The weights are plain numbers on purpose so they are easy to change."""
    n = lead.get("notes") or []
    score, why = 0, []

    def add(v, text):
        nonlocal score
        score += v
        why.append("%s %+d" % (text, v))

    v = lead.get("verdict")
    if v == "safe":
        add(2, "looks safe")
    elif v == "careful":
        add(-2, "careful")
    elif v == "skip":
        add(-8, "scam signs")
    if "AI video" in n:
        add(3, "AI video")
    if "UGC" in n:
        add(2, "UGC")
    if "Meta/TikTok" in n:
        add(1, "Meta or TikTok ads")
    if "Beauty" in n:
        add(2, "beauty niche")
    if "Project" in n:
        add(2, "a project, fits an agency")
    if "Video editing" in n:
        add(2, "video editing work")
    if "Long term" in n:
        add(1, "long term, steady income")
    if not lead.get("pay"):
        add(-1, "no pay stated")
    if "Low pay" in n:
        add(-3, "low pay")
    if lead.get("full"):
        add(1, "full post read")
    m = _monthly(lead.get("pay", ""))
    if m is not None and m >= 2000:
        add(2, "pay over $2,000 a month")
    elif m is not None and m >= 1000:
        add(1, "pay over $1,000 a month")
    h = _age_hours(lead.get("posted"))
    if h is not None:
        if h < 24:
            add(2, "posted today")
        elif h < 48:
            add(1, "posted yesterday")
        elif h > 24 * 7:
            add(-1, "over a week old")
    return score, why


def scan(keywords, known, pages=1, detail_max=20, pause=0.4):
    """Fetch search pages for each keyword. Returns (leads, error). `known` maps id -> lead already stored (kept as is)."""
    found, err = {}, ""
    for kw in keywords:
        for pg in range(1, pages + 1):
            url = OLJ + "/jobseekers/jobsearch" + ("/%d" % (30 * (pg - 1)) if pg > 1 else "") + "?" + urllib.parse.urlencode({"jobkeyword": kw})
            try:
                items = parse_list(fetch(url))
            except Exception as ex:
                err = "OnlineJobs.ph didn't answer (%s)" % ex
                items = []
            for it in items:
                cur = found.setdefault(it["id"], it)
                if kw not in cur.setdefault("kws", []):
                    cur["kws"].append(kw)      # which search word found this post
            time.sleep(pause)
    if not found and not err:
        err = "OnlineJobs.ph returned no posts. Its page layout may have changed."   # parse_list() found nothing, don't fail silently
    out, looked = [], 0
    for lid, it in found.items():
        if lid in known:
            continue
        a = assess(it)
        # read the full post for new leads that fit (AI video / UGC), a limited number per scan
        if looked < detail_max and ("AI video" in a["notes"] or "UGC" in a["notes"]) and a["verdict"] != "skip":
            try:
                d = parse_detail(fetch(it["url"]))
                if d["text"]:
                    it["detail"] = d["text"][:8000]
                    it["deep"] = True
                    it["wage"], it["hours"] = d["wage"], d["hours"]
                    a = assess(it, d)
                    it["full"] = True
            except Exception:
                pass
            looked += 1
            time.sleep(pause)
        it.update(a)
        it["found"] = time.time()
        it["status"] = "new"
        out.append(it)
    return out, err


# ---------- the leads list the bay keeps (2026-11-24, moved out of bay.py). Never applies or messages anyone.
def read_post(url):
    """Production reader: the full text of one post (with wage and hours)."""
    return parse_detail(fetch(url))


class LeadBook:
    """Leads kept in leads.json: scan for new posts, re-judge them with the current rules on every view, keep the
    user's statuses, notes, drafts, pasted replies, templates and profile.

    Interface: view(), scan(background=True), set(id, status/note/draft/reply_draft), reply(id, text, undo),
    templates(list, active), source(name, on), snippets(dict), profile(dict), refresh(id), keywords(list).
    Seams: scanner(keywords, known) -> (leads, error) and reader(url) -> {text, wage, hours}: the job site."""

    def __init__(self, path, scanner=None, reader=None):
        self.path, self.scanner, self.reader = path, scanner or scan, reader or read_post
        self.lock, self.busy = threading.Lock(), False
        try:
            with open(path, encoding="utf-8") as f:
                self.data = json.load(f)
            if not isinstance(self.data, dict):
                raise ValueError("leads file is not an object")
        except FileNotFoundError:
            self.data = {}
        except (OSError, ValueError):
            os.replace(path, path + ".bad")   # keep an unreadable file instead of overwriting it on the next save
            self.data = {}
        d = self.data
        d.setdefault("items", {})
        d.setdefault("keywords", list(DEFAULT_KEYWORDS))
        d.setdefault("templates", [dict(t) for t in DEFAULT_TEMPLATES])
        d.setdefault("tpl_active", d["templates"][0]["id"])
        d.setdefault("profile", {"name": "", "agency": "", "portfolio": "", "rate": "", "availability": ""})
        d.setdefault("reply_snippets", dict(REPLY_SNIPPETS))
        d.setdefault("last_scan", 0)
        d.setdefault("err", "")

    def save(self):
        tmp = self.path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self.data, f)
        os.replace(tmp, self.path)

    def view(self):
        with self.lock:
            items = []
            for x in self.data["items"].values():
                # re-check with the current rules every time, so a better rule also fixes leads found earlier
                det = {"text": x["detail"], "wage": x.get("wage", ""), "hours": x.get("hours", "")} if x.get("detail") else None
                y = dict(x, **assess(x, det))
                y["apply_with"] = apply_hint(x.get("detail", ""))
                y["asks"] = asks_for(x.get("detail", "") or x.get("snippet", ""))
                if x.get("replies"):
                    y["reply_info"] = classify_reply(x["replies"][-1]["text"])
                sc, why = rank(y)
                items.append(dict(y, score=sc, why=why, pay_month=_monthly(y.get("pay", ""))))
            items.sort(key=lambda x: (x["score"], x.get("posted") or ""), reverse=True)
            d = self.data
            return {"leads": items, "keywords": d["keywords"], "last_scan": d["last_scan"],
                    "err": d["err"], "scanning": self.busy, "templates": d["templates"],
                    "tpl_active": d["tpl_active"], "profile": d["profile"],
                    "placeholders": PLACEHOLDERS, "sources": d.get("sources", {}),
                    "reply_snippets": {**REPLY_SNIPPETS, **d.get("reply_snippets", {})}}

    def scan(self, background=True):
        with self.lock:
            if self.busy:
                raise ValueError("A scan is already running.")
            self.busy = True
            kws, known = list(self.data["keywords"]), dict(self.data["items"])

        def run():
            try:
                new, err = self.scanner(kws, known)
                with self.lock:
                    for it in new:
                        self.data["items"][it["id"]] = it
                    # keep the list small: drop the oldest dropped/new ones past 600
                    if len(self.data["items"]) > 600:
                        drop = sorted((x for x in self.data["items"].values() if x["status"] in ("new", "dropped")),
                                      key=lambda x: x.get("found", 0))[:len(self.data["items"]) - 600]
                        for x in drop:
                            self.data["items"].pop(x["id"], None)
                    self.data["last_scan"], self.data["err"] = time.time(), err
                    self.save()
            except Exception as ex:
                with self.lock:
                    self.data["err"] = "Scan failed: %s" % ex
            finally:
                with self.lock:
                    self.busy = False
        if background:
            threading.Thread(target=run, daemon=True).start()
        else:
            run()

    def templates(self, templates, active):
        out = []
        for t in templates[:10]:
            name = re.sub(r"\s+", " ", str(t.get("name", ""))).strip()[:50] or "Template"
            out.append({"id": re.sub(r"[^A-Za-z0-9_-]", "", str(t.get("id", "")))[:20] or "t" + uuid.uuid4().hex[:6],
                        "name": name, "body": str(t.get("body", ""))[:3000]})
        if not out:
            raise ValueError("keep at least one template")
        with self.lock:
            self.data["templates"] = out
            self.data["tpl_active"] = active if any(t["id"] == active for t in out) else out[0]["id"]
            self.save()

    def source(self, name, on):
        """Remember that the user signed in to LinkedIn or X themselves. The bay can't verify it and stores no login."""
        if name not in ("linkedin", "x"):
            raise ValueError("unknown source")
        with self.lock:
            src = self.data.setdefault("sources", {})
            if on:
                src[name] = {"signed_in": time.time()}
            else:
                src.pop(name, None)
            self.save()

    def reply(self, lid, text, undo=False):
        """Keep what an employer wrote back (pasted by the user: the bay can't see the inbox). The first reply moves the
        lead to Replied. undo=True removes the last one."""
        with self.lock:
            it = self.data["items"].get(lid)
            if not it:
                raise ValueError("no such lead")
            if undo:
                if it.get("replies"):
                    it["replies"].pop()
                if not it.get("replies"):
                    it.pop("replies", None)
                it.pop("reply_draft", None)
            else:
                text = str(text or "").strip()
                if not text:
                    raise ValueError("paste what they wrote")
                it.setdefault("replies", []).append({"t": time.time(), "text": text[:4000]})
                it.pop("reply_draft", None)
                if it.get("status") in ("new", "applied"):
                    it["status"] = "replied"
            self.save()

    def snippets(self, snips):
        with self.lock:
            cur = {**REPLY_SNIPPETS, **self.data.get("reply_snippets", {})}
            for k, v in (snips or {}).items():
                if k in REPLY_SNIPPETS:
                    cur[k] = str(v)[:800]
            self.data["reply_snippets"] = cur
            self.save()

    def profile(self, prof):
        with self.lock:
            self.data["profile"] = {k: str(prof.get(k, ""))[:200].strip() for k in ("name", "agency", "portfolio", "rate", "availability")}
            self.save()

    def refresh(self, lid):
        """Read one post again in full (the 'how to apply' part is at the end), for a lead the user picked to reach out."""
        with self.lock:
            it = self.data["items"].get(lid)
            if not it:
                raise ValueError("no such lead")
            url = it["url"]
        d = self.reader(url)
        if not d["text"]:
            raise ValueError("couldn't read that post")
        with self.lock:
            it = self.data["items"].get(lid)
            if it:
                it["detail"], it["wage"], it["hours"], it["deep"], it["full"] = d["text"][:8000], d["wage"], d["hours"], True, True
                self.save()

    def set(self, lid, status=None, note=None, draft=None, reply_draft=None):
        with self.lock:
            it = self.data["items"].get(lid)
            if not it:
                raise ValueError("no such lead")
            if status is not None:
                if status not in STATUSES:
                    raise ValueError("bad status")
                it["status"] = status
            if note is not None:
                it["note"] = str(note)[:500]
            if draft is not None:
                if str(draft).strip():
                    it["draft"] = str(draft)[:4000]
                else:
                    it.pop("draft", None)
            if reply_draft is not None:
                if str(reply_draft).strip():
                    it["reply_draft"] = str(reply_draft)[:4000]
                else:
                    it.pop("reply_draft", None)
            self.save()

    # ---------- auto-apply: the user approves a post and its exact message here; Claude does the applying in the
    # user's own signed-in browser, one post at a time, and reports back with auto_done. Nothing here sends anything.
    @staticmethod
    def _verdict(it):
        det = {"text": it["detail"], "wage": it.get("wage", ""), "hours": it.get("hours", "")} if it.get("detail") else None
        return assess(it, det)["verdict"]

    def auto(self, lid, on, text=""):
        with self.lock:
            it = self.data["items"].get(lid)
            if not it:
                raise ValueError("no such lead")
            a = it.get("auto")
            if not on:
                if a and a["state"] != "applied":
                    it.pop("auto")   # cancel, or reset a failed one
                    self.save()
                return
            if self._verdict(it) != "safe":
                raise ValueError("only posts that look safe can be auto-applied")
            text = str(text or "").strip()
            if len(text) < 40:
                raise ValueError("write the message first")
            if a and a["state"] == "applied":
                raise ValueError("already applied")
            if it.get("status") != "new":
                raise ValueError("only New posts can be auto-applied")
            it["auto"] = {"state": "queued", "text": text[:4000], "t": time.time()}
            self.save()

    def auto_next(self):
        """The next approved post to apply to, or None. Re-checks safety now and stops at the daily cap."""
        with self.lock:
            today = datetime.date.today().isoformat()
            items = list(self.data["items"].values())
            left = AUTO_DAILY_CAP - sum(1 for x in items if x.get("auto", {}).get("state") == "applied" and x["auto"].get("day") == today)
            if left <= 0:
                return {"lead": None, "left_today": 0}
            for x in sorted((x for x in items if x.get("auto", {}).get("state") == "queued"), key=lambda x: x["auto"]["t"]):
                if self._verdict(x) != "safe":
                    x["auto"].update(state="needs_you", note="no longer looks safe, check it yourself")
                    continue
                self.save()
                return {"lead": {"id": x["id"], "url": x["url"], "title": x["title"], "text": x["auto"]["text"]}, "left_today": left}
            self.save()
            return {"lead": None, "left_today": left}

    def auto_done(self, lid, result, note=""):
        if result not in AUTO_STATES[1:]:
            raise ValueError("bad result")
        with self.lock:
            it = self.data["items"].get(lid)
            if not it or not it.get("auto"):
                raise ValueError("not in the auto-apply queue")
            it["auto"].update(state=result, note=str(note)[:200], t=time.time(), day=datetime.date.today().isoformat())
            if result == "applied" and it.get("status") == "new":
                it["status"] = "applied"
            self.save()

    def keywords(self, kws):
        kws = [re.sub(r"\s+", " ", str(k)).strip()[:40] for k in kws if str(k).strip()][:6]
        if not kws:
            raise ValueError("add at least one keyword")
        with self.lock:
            self.data["keywords"] = kws
            self.save()


def register_routes(router, book):
    """The Clients tab's HTTP routes. Bodies run with self = the bay's request handler."""
    def get_api_leads(self, u, q):
        self.js(book.view())
    router.add('GET', ['/api/leads'], get_api_leads)
    def post_api_leads_scan(self, u, q):
        book.scan(); self.js({"ok": True})
    router.add('POST', ['/api/leads/scan'], post_api_leads_scan)
    def post_api_leads_status(self, u, q):
        book.set(q["id"][0], status=q["s"][0]); self.js({"ok": True})
    router.add('POST', ['/api/leads/status'], post_api_leads_status)
    def post_api_leads_note(self, u, q):
        book.set(q["id"][0], note=self.body().get("note", "")); self.js({"ok": True})
    router.add('POST', ['/api/leads/note'], post_api_leads_note)
    def post_api_leads_reply(self, u, q):
        b = self.body(); book.reply(b["id"], b.get("text", ""), bool(b.get("undo"))); self.js({"ok": True})
    router.add('POST', ['/api/leads/reply'], post_api_leads_reply)
    def post_api_leads_replydraft(self, u, q):
        b = self.body(); book.set(b["id"], reply_draft=b.get("text", "")); self.js({"ok": True})
    router.add('POST', ['/api/leads/replydraft'], post_api_leads_replydraft)
    def post_api_leads_snippets(self, u, q):
        book.snippets(self.body().get("snippets", {})); self.js({"ok": True})
    router.add('POST', ['/api/leads/snippets'], post_api_leads_snippets)
    def post_api_leads_source(self, u, q):
        book.source(q["name"][0], q.get("on", ["0"])[0] == "1"); self.js({"ok": True})
    router.add('POST', ['/api/leads/source'], post_api_leads_source)
    def post_api_leads_draft(self, u, q):
        b = self.body(); book.set(b["id"], draft=b.get("text", "")); self.js({"ok": True})
    router.add('POST', ['/api/leads/draft'], post_api_leads_draft)
    def post_api_leads_templates(self, u, q):
        b = self.body(); book.templates(b.get("templates", []), b.get("active", "")); self.js({"ok": True})
    router.add('POST', ['/api/leads/templates'], post_api_leads_templates)
    def post_api_leads_profile(self, u, q):
        book.profile(self.body().get("profile", {})); self.js({"ok": True})
    router.add('POST', ['/api/leads/profile'], post_api_leads_profile)
    def post_api_leads_refresh(self, u, q):
        book.refresh(q["id"][0]); self.js({"ok": True})
    router.add('POST', ['/api/leads/refresh'], post_api_leads_refresh)
    def post_api_leads_auto(self, u, q):
        b = self.body(); book.auto(b["id"], bool(b.get("on")), b.get("text", "")); self.js({"ok": True})
    router.add('POST', ['/api/leads/auto'], post_api_leads_auto)
    def get_api_leads_auto_next(self, u, q):
        self.js(book.auto_next())
    router.add('GET', ['/api/leads/auto/next'], get_api_leads_auto_next)
    def post_api_leads_auto_done(self, u, q):
        b = self.body(); book.auto_done(b["id"], b.get("result", ""), b.get("note", "")); self.js({"ok": True})
    router.add('POST', ['/api/leads/auto/done'], post_api_leads_auto_done)
    def post_api_leads_keywords(self, u, q):
        book.keywords(self.body().get("keywords", [])); self.js({"ok": True})
    router.add('POST', ['/api/leads/keywords'], post_api_leads_keywords)
