"""Open Claude Deck together with the Claude app (user, 2026-12-07: "kapag inopen ko yung Claude, lalabas din").

Runs from the Startup folder with pythonw (no window). Every 3 s it checks for claude.exe.
When Claude starts (or is already open when this starts) and the deck is not running, it opens the deck.
Only on that start: if you close the deck while Claude stays open, it stays closed.
"""
import ctypes
import os
import subprocess
import time

DECK = os.path.dirname(os.path.abspath(__file__))
NO_WINDOW = 0x08000000


def claude_running():
    out = subprocess.run(["tasklist", "/FI", "IMAGENAME eq claude.exe", "/NH", "/FO", "CSV"],
                         capture_output=True, text=True, creationflags=NO_WINDOW).stdout
    return "claude.exe" in out.lower()


def deck_running():
    # The deck holds this mutex while it runs (ClaudeDeck.ps1).
    h = ctypes.windll.kernel32.OpenMutexW(0x00100000, False, "Local\\ClaudeDeckFloating")  # SYNCHRONIZE
    if h:
        ctypes.windll.kernel32.CloseHandle(h)
    return bool(h)


def open_deck():
    subprocess.Popen(["conhost.exe", "--headless", "powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass",
                      "-WindowStyle", "Hidden", "-File", os.path.join(DECK, "ClaudeDeck.ps1")],
                     creationflags=NO_WINDOW)


was = False
while True:
    try:
        now = claude_running()
        if now and not was and not deck_running():
            open_deck()
        was = now
    except Exception:
        pass
    time.sleep(3)
