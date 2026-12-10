"""Offline backend checks for the Client Finder (no network, temp files). Run: python test_backend.py"""
import json
import os
import tempfile
import unittest

import leads

SAFE = "We need an AI video editor for UGC ads on Meta. Higgsfield and Kling. Skincare brand. Paid test $30. Start your application with \"Hook First\"."
SCAM = "AI video editor. Pay a registration fee of $50 first, then message us on Telegram."
MSG = "Hi! I saw your post. I make AI video ads and can do a paid test first. My work: example.com"


def lead(i, text, pay="$1,000/month", status="new"):
    return {"id": f"olj{i}", "source": "olj", "url": f"https://x/{i}", "title": f"AI video editor {i}", "snippet": text,
            "detail": text, "pay": pay, "type": "full time", "posted": "", "status": status, "found": i, "full": True}


class Backend(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.dir.name, "leads.json")
        self.book = leads.LeadBook(self.path, scanner=lambda kws, known: ([lead(1, SAFE), lead(2, SCAM)], ""))

    def tearDown(self):
        self.dir.cleanup()

    def scan(self):
        self.book.scan(background=False)
        return {x["id"]: x for x in self.book.view()["leads"]}

    def test_scan_saves_and_judges(self):
        v = self.scan()
        self.assertEqual(v["olj1"]["verdict"], "safe")
        self.assertEqual(v["olj2"]["verdict"], "skip")
        self.assertEqual(v["olj1"]["apply_with"], "Hook First")
        self.assertTrue(os.path.exists(self.path))
        self.assertEqual(len(leads.LeadBook(self.path).view()["leads"]), 2)   # survives a restart

    def test_scan_tags_the_search_word(self):
        pages = {"AI video": [{"id": "a", "url": "u/a", "title": "AI video editor", "snippet": "x", "posted": "", "pay": ""}],
                 "copywriter": [{"id": "a", "url": "u/a", "title": "AI video editor", "snippet": "x", "posted": "", "pay": ""},
                                {"id": "b", "url": "u/b", "title": "Copywriter", "snippet": "x", "posted": "", "pay": ""}]}
        orig, origf = leads.parse_list, leads.fetch
        leads.fetch = lambda url: url
        leads.parse_list = lambda html: pages["copywriter" if "copywriter" in html else "AI video"]
        try:
            new, err = leads.scan(["AI video", "copywriter"], {}, detail_max=0, pause=0)
        finally:
            leads.parse_list, leads.fetch = orig, origf
        by = {x["id"]: x["kws"] for x in new}
        self.assertEqual(by, {"a": ["AI video", "copywriter"], "b": ["copywriter"]})

    def test_skill_fit_raises_score(self):
        good = {"title": "Long-term video editor (CapCut)", "snippet": "ongoing monthly videos", "pay": "$900/month"}
        bad = {"title": "Data entry", "snippet": "type numbers", "pay": ""}
        for x in (good, bad):
            x.update(leads.assess(x))
        self.assertIn("Video editing", good["notes"])
        self.assertGreater(leads.rank(good)[0], leads.rank(bad)[0])

    def test_auto_apply_flow(self):
        self.scan()
        self.book.auto("olj1", True, MSG)
        nxt = self.book.auto_next()
        self.assertEqual((nxt["lead"]["id"], nxt["lead"]["text"], nxt["left_today"]), ("olj1", MSG, leads.AUTO_DAILY_CAP))
        self.book.auto_done("olj1", "applied", "sent")
        v = {x["id"]: x for x in self.book.view()["leads"]}["olj1"]
        self.assertEqual((v["status"], v["auto"]["state"]), ("applied", "applied"))
        self.assertIsNone(self.book.auto_next()["lead"])
        with self.assertRaises(ValueError):
            self.book.auto("olj1", True, MSG)            # no second application to the same post

    def test_auto_apply_guards(self):
        self.scan()
        for args in [("olj2", True, MSG), ("olj1", True, "hi"), ("nope", True, MSG)]:
            with self.assertRaises(ValueError):          # scam post, too-short message, unknown id
                self.book.auto(*args)
        self.book.set("olj1", status="dropped")
        with self.assertRaises(ValueError):
            self.book.auto("olj1", True, MSG)            # dropped posts are not applied to
        with self.assertRaises(ValueError):
            self.book.auto_done("olj1", "maybe")

    def test_unsafe_after_approval_is_stopped(self):
        self.scan()
        self.book.auto("olj1", True, MSG)
        self.book.data["items"]["olj1"]["detail"] += " Please pay a registration fee."   # post edited later
        self.assertIsNone(self.book.auto_next()["lead"])
        self.assertEqual(self.book.data["items"]["olj1"]["auto"]["state"], "needs_you")

    def test_daily_cap(self):
        self.book.scanner = lambda kws, known: ([lead(i, SAFE) for i in range(leads.AUTO_DAILY_CAP + 1)], "")
        self.scan()
        for i in range(leads.AUTO_DAILY_CAP + 1):
            self.book.auto(f"olj{i}", True, MSG)
        for _ in range(leads.AUTO_DAILY_CAP):
            self.book.auto_done(self.book.auto_next()["lead"]["id"], "applied")
        self.assertEqual(self.book.auto_next(), {"lead": None, "left_today": 0})

    def test_cancel_and_reset(self):
        self.scan()
        self.book.auto("olj1", True, MSG)
        self.book.auto("olj1", False)
        self.assertNotIn("auto", self.book.data["items"]["olj1"])

    def test_corrupt_file_is_kept_not_overwritten(self):
        with open(self.path, "w") as f:
            f.write("{not json")
        leads.LeadBook(self.path)
        self.assertTrue(os.path.exists(self.path + ".bad"))

    def test_empty_site_answer_is_reported(self):
        orig, leads.fetch = leads.fetch, lambda url, timeout=20: "<html>new layout</html>"
        try:
            new, err = leads.scan(["AI video"], {}, pause=0)
        finally:
            leads.fetch = orig
        self.assertEqual(new, [])
        self.assertIn("no posts", err)

    def test_status_note_and_reply(self):
        self.scan()
        self.book.set("olj1", status="applied", note="x" * 900)
        self.assertEqual(len(self.book.data["items"]["olj1"]["note"]), 500)
        with self.assertRaises(ValueError):
            self.book.set("olj1", status="hired")
        self.book.reply("olj1", "Can you send your rate? Also a call on Zoom?")
        info = {x["id"]: x for x in self.book.view()["leads"]}["olj1"]["reply_info"]
        self.assertTrue({"price", "call"} <= set(info["intents"]))

    def test_templates_and_keywords_validation(self):
        with self.assertRaises(ValueError):
            self.book.templates([], "")
        with self.assertRaises(ValueError):
            self.book.keywords(["  "])
        self.book.keywords(["a", "b", "c", "d", "e", "f", "g"])
        self.assertEqual(len(self.book.data["keywords"]), 6)


if __name__ == "__main__":
    unittest.main()
