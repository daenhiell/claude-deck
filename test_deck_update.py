"""Tests for deck_update.py on throwaway repos (a local "GitHub" and two clones). Run: python test_deck_update.py"""
import os
import subprocess
import tempfile
import unittest

import deck_update as du

ENV = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
GOOD = "Write-Output 'hi'\n"
BROKEN = "function Oops( {\n"


def sh(cwd, *args):
    r = subprocess.run(list(args), cwd=cwd, env=ENV, capture_output=True, text=True)
    assert r.returncode == 0, (args, r.stderr)
    return r.stdout.strip()


class Updater(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        t = self.tmp.name
        self.origin, self.deck, self.dev = (os.path.join(t, n) for n in ("origin.git", "deck", "dev"))
        sh(t, "git", "init", "--bare", "-b", "main", self.origin)
        sh(t, "git", "clone", self.origin, self.dev)
        self.commit(self.dev, "A.ps1", GOOD, "first")
        sh(self.dev, "git", "push", "origin", "HEAD:main")
        sh(t, "git", "clone", self.origin, self.deck)

    def tearDown(self):
        self.tmp.cleanup()

    def commit(self, repo, name, text, msg, push=False):
        with open(os.path.join(repo, name), "w", newline="") as f:
            f.write(text)
        sh(repo, "git", "add", "-A")
        sh(repo, "git", "commit", "-m", msg)
        if push:
            sh(repo, "git", "push", "origin", "HEAD:main")

    def head(self):
        return sh(self.deck, "git", "rev-parse", "HEAD")

    def test_up_to_date_then_behind(self):
        self.assertEqual(du.check(self.deck)["behind"], 0)
        self.commit(self.dev, "A.ps1", GOOD + "# more\n", "Better tiles", push=True)
        info = du.check(self.deck)
        self.assertEqual((info["behind"], info["subjects"], info["error"]), (1, ["Better tiles"], ""))

    def test_good_update_applies_and_keeps_local_files(self):
        with open(os.path.join(self.deck, "settings.json"), "w") as f:   # untracked runtime file
            f.write("{}")
        self.commit(self.dev, "A.ps1", GOOD + "# v2\n", "v2", push=True)
        res = du.apply(self.deck)
        self.assertTrue(res["ok"], res)
        self.assertIn("# v2", open(os.path.join(self.deck, "A.ps1")).read())
        self.assertTrue(os.path.exists(os.path.join(self.deck, "settings.json")))
        self.assertEqual(du.read_state(self.deck)["behind"], 0)

    def test_broken_script_is_rolled_back(self):
        before = self.head()
        self.commit(self.dev, "A.ps1", BROKEN, "oops", push=True)
        res = du.apply(self.deck)
        self.assertFalse(res["ok"])
        self.assertIn("rolled back", res["message"])
        self.assertIn("A.ps1", res["message"])
        self.assertEqual(self.head(), before)
        self.assertEqual(open(os.path.join(self.deck, "A.ps1")).read(), GOOD)

    def test_non_ascii_is_rolled_back(self):
        before = self.head()
        self.commit(self.dev, "A.ps1", GOOD + "# café\n", "accent", push=True)
        res = du.apply(self.deck)
        self.assertFalse(res["ok"])
        self.assertEqual(self.head(), before)

    def test_local_edits_block_the_update(self):
        self.commit(self.dev, "A.ps1", GOOD + "# v2\n", "v2", push=True)
        with open(os.path.join(self.deck, "A.ps1"), "a") as f:
            f.write("# my edit\n")
        before = self.head()
        res = du.apply(self.deck)
        self.assertFalse(res["ok"])
        self.assertIn("not committed", res["message"])
        self.assertEqual(self.head(), before)
        self.assertIn("# my edit", open(os.path.join(self.deck, "A.ps1")).read())

    def test_diverged_is_refused_and_untouched(self):
        self.commit(self.deck, "B.ps1", GOOD, "local only")
        self.commit(self.dev, "A.ps1", GOOD + "# v2\n", "remote", push=True)
        info = du.check(self.deck)
        self.assertTrue(info["diverged"])
        before = self.head()
        self.assertFalse(du.apply(self.deck)["ok"])
        self.assertEqual(self.head(), before)

    def test_offline_keeps_what_was_known(self):
        self.commit(self.dev, "A.ps1", GOOD + "# v2\n", "v2", push=True)
        self.assertEqual(du.check(self.deck)["behind"], 1)
        os.rename(self.origin, self.origin + ".gone")
        info = du.check(self.deck)
        self.assertEqual((info["behind"], info["error"]), (1, "could not reach GitHub"))
        self.assertFalse(du.apply(self.deck)["ok"])   # and it fails safe


if __name__ == "__main__":
    unittest.main()
