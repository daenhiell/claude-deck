"""Claude Deck updater (user, 2026-12-10). Stdlib only, no console window.

  python deck_update.py check [--dir D]   fetch from GitHub and write update.json (how many commits behind)
  python deck_update.py apply [--dir D]   pull --ff-only, check every .ps1, roll back if any is broken

The deck runs `check` in the background and shows "update available"; the Update button runs `apply` and
restarts the deck. A bad .ps1 would stop the deck from starting at all, so apply parses every tracked
.ps1 first and resets to the old commit if one fails. It never touches untracked or ignored files
(settings, leads.json, phone keys), and it refuses when tracked files have local edits.
"""
import json
import os
import subprocess
import sys
import time

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
NOWIN = getattr(subprocess, "CREATE_NO_WINDOW", 0)

# Parses every file in $env:DECK_FILES (PowerShell's own parser, the one the deck runs on) and prints one line per problem.
PARSE = (
    "$ErrorActionPreference='Stop'; foreach($f in ($env:DECK_FILES -split '\\|')){ $t=$null; $e=$null; "
    "[void][System.Management.Automation.Language.Parser]::ParseFile($f,[ref]$t,[ref]$e); "
    "if($e.Count){ ($f | Split-Path -Leaf) + ': ' + $e[0].Message + ' (line ' + $e[0].Extent.StartLineNumber + ')' } }"
)


def git(repo, *args, timeout=30):
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")   # never wait for a password
    try:
        r = subprocess.run(["git", *args], cwd=repo, env=env, capture_output=True, text=True, timeout=timeout,
                           creationflags=NOWIN)
    except (OSError, subprocess.TimeoutExpired) as ex:
        return 1, str(ex)
    # Parse stdout only on success: a git warning on stderr would break int() in check().
    return r.returncode, (r.stdout if r.returncode == 0 else r.stdout + r.stderr).strip()


def state_path(repo):
    return os.path.join(repo, "update.json")


def read_state(repo):
    try:
        with open(state_path(repo), encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def write_state(repo, info):
    tmp = state_path(repo) + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(info, f)
    os.replace(tmp, state_path(repo))
    return info


def check(repo):
    now = int(time.time())
    code, out = git(repo, "fetch", "--quiet", timeout=40)
    if code:   # offline, no git, no access: keep what was known and say why
        return write_state(repo, {**read_state(repo), "checked": now, "error": "could not reach GitHub"})
    code, counts = git(repo, "rev-list", "--left-right", "--count", "HEAD...@{u}")
    if code:
        return write_state(repo, {**read_state(repo), "checked": now, "error": "this branch has no GitHub upstream"})
    ahead, behind = (int(x) for x in counts.split())
    info = {"checked": now, "error": "", "ahead": ahead, "behind": behind, "diverged": bool(ahead and behind),
            "subjects": [], "sha": ""}
    if behind:
        info["subjects"] = git(repo, "log", "--format=%s", "-n", "5", "HEAD..@{u}")[1].splitlines()
        info["sha"] = git(repo, "rev-parse", "@{u}")[1]
    return write_state(repo, info)


def problems_in(repo):
    """What would stop the deck from starting: non-ASCII (PowerShell 5.1 misreads it) or a syntax error."""
    code, out = git(repo, "ls-files", "*.ps1")
    files = [os.path.join(repo, f) for f in out.splitlines()] if not code else []
    if not files:
        return ["no .ps1 files found"]
    bad = []
    for f in files:
        with open(f, "rb") as fh:   # closed before any reset, Windows will not replace an open file
            data = fh.read()
        data = data[3:] if data[:3] == b"\xef\xbb\xbf" else data   # a BOM at the start is fine
        if any(b > 127 for b in data):
            bad.append(os.path.basename(f) + ": non-ASCII characters")
    try:
        r = subprocess.run(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", PARSE],
                           env=dict(os.environ, DECK_FILES="|".join(files)), capture_output=True, text=True,
                           timeout=90, creationflags=NOWIN)
        bad += [x for x in r.stdout.splitlines() if x.strip()]
        if r.returncode:
            bad.append("could not check the scripts: " + r.stderr.strip()[:120])
    except (OSError, subprocess.TimeoutExpired) as ex:
        bad.append("could not check the scripts: %s" % ex)   # no check means no update
    return bad


def apply(repo):
    code, dirty = git(repo, "status", "--porcelain", "--untracked-files=no")
    if code:
        return {"ok": False, "message": "git is not working: " + dirty[:120]}
    if dirty:
        return {"ok": False, "message": "The deck folder has edits that are not committed. Commit or undo them, then update."}
    old = git(repo, "rev-parse", "HEAD")[1]
    code, out = git(repo, "pull", "--ff-only", "--quiet", timeout=90)
    if code:   # diverged, offline, or no upstream: git changed nothing
        return {"ok": False, "message": "Update failed, nothing changed: " + out[-160:]}
    bad = problems_in(repo)
    if bad:
        git(repo, "reset", "--hard", old)   # safe: the tracked files were clean before the pull
        return {"ok": False, "message": "Update rolled back, it would not start: " + bad[0]}
    check(repo)
    return {"ok": True, "message": "Updated."}


def main(argv):
    repo = argv[argv.index("--dir") + 1] if "--dir" in argv else SCRIPT_DIR
    cmd = argv[1] if len(argv) > 1 else ""
    if cmd == "check":
        check(repo)
    elif cmd == "apply":
        print(json.dumps(apply(repo)))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
