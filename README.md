# Claude Deck

A small always-on-top window for Windows that shows every Claude Code chat you have open, as a grid of pixel critters. You can see which chat is working, which one needs you, and which one is done, and click a tile to jump to that chat.

- A tile turns orange when a chat needs you (a permission or a question), and you can answer it from the deck.
- A red pixel badge on the logo counts the chats that finished. If you leave them waiting, the deck nudges you.
- Drag tiles to reorder them. Chats that are awake stay first and sleeping ones go last. Drag the corner grip to resize the grid.
- The full window (Home) has stats, limits, prompts, templates and a phone page.

## What you need

- Windows 10 or 11, with Windows PowerShell 5.1. It is already installed; PowerShell 7 is not needed.
- [Claude Code](https://claude.com/claude-code) (the desktop app or the CLI).
- Python 3 for the extras: the phone page, stats and update check. The deck itself runs without it.
- Git, to download it and to get updates.

## Install

1. Clone it to this exact folder, because the mod and the deck find each other there:

   ```powershell
   git clone https://github.com/daenhiell/claude-deck "$env:USERPROFILE\.claude\claude-deck"
   ```

2. Turn on the session-deck mod, so each Claude chat reports its state to the deck. Add this to the `env` block of `%USERPROFILE%\.claude\settings.json`, using your own user name:

   ```json
   "env": {
     "CLAUDE_CODE_PLUGIN_DIRS": "C:/Users/<you>/.claude/claude-deck/mod/session-deck"
   }
   ```

   Chats you open after that show up on the deck. Chats that were already open need a restart.

3. Start the deck:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "$env:USERPROFILE\.claude\claude-deck\ClaudeDeck.ps1"
   ```

   To get a desktop shortcut, point a new shortcut at that command.

## Critters

The deck ships with its own starter critters in `starter/`: two orange Claude critters (a classic one and a space-invader one, taking turns chat by chat) with a different hat for each mood, white with a z Z Z when a chat sleeps (drawn in `make_claude_critters.py`), plus the Antigravity and Codex critters. To use your own sheet, put `critters.png` and `critters.json` (same format as `starter/critters.json`) next to `ClaudeDeck.ps1`, and the deck uses those instead. To remake the starter set, run `python make_starter_critters.py`; it needs Pillow (`pip install pillow`).

## Settings and your data

Your settings, keys and logs stay on your PC: `settings.json`, `keys.json` and `*.log` are in `.gitignore`. The update check only reads this repo's commits from GitHub.
