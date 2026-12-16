# Claude Deck, floating: a small always-on-top window that shows every Claude
# session the session-deck mod tracks, as a grid of square tiles copied from
# agents-deck (user's reference, 2026-12-03): dark tiles, an orange pixel
# critter with a hat, a mono name and "verb . NN% ctx" under it, a running
# orange line around the border while it works, a solid orange tile when it
# needs you, a striped "hungry . feed me" tile when it finished.
# It reads the mod's store files (each session writes its own card) every 2 s.
# Start it from the "Claude Deck" desktop shortcut. Drag it anywhere; x closes it.
# Click a striped (finished) tile once you've looked at that chat.
# Click the critter bubble to fold the deck into it or open it again.
# -Demo (for testing): open, close, open again, 1.5 s apart.
param([switch]$Demo)

$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
# Art: your own critters.png / logo next to the script, else the starter set made by make_starter_critters.py
# (the original sheet is unlicensed agents-deck art and is never published).
$Art = $(if (Test-Path (Join-Path $Here 'critters.json')) { $Here } else { Join-Path $Here 'starter' })
$Log = Join-Path $Here 'ClaudeDeck.log'

try {
  # One deck at a time.
  $created = $false
  $script:Mutex = New-Object System.Threading.Mutex($true, 'Local\ClaudeDeckFloating', [ref]$created)
  if (-not $created) { exit }

  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
  # Own taskbar identity, so Windows shows logo.ico instead of grouping the deck under powershell.exe's icon.
  try {
    Add-Type -Namespace DeckWin -Name AppId -MemberDefinition '[DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([MarshalAs(UnmanagedType.LPWStr)] string id);'
    [void][DeckWin.AppId]::SetCurrentProcessExplicitAppUserModelID('ClaudeDeck.Floating')
  } catch {}

  # A spring with a little bounce (Framer's spring, duration 0.5, bounce 0.25),
  # from the user's reference video (2026-12-03): the avatar morphs into the
  # whole card, the text waits for the box, on close the text goes first.
  Add-Type -ReferencedAssemblies ([System.Windows.Freezable].Assembly.Location), ([System.Windows.Media.Animation.EasingFunctionBase].Assembly.Location), ([System.Xaml.XamlType].Assembly.Location) @"
using System;
using System.Windows;
using System.Windows.Media.Animation;
public class DeckSpring : EasingFunctionBase {
  public DeckSpring() { EasingMode = EasingMode.EaseIn; }
  protected override double EaseInCore(double t) {
    if (t >= 1) return 1;
    const double z = 0.75, w = 9.0;
    double wd = w * Math.Sqrt(1 - z * z);
    return 1 - Math.Exp(-z * w * t) * (Math.Cos(wd * t) + (z * w / wd) * Math.Sin(wd * t));
  }
  protected override Freezable CreateInstanceCore() { return new DeckSpring(); }
}
"@
  # Tile drag in compiled code (user, 2026-12-14: 'not smooth enough' with the PowerShell handlers): the grabbed tile
  # eases after the mouse every rendered frame, the others slide aside, and it glides into its slot on release.
  # PowerShell gets OnClick(tile) for a press without a drag and OnDrop([me, at]) once the glide ends (or [me, me]).
  Add-Type -ReferencedAssemblies ([System.Windows.FrameworkElement].Assembly.Location), ([System.Windows.UIElement].Assembly.Location), ([System.Windows.DependencyObject].Assembly.Location), ([System.Xaml.XamlType].Assembly.Location) @"
using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
public static class DeckTileDrag {
  public static Action<object> OnClick, OnDrop;
  public static bool Active, Gliding;
  public static string Stats = "";
  static System.Diagnostics.Stopwatch clock = new System.Diagnostics.Stopwatch();
  static double lastFrame, maxGap; static int frames, moves;
  static FrameworkElement tile, panel;
  static Point from, cur;
  static bool moved;
  static List<FrameworkElement> all;
  static List<Point> slots;
  static int me, at;
  static TranslateTransform tr;
  static ScaleTransform sc;
  static readonly IEasingFunction ease = new QuinticEase { EasingMode = EasingMode.EaseOut };
  public static void Attach(FrameworkElement t, FrameworkElement tilesPanel) {
    t.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) {
      FrameworkElement src = e.OriginalSource as FrameworkElement;
      if (src != null && "deck-x".Equals(src.Tag as string)) return;
      if (Gliding) { e.Handled = true; return; }
      e.Handled = true; tile = t; panel = tilesPanel; from = e.GetPosition(panel); moved = false; Active = true; t.CaptureMouse();
    };
    t.PreviewMouseMove += delegate(object s, MouseEventArgs e) { Move(t, e); };
    t.PreviewMouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { if (Active && tile == t) { e.Handled = true; End(t); } };
    t.LostMouseCapture += delegate(object s, MouseEventArgs e) { if (Active && tile == t) Cancel(); };
  }
  static void Anim(Animatable o, DependencyProperty p, double to, int ms, EventHandler done) {
    DoubleAnimation a = new DoubleAnimation(to, new Duration(TimeSpan.FromMilliseconds(ms)));
    a.EasingFunction = ease; Timeline.SetDesiredFrameRate(a, 120);
    if (done != null) a.Completed += done;
    o.BeginAnimation(p, a);
  }
  static void Begin() {
    moved = true;
    all = new List<FrameworkElement>(); slots = new List<Point>();
    foreach (UIElement row in ((Panel)panel).Children) {
      Panel rp = row as Panel; if (rp == null) continue;
      foreach (UIElement c in rp.Children) { FrameworkElement f = c as FrameworkElement; if (f != null) { all.Add(f); slots.Add(f.TranslatePoint(new Point(0, 0), panel)); } }
    }
    me = all.IndexOf(tile); at = me;
    foreach (FrameworkElement f in all) if (f != tile) f.RenderTransform = new TranslateTransform();
    Panel.SetZIndex(tile, 9); UIElement par = VisualTreeHelper.GetParent(tile) as UIElement; if (par != null) Panel.SetZIndex(par, 9);
    tr = new TranslateTransform(); sc = new ScaleTransform(1, 1);
    TransformGroup g = new TransformGroup(); g.Children.Add(sc); g.Children.Add(tr);
    tile.RenderTransformOrigin = new Point(0.5, 0.5); tile.RenderTransform = g;
    Anim(sc, ScaleTransform.ScaleXProperty, 1.07, 160, null); Anim(sc, ScaleTransform.ScaleYProperty, 1.07, 160, null);
    tile.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0.92, new Duration(TimeSpan.FromMilliseconds(160))));
    clock.Restart(); lastFrame = 0; maxGap = 0; frames = 0; moves = 0;
    CompositionTarget.Rendering += Frame;
  }
  // Only measures frame gaps (logged on drop); the tile itself moves 1:1 with the mouse in Move.
  static void Frame(object s, EventArgs e) {
    double now = clock.Elapsed.TotalMilliseconds; if (frames > 0 && now - lastFrame > maxGap) maxGap = now - lastFrame; lastFrame = now; frames++;
  }
  static void Move(FrameworkElement t, MouseEventArgs e) {
    if (!Active || tile != t) return;
    Point p = e.GetPosition(panel); double dx = p.X - from.X, dy = p.Y - from.Y;
    if (!moved) { if (Math.Abs(dx) + Math.Abs(dy) < 4) return; Begin(); }
    tr.X = dx; tr.Y = dy; cur = new Point(dx, dy); moves++;
    double x = slots[me].X + dx, y = slots[me].Y + dy, bd = double.MaxValue; int best = at;
    for (int i = 0; i < slots.Count; i++) { double d = (slots[i].X - x) * (slots[i].X - x) + (slots[i].Y - y) * (slots[i].Y - y); if (d < bd) { bd = d; best = i; } }
    if (best != at) { at = best; Shift(); }
  }
  static void Shift() {
    for (int i = 0; i < all.Count; i++) {
      if (i == me) continue;
      int n = i;
      if (me < at && i > me && i <= at) n = i - 1; else if (me > at && i >= at && i < me) n = i + 1;
      TranslateTransform t = all[i].RenderTransform as TranslateTransform; if (t == null) continue;
      Anim(t, TranslateTransform.XProperty, slots[n].X - slots[i].X, 260, null);
      Anim(t, TranslateTransform.YProperty, slots[n].Y - slots[i].Y, 260, null);
    }
  }
  static void End(FrameworkElement t) {
    Active = false; bool wasMoved = moved;
    t.ReleaseMouseCapture();
    if (!wasMoved) { if (OnClick != null) OnClick(t); return; }
    CompositionTarget.Rendering -= Frame;
    Gliding = true;
    double secs = clock.Elapsed.TotalSeconds;
    Stats = string.Format("drag {0:0.0}s frames {1} ({2:0} fps) worst gap {3:0} ms moves {4}", secs, frames, frames / Math.Max(secs, 0.001), maxGap, moves);
    int m = me, a = at;
    Anim(sc, ScaleTransform.ScaleXProperty, 1, 220, null); Anim(sc, ScaleTransform.ScaleYProperty, 1, 220, null);
    tile.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(1, new Duration(TimeSpan.FromMilliseconds(220))));
    Anim(tr, TranslateTransform.XProperty, slots[a].X - slots[m].X, 240, null);
    Anim(tr, TranslateTransform.YProperty, slots[a].Y - slots[m].Y, 240, delegate { Gliding = false; if (OnDrop != null) OnDrop(new int[] { m, a }); });
  }
  static void Cancel() {
    Active = false;
    if (!moved) return;
    CompositionTarget.Rendering -= Frame;
    Gliding = false;
    if (OnDrop != null) OnDrop(new int[] { me, me });
  }
}
// Corner grip in compiled code (user, 2026-12-14: grip stretch was laggy): while dragging only the box frame and its clip
// follow the mouse; PowerShell gets OnStart() first (to make room) and OnEnd([dx, dy]) in DIPs to snap and reflow once.
public static class DeckGripDrag {
  public static Action<object> OnStart, OnEnd;
  public static bool Active;
  // Set by OnStart: box padding around the tiles, one column / row in DIPs, how many tiles, most columns.
  public static double PadW, PadH, CW = 120, RH = 116;
  public static int Count = 1, MaxCols = 4;
  static Point at; static double w0, h0, w, h; static bool moved;
  static FrameworkElement box; static RectangleGeometry clip;
  public static void Attach(FrameworkElement grip, FrameworkElement b, RectangleGeometry c) {
    grip.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) {
      if (e.ClickCount >= 2) return;
      e.Handled = true; box = b; clip = c; Active = true;
      if (OnStart != null) OnStart(null);
      box.BeginAnimation(FrameworkElement.WidthProperty, null); box.BeginAnimation(FrameworkElement.HeightProperty, null);
      clip.BeginAnimation(RectangleGeometry.RectProperty, null);
      w0 = w = box.ActualWidth; h0 = h = box.ActualHeight; at = Screen(grip, e); moved = false;
      grip.CaptureMouse();
    };
    grip.PreviewMouseMove += delegate(object s, MouseEventArgs e) {
      if (!Active) return;
      Point p = Screen(grip, e);
      if (!moved && Math.Abs(p.X - at.X) + Math.Abs(p.Y - at.Y) < 4) return;
      moved = true;
      double rawW = w0 - (p.X - at.X), rawH = h0 + (p.Y - at.Y);
      // The limits follow the tiles (user, 2026-12-14): no wider than all tiles in one row, no taller than the
      // rows those columns need; past a limit the box only gives a little, like a rubber band.
      int cols = (int)Math.Max(1, Math.Min(MaxCols, Math.Round((rawW - PadW) / CW)));
      int rows = (int)Math.Ceiling(Count / (double)cols);
      w = Rubber(rawW, PadW + CW, PadW + MaxCols * CW);
      h = Rubber(rawH, PadH + rows * RH, PadH + rows * RH);   // height = the rows the columns need, so no chat is ever cut off
      box.Width = w; box.Height = h; clip.Rect = new Rect(0, 0, w, h);
    };
    grip.PreviewMouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e) { if (Active) { e.Handled = true; Finish(grip); } };
    grip.LostMouseCapture += delegate(object s, MouseEventArgs e) { if (Active) Finish(grip); };
  }
  static double Rubber(double v, double lo, double hi) {
    if (v > hi) return hi + 22 * (1 - Math.Exp(-(v - hi) / 60));
    if (v < lo) return lo - 22 * (1 - Math.Exp(-(lo - v) / 60));
    return v;
  }
  // Mouse position in DIPs of the screen, so the box moving under the mouse does not feed back.
  static Point Screen(FrameworkElement g, MouseEventArgs e) {
    Point p = g.PointToScreen(e.GetPosition(g));
    PresentationSource ps = PresentationSource.FromVisual(g);
    return ps != null ? ps.CompositionTarget.TransformFromDevice.Transform(p) : p;
  }
  static void Finish(FrameworkElement grip) {
    Active = false; grip.ReleaseMouseCapture();
    if (OnEnd != null) OnEnd(new double[] { w, h, moved ? 1 : 0 });
  }
}
"@

  # Found per user, not hardcoded (2026-12-14, for people who download the deck): the CLI's own store plus any
  # Desktop App Cloner profiles.
  $StoreDirs = @(@(Get-ChildItem (Join-Path $env:USERPROFILE 'DesktopAppCloner\config\*\plugins\store') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) +
    (Join-Path $env:USERPROFILE '.claude\plugins\store'))
  $GoneMs = 60000
  # Antigravity cards have no heartbeat: keep them 6 h, and a card "working" with no hook
  # for 3 min counts as done (its Stop hook may not fire on Windows).
  $AgyGoneMs = 21600000
  $AgyQuietMs = 180000
  # 2026-12-03 (user): a chat that is idle and unused for 10 minutes falls asleep (the white sleeping critter,
  # 'zzz sleeping'); it wakes when its status changes. The x on a tile removes it from the
  # deck until that chat's status changes again (hidden.json: id -> since).
  $SleepMs = 600000
  $HiddenFile = Join-Path $Here 'hidden.json'
  $script:Hidden = @{}
  try { if (Test-Path $HiddenFile) { foreach ($hp in (Get-Content $HiddenFile -Raw | ConvertFrom-Json).PSObject.Properties) { $script:Hidden[$hp.Name] = [double]$hp.Value } } } catch {}
  $Order = @{ needs = 0; working = 1; done = 2; idle = 3 }
  $Dot = [char]0x00B7

  # Tile size and the look (kept ASCII-only: Windows PowerShell reads this file as ANSI).
  # Smaller on 2026-12-03 (user: "make it smaller"), was 156 x 150.
  $TW = 116; $TH = 112
  # Colors and font from Agent Bay's black and white theme (user, 2026-12-03:
  # "copy style of agentbay", square corners kept). Orange is only for "needs
  # you" and the critters.
  $Orange = '#FF5A0A'
  $TileBg = '#181818'
  $Edge = '#262626'
  $NameInk = '#EEEEEE'
  $Gray = '#8D8D8D'

  function Get-Brush([string]$hex) {
    $b = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex)
    $b.Freeze()
    return $b
  }

  # Same math as the mod's name bar colors.
  function Get-HslHex([double]$h, [double]$s, [double]$l) {
    $s = $s / 100; $l = $l / 100
    $a = $s * [Math]::Min($l, 1 - $l)
    $f = {
      param($n)
      $k = ($n + $h / 30) % 12
      $l - $a * [Math]::Max(-1, [Math]::Min($k - 3, [Math]::Min(9 - $k, 1)))
    }
    $rgb = @(0, 8, 4) | ForEach-Object { '{0:X2}' -f [int][Math]::Round((& $f $_) * 255) }
    return '#' + ($rgb -join '')
  }

  function Get-Cut([string]$text, [int]$max) {
    if (-not $text) { return '' }
    $flat = ($text -replace '\s+', ' ').Trim()
    if ($flat.Length -gt $max) { return $flat.Substring(0, $max - 1) + [char]0x2026 }
    return $flat
  }

  function Get-Hash([string]$s) {
    $n = 0
    foreach ($ch in $s.ToCharArray()) { $n = ($n * 31 + [int]$ch) % 1000003 }
    return $n
  }

  # Is the Claude app the window in front? (user32; class name kept unique)
  try { Add-Type -Namespace DeckWin -Name Fg -MemberDefinition '[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr h, out uint pid);' } catch {}
  function Test-ClaudeForeground {
    try {
      $h = [DeckWin.Fg]::GetForegroundWindow(); [uint32]$fp = 0
      [void][DeckWin.Fg]::GetWindowThreadProcessId($h, [ref]$fp)
      $pr = Get-Process -Id $fp -ErrorAction SilentlyContinue
      return [bool]($pr -and $pr.ProcessName -eq 'claude')
    } catch { return $false }
  }

  # When the person last looked at each chat in the app: the app's own session files
  # carry lastFocusedAt. Only files that changed are re-read. Returns cli id -> ms.
  $script:FocusCache = @{}
  $script:FocusAt = 0
  function Get-AppFocus {
    # One folder scan per refresh: Get-Agents asks up to 3 times a tick, ~60 ms each on the UI thread.
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    if (($nowMs - $script:FocusAt) -lt 1500 -and $script:FocusRes) { return $script:FocusRes }
    $res = @{}
    # $AppSessionDirs is defined further down; this runs at startup before that line, so guard it.
    $files = @(foreach ($d in @($AppSessionDirs)) { if ($d -and (Test-Path $d)) { Get-ChildItem $d -Recurse -Depth 2 -Filter 'local_*.json' -ErrorAction SilentlyContinue | Add-Member -NotePropertyName DeckDir -NotePropertyValue $d -PassThru } })
    foreach ($f in $files) {
      $c = $script:FocusCache[$f.FullName]
      if (-not $c -or $c.mtime -ne $f.LastWriteTimeUtc.Ticks) {
        try { $txt = [IO.File]::ReadAllText($f.FullName) } catch { continue }
        $m1 = [regex]::Match($txt, '"cliSessionId"\s*:\s*"([^"]+)"')
        $m2 = [regex]::Match($txt, '"lastAssistantCliSessionId"\s*:\s*"([^"]+)"')
        $m3 = [regex]::Match($txt, '"lastFocusedAt"\s*:\s*(\d+)')
        $m4 = [regex]::Match($txt, '"title"\s*:\s*("(?:[^"\\]|\\.)*")')
        $m5 = [regex]::Match($txt, '"isArchived"\s*:\s*(true|false)')
        $m6 = [regex]::Match($txt, '"lastActivityAt"\s*:\s*(\d+)')
        $m8 = [regex]::Match($txt, '"createdAt"\s*:\s*(\d+)')
        $ttl = ''; if ($m4.Success) { try { $ttl = [string]($m4.Groups[1].Value | ConvertFrom-Json) } catch {} }
        $m7 = [regex]::Match($txt, '"sessionId"\s*:\s*"([^"]+)"')  # first match = top-level id (checked on all 86 files, 2026-12-07)
        $c = @{ mtime = $f.LastWriteTimeUtc.Ticks; sid = $m7.Groups[1].Value; dir = $f.DeckDir; cli = $m1.Groups[1].Value; cli2 = $m2.Groups[1].Value; focused = $(if ($m3.Success) { [double]$m3.Groups[1].Value } else { 0 }); title = $ttl; archived = ($m5.Success -and $m5.Groups[1].Value -eq 'true'); activity = $(if ($m6.Success) { [double]$m6.Groups[1].Value } else { 0 }); created = $(if ($m8.Success) { [double]$m8.Groups[1].Value } else { 0 }) }
        $script:FocusCache[$f.FullName] = $c
      }
      if ($c.cli) { $res[$c.cli] = $c.focused }
      if ($c.cli2) { $res[$c.cli2] = $c.focused }
    }
    $script:FocusRes = $res; $script:FocusAt = $nowMs
    return $res
  }

  # Every chat the app knows (for the add-a-chat list).
  function Get-AppChats {
    [void](Get-AppFocus)
    return @($script:FocusCache.Values | Where-Object { $_.cli -and -not $_.archived } | ForEach-Object { [pscustomobject]@{ cli = [string]$_.cli; title = [string]$_.title; focused = [double]$_.focused; activity = [double]$_.activity } })
  }

  # Is a chat busy, read from its own transcript (user, 2026-12-09: no working animation while the
  # session-deck mod is down). The last message decides: Claude's reply that ended its turn = quiet;
  # anything else (your prompt, a tool call, a tool result) = working. A file quiet for 10 min = not working.
  $script:ChatFileOf = @{}
  $script:LiveCache = @{}
  function Get-ChatFile([string]$cli) {
    $f = $script:ChatFileOf[$cli]
    if ($f -and (Test-Path -LiteralPath $f)) { return $f }
    foreach ($root in $ProjRoots) {
      if (-not (Test-Path $root)) { continue }
      $hit = Get-ChildItem $root -Depth 1 -Filter "$cli.jsonl" -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($hit) { $script:ChatFileOf[$cli] = $hit.FullName; return $hit.FullName }
    }
    return $null
  }
  function Get-ChatLive([string]$cli) {
    $f = Get-ChatFile $cli
    if (-not $f) { return '' }
    $fi = Get-Item -LiteralPath $f
    $c = $script:LiveCache[$cli]
    if ($c -and $c.mtime -eq $fi.LastWriteTimeUtc.Ticks) { $st = $c.state }
    else {
      $st = 'quiet'
      try {
        $fs = [IO.File]::Open($f, 'Open', 'Read', 'ReadWrite')
        try { [void]$fs.Seek([Math]::Max(0, $fs.Length - 262144), 'Begin'); $txt = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Close() }
        $lines = $txt -split "`n"
        for ($i = $lines.Count - 1; $i -ge 1; $i--) {
          $ln = $lines[$i]
          if ($ln -match '"isMeta":true' -or $ln -match '"isSidechain":true') { continue }
          if ($ln -match '^\{"parentUuid".*?"type":"assistant"') { $m = [regex]::Match($ln, '"stop_reason":"(\w+)"'); $st = $(if ($m.Success -and $m.Groups[1].Value -ne 'end_turn') { 'working' } else { 'quiet' }); break }
          if ($ln -match '^\{"parentUuid".*?"type":"user"') { $st = $(if ($ln -match 'Request interrupted by user') { 'quiet' } else { 'working' }); break }
        }
      } catch {}
      $script:LiveCache[$cli] = @{ mtime = $fi.LastWriteTimeUtc.Ticks; state = $st }
    }
    if ($st -eq 'working' -and ((Get-Date).ToUniversalTime() - $fi.LastWriteTimeUtc).TotalMinutes -gt 10) { $st = 'quiet' }
    return $st
  }
  $script:WasWorking = @{}
  $script:QuietDone = @{}

  # Chats you added by hand (they have no deck card of their own): extra.json.
  $ExtraFile = Join-Path $Here 'extra.json'
  $script:Extras = @()
  # Parens: PS 5.1 passes a JSON array down the pipe as one item, which merged every added chat into one tile.
  try { if (Test-Path $ExtraFile) { $script:Extras = @((Get-Content $ExtraFile -Raw | ConvertFrom-Json) | Where-Object { $_.id }) } } catch {}
  function Save-Extras {
    try { [System.IO.File]::WriteAllText($ExtraFile, (ConvertTo-Json -InputObject @($script:Extras)), (New-Object System.Text.UTF8Encoding($false))) }
    catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) extras save failed: $_" }
  }
  function Add-ChatToDeck([string]$cli, [string]$label) {
    if ($script:Hidden.ContainsKey($cli)) { $script:Hidden.Remove($cli); try { [System.IO.File]::WriteAllText($HiddenFile, ($script:Hidden | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false))) } catch {} }
    if (-not (@($script:Extras | Where-Object { [string]$_.id -eq $cli }).Count)) { $script:Extras = @($script:Extras) + [pscustomobject]@{ id = $cli; label = $label }; Save-Extras }
    $script:Shown = ''; Update-Deck
  }

  # Every live card from every store file, most urgent first.
  # Antigravity chats join by themselves too, like the Claude ones (user, 2026-12-09: "same system"):
  # a conversation whose transcript changed in the last 10 minutes gets a card, even when the hook
  # did not run. A card the hook wrote later than the transcript is left alone (it knows more).
  $AgyBrain = Join-Path $env:USERPROFILE '.gemini\antigravity\brain'
  $script:AgySeen = @{}
  function Sync-AgyCards([string]$cardDir) {
    if (-not (Test-Path $AgyBrain)) { return }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    foreach ($d in @(Get-ChildItem $AgyBrain -Directory -ErrorAction SilentlyContinue)) {
      if ($d.Name -notmatch '^[0-9a-fA-F-]{36}$') { continue }
      $fi = Get-Item -LiteralPath (Join-Path $d.FullName '.system_generated\logs\transcript.jsonl') -ErrorAction SilentlyContinue
      if (-not $fi) { continue }
      $mt = [double](New-Object DateTimeOffset $fi.LastWriteTimeUtc).ToUnixTimeMilliseconds()
      if (($now - $mt) -gt $SleepMs -or $script:AgySeen[$d.Name] -eq $mt) { continue }
      $script:AgySeen[$d.Name] = $mt
      try {
        if (-not (Test-Path $cardDir)) { [void](New-Item -ItemType Directory $cardDir) }
        $card = Join-Path $cardDir "$($d.Name).json"
        $old = $null; try { $old = [IO.File]::ReadAllText($card) | ConvertFrom-Json } catch {}
        if ($old -and [double]$old.updatedAt -ge $mt) { continue }
        $fs = [IO.File]::Open($fi.FullName, 'Open', 'Read', 'ReadWrite')
        try {
          $sr = New-Object IO.StreamReader($fs)
          $headTxt = $(if ($old -and $old.label) { '' } else { $buf = New-Object char[] 65536; $n = $sr.Read($buf, 0, 65536); New-Object string ($buf, 0, $n) })
          [void]$fs.Seek([Math]::Max(0, $fs.Length - 131072), 'Begin'); $sr.DiscardBufferedData(); $tailTxt = $sr.ReadToEnd()
        } finally { $fs.Close() }
        $label = $(if ($old -and $old.label) { [string]$old.label } else { '' })
        if (-not $label) {
          foreach ($ln in ($headTxt -split "`n")) {
            if ($ln -notmatch '"source"\s*:\s*"USER_EXPLICIT"') { continue }
            try { $label = ([string]($ln | ConvertFrom-Json).content -replace '<[^>]+>', ' ' -replace '\s+', ' ').Trim() } catch {}
            if ($label) { break }
          }
        }
        if ($label.Length -gt 60) { $label = $label.Substring(0, 59) + [char]0x2026 }
        # Working until the model gives a final answer: its last step done, with no tool call.
        $st = 'working'; $model = $(if ($old) { [string]$old.model } else { '' })
        $lines = @($tailTxt -split "`n" | Where-Object { $_.Trim().StartsWith('{') })
        if ($lines.Count) {
          try {
            $last = $lines[-1] | ConvertFrom-Json
            if ($last.model) { $model = [string]$last.model }
            if ($last.source -eq 'MODEL' -and $last.status -eq 'DONE' -and -not $last.tool_calls) { $st = 'done' }
          } catch {}
        }
        $since = $(if ($old -and [string]$old.status -eq $st) { [double]$old.since } else { $mt })
        $c = [ordered]@{ id = $d.Name; kind = 'agy'; label = $(if ($label) { $label } else { 'Antigravity chat' }); labelFrom = 'transcript'
          status = $st; activity = $st; model = $model; cwd = ''; startedAt = $(if ($old) { [double]$old.startedAt } else { $mt }); since = $since; updatedAt = $mt; contextPct = 0 }
        [IO.File]::WriteAllText("$card.deck-tmp", ($c | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
        Move-Item -LiteralPath "$card.deck-tmp" -Destination $card -Force
      } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) agy sync $($d.Name): $_" }
    }
  }

  # Codex chats (user, 2026-12-09 "Codex din"; 2026-12-11 "synced with Codex"): the Codex app keeps its threads
  # in ~\.codex\state_5.sqlite, not in the rollout files (those stop being written), so codex_sync.py reads the
  # databases and writes the cards into agy\. It runs only when a database changed, in the background; the
  # cards it writes show on the next tick.
  $CodexHome = Join-Path $env:USERPROFILE '.codex'
  $script:CodexStamp = ''
  $script:AgyFrontAt = 0
  $script:CodexProc = $null
  function Sync-CodexCards([string]$cardDir) {
    if (-not (Test-Path (Join-Path $CodexHome 'state_5.sqlite'))) { return }
    $stamp = (@('state_5.sqlite', 'state_5.sqlite-wal', 'thread_history_1.sqlite-wal') | ForEach-Object {
      $f = Join-Path $CodexHome $_; if (Test-Path $f) { (Get-Item $f).LastWriteTimeUtc.Ticks } }) -join ','
    if ($stamp -eq $script:CodexStamp) { return }
    if ($script:CodexProc -and -not $script:CodexProc.HasExited) { return }
    try { $script:CodexProc = Start-DeckPy @((Join-Path $Here 'codex_sync.py')) $false; $script:CodexStamp = $stamp }
    catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) codex sync: $_" }
  }

  function Get-Agents {
    $script:FocNow = $null
    $hid = @{}   # chats hidden with x; the app-chat auto-add below must not bring them back
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $list = @()
    foreach ($dir in $StoreDirs) {
      if (-not (Test-Path $dir)) { continue }
      foreach ($file in Get-ChildItem $dir -Filter 'session-deck*.json' -ErrorAction SilentlyContinue) {
        try { $json = Get-Content $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        foreach ($p in $json.PSObject.Properties) {
          if (-not $p.Name.StartsWith('agent:')) { continue }
          $a = $p.Value
          if (($now - [double]$a.updatedAt) -gt $GoneMs) { continue }
          $since = $(if ($a.since) { [double]$a.since } else { [double]$a.startedAt })
          if ($script:Hidden.ContainsKey([string]$a.id) -and $script:Hidden[[string]$a.id] -ge $since) { $hid[[string]$a.id] = 1; continue }
          $sleepy = ([string]$a.status -eq 'idle') -and (($now - $since) -ge $SleepMs)
          # In use = you focused it in the app within the window, or the app is in front on it right now.
          if ($sleepy) {
            if ($null -eq $script:FocNow) {
              $fm = Get-AppFocus; $ft = 0; foreach ($fv in $fm.Values) { if ([double]$fv -gt $ft) { $ft = [double]$fv } }
              $script:FocNow = @{ map = $fm; top = $ft; front = (Test-ClaudeForeground) }
            }
            $fa = $(if ($script:FocNow.map.ContainsKey([string]$a.id)) { [double]$script:FocNow.map[[string]$a.id] } else { 0 })
            if ($fa -gt 0 -and ((($now - $fa) -lt $SleepMs) -or ($script:FocNow.front -and $fa -eq $script:FocNow.top))) { $sleepy = $false }
          }
          $a | Add-Member -NotePropertyName _sleeping -NotePropertyValue $sleepy -Force
          $a | Add-Member -NotePropertyName _since -NotePropertyValue $since -Force
          $a | Add-Member -NotePropertyName _file -NotePropertyValue $file.FullName -Force
          $a | Add-Member -NotePropertyName _key -NotePropertyValue $p.Name -Force
          $list += $a
        }
      }
    }
    # Antigravity conversations (user, 2026-12-07): ag_hook.py keeps one card each in agy\.
    $agyDir = Join-Path $Here 'agy'
    Sync-AgyCards $agyDir
    Sync-CodexCards $agyDir   # Codex cards live next to the Antigravity ones
    # Antigravity keeps no "read" flag, so its window being in front after a chat finished counts as seen
    # (user, 2026-12-11: the green goes away once you open it there, same as Codex).
    try {
      $h = [DeckWin.Fg]::GetForegroundWindow(); [uint32]$fp = 0; [void][DeckWin.Fg]::GetWindowThreadProcessId($h, [ref]$fp)
      $pr = Get-Process -Id $fp -ErrorAction SilentlyContinue
      if ($pr -and $pr.ProcessName -eq 'Antigravity') { $script:AgyFrontAt = $now }
    } catch {}
    if (Test-Path $agyDir) {
      foreach ($file in Get-ChildItem $agyDir -Filter '*.json' -ErrorAction SilentlyContinue) {
        try { $a = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json } catch { continue }
        if (-not $a.id -or ($now - [double]$a.updatedAt) -gt $AgyGoneMs) { if ($a.id) { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction SilentlyContinue }; continue }
        if ([string]$a.status -eq 'working' -and ($now - [double]$a.updatedAt) -gt $AgyQuietMs) { $a.status = 'done'; $a.activity = 'done'; $a.since = [double]$a.updatedAt }
        if ([string]$a.kind -eq 'agy' -and [string]$a.status -eq 'done' -and [double]$script:AgyFrontAt -gt ([double]$a.since + 1500)) { $a.status = 'idle'; $a.activity = 'idle' }
        $since = [double]$a.since
        if ($script:Hidden.ContainsKey([string]$a.id) -and $script:Hidden[[string]$a.id] -ge $since) { $hid[[string]$a.id] = 1; continue }
        $a | Add-Member -NotePropertyName _sleeping -NotePropertyValue (([string]$a.status -eq 'idle') -and (($now - $since) -ge $SleepMs)) -Force
        $a | Add-Member -NotePropertyName _since -NotePropertyValue $since -Force
        $a | Add-Member -NotePropertyName _file -NotePropertyValue $file.FullName -Force
        $a | Add-Member -NotePropertyName _key -NotePropertyValue '' -Force
        $list += $a
      }
    }
    # The name the chat has in the app's sidebar, not its first prompt (user,
    # 2026-12-03: "dapat ung pangalan ng chat nakalagay jan").
    if ($list.Count) {
      [void](Get-AppFocus)
      $titles = @{}
      foreach ($c in @($script:FocusCache.Values)) {
        if (-not $c.title) { continue }
        if ($c.cli) { $titles[[string]$c.cli] = $c.title }
        if ($c.cli2 -and -not $titles.ContainsKey([string]$c.cli2)) { $titles[[string]$c.cli2] = $c.title }
      }
      foreach ($a in $list) { $t = $titles[[string]$a.id]; if ($t) { $a | Add-Member -NotePropertyName label -NotePropertyValue ([string]$t) -Force } }
    }
    # 2026-12-03 (user): a done chat you are already in must not stay green. It counts as
    # seen when you focused it after it finished, or when the Claude app is in front and it
    # is the chat you focused last.
    # Every chat you open or start in the app joins the deck by itself (user, 2026-12-09): the
    # session-deck mod stopped writing cards, so the app's own session files are the source now.
    # A chat you closed with x comes back only after new activity in it.
    [void](Get-AppFocus)
    foreach ($c in @($script:FocusCache.Values)) {
      if (-not $c.cli -or $c.archived) { continue }
      $fresh = [Math]::Max([Math]::Max([double]$c.created, [double]$c.activity), [double]$c.focused)
      if (($now - $fresh) -gt $SleepMs) { continue }
      $cid = [string]$c.cli
      if (@($list | Where-Object { [string]$_.id -eq $cid }).Count -or @($script:Extras | Where-Object { [string]$_.id -eq $cid }).Count) { continue }
      if ($hid.ContainsKey($cid) -or ($script:Hidden.ContainsKey($cid) -and [double]$script:Hidden[$cid] -ge $fresh)) { continue }
      $script:Extras = @($script:Extras) + [pscustomobject]@{ id = $cid; label = [string]$c.title }; Save-Extras
    }
    if ($script:Extras.Count) {
      $chats = Get-AppChats
      $have = @($list | ForEach-Object { [string]$_.id })
      foreach ($x in @($script:Extras)) {
        if ($have -contains [string]$x.id -or $hid.ContainsKey([string]$x.id)) { continue }
        $ch = @($chats | Where-Object { $_.cli -eq [string]$x.id })[0]
        $used = $(if ($ch) { [double]$ch.focused } else { 0 }); if ($used -le 0) { $used = $now }
        $lab = $(if ($ch -and $ch.title) { $ch.title } else { [string]$x.label })
        # Working / done from the chat's transcript; done stays green until you open the chat.
        $xid = [string]$x.id; $st = 'idle'; $act = 'added'
        if ((Get-ChatLive $xid) -eq 'working') { $st = 'working'; $act = 'working'; $script:WasWorking[$xid] = $true; $script:QuietDone.Remove($xid) }
        elseif ($script:WasWorking.ContainsKey($xid)) { $script:WasWorking.Remove($xid); $script:QuietDone[$xid] = $now }
        if ($st -ne 'working' -and $script:QuietDone.ContainsKey($xid)) { $st = 'done'; $act = 'done'; $used = [double]$script:QuietDone[$xid] }
        $list += [pscustomobject]@{ id = [string]$x.id; label = $lab; status = $st; activity = $act; contextPct = 0; hue = $null; startedAt = $used; since = $used; updatedAt = $now; ask = $null; model = ''; costUsd = 0; _extra = $true; _since = $used; _sleeping = ($st -eq 'idle' -and ($now - $used) -ge $SleepMs) }
      }
    }
    $doneNow = @($list | Where-Object { [string]$_.status -eq 'done' })
    if ($doneNow.Count) {
      $foc = Get-AppFocus
      $front = Test-ClaudeForeground
      $top = 0; foreach ($v in $foc.Values) { if ([double]$v -gt $top) { $top = [double]$v } }
      # Chats opened on the phone page count as seen too (phone.py writes the time).
      $seen = $null; try { $seen = Get-Content (Join-Path $Here 'phone-seen.json') -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
      foreach ($a in $doneNow) {
        $ps = $(if ($seen) { $seen.PSObject.Properties[[string]$a.id] })
        if ($ps -and [double]$ps.Value -ge [double]$a._since) {
          Set-Checked $a; $a.status = 'idle'; $a.activity = 'checked'; $a._sleeping = $false; continue
        }
        $fa = $(if ($foc.ContainsKey([string]$a.id)) { [double]$foc[[string]$a.id] } else { 0 })
        if ($fa -gt 0 -and (($fa -ge [double]$a._since) -or ($front -and $fa -eq $top))) {
          Set-Checked $a; $a.status = 'idle'; $a.activity = 'checked'; $a._sleeping = $false
        }
      }
    }
    return $list | Sort-Object @{ Expression = { $Order[[string]$_.status] } }, @{ Expression = { [double]$_.startedAt } }
  }

  # The x on a tile: hide that chat until its status changes (it keeps heartbeating, so
  # deleting its card would not stick).
  function Remove-FromDeck($a) {
    if ($a._extra) {
      $script:Extras = @($script:Extras | Where-Object { [string]$_.id -ne [string]$a.id }); Save-Extras
      # Remember when, so the auto-add above leaves it out until the chat is used again.
      $script:Hidden[[string]$a.id] = [double][DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
      try { [System.IO.File]::WriteAllText($HiddenFile, ($script:Hidden | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false))) } catch {}
      $script:Shown = ''; Update-Deck; return
    }
    try {
      $script:Hidden[[string]$a.id] = [double]$a._since
      # Prune by age: hidden chats are left out of Get-Agents, so "not live" unhid the previous x (2026-12-16).
      $old = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - 30 * 86400000
      foreach ($k in @($script:Hidden.Keys)) { if ($k -ne [string]$a.id -and [double]$script:Hidden[$k] -lt $old) { $script:Hidden.Remove($k) } }
      [System.IO.File]::WriteAllText($HiddenFile, ($script:Hidden | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) remove failed: $_" }
    $script:Shown = ''; Update-Deck
  }

  # Write "checked" into a done card, the way the pane's button does.
  function Set-Checked($a) {
    if ($a._extra) { $script:QuietDone.Remove([string]$a.id); return }
    try {
      $json = Get-Content $a._file -Raw -Encoding UTF8 | ConvertFrom-Json
      # An Antigravity card is its own file; a Claude card is one key of the mod's store.
      $card = $(if ([string]$a.kind -in 'agy', 'codex') { $json } else { $json.PSObject.Properties[$a._key].Value })
      # Codex/Antigravity cards still saying 'working' but shown done after going quiet clear too.
      if ($card -and ($card.status -eq 'done' -or ([string]$a.kind -in 'agy', 'codex' -and [string]$a.status -eq 'done'))) {
        $card.status = 'idle'
        $card.activity = 'checked'
        $tmp = $a._file + '.deck-tmp'
        [System.IO.File]::WriteAllText($tmp, ($json | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $tmp -Destination $a._file -Force
      }
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) mark checked failed: $_" }
  }

  # The mod's activity words, cut to agents-deck's one-word verbs.
  function Get-ShortVerb([string]$act) {
    switch -Regex ($act) {
      '^reading' { return 'read' }
      '^editing' { return 'edit' }
      '^running' { return 'bash' }
      '^searching' { return 'search' }
      '^browsing' { return 'web' }
      '^delegating' { return 'agent' }
      'todo|plan' { return 'plan' }
      'skill' { return 'skill' }
      'compact' { return 'compacting' }
      '^thinking' { return 'think' }
      '^using (.+)$' { return (Get-Cut $Matches[1].ToLower() 10) }
    }
    if ($act) { return (Get-Cut $act.ToLower() 12) }
    return 'work'
  }

  function Get-StatusLine($a) {
    $act = [string]$a.activity
    $ctx = $(if ([string]$a.kind -eq 'agy') { 'antigravity' } elseif ([string]$a.kind -eq 'codex') { 'codex' } else { "$([int]$a.contextPct)% ctx" })
    if ($a._sleeping) { return 'zzz sleeping' }
    switch ([string]$a.status) {
      'needs' {
        if ($a.ask) {
          if ($a.ask.kind -eq 'question') { return 'pick an answer' }
          $tool = [string]$a.ask.tool
          if ($tool -match '^mcp__.+__(.+)$') { $tool = $Matches[1] }
          return "allow $(Get-Cut $tool.ToLower() 12)?"
        }
        if ($act -match 'question') { return 'pick an answer' }
        if ($act -match 'use (\S+)') { return "allow $($Matches[1].ToLower().TrimEnd('.', ',', ':'))?" }
        return 'needs you'
      }
      'done' { return "done $Dot open it" }
      'idle' { return 'idle' }
      default { return "$(Get-ShortVerb $act) $Dot $ctx" }
    }
  }

  # Pixel art. '.' is empty; every other letter is a color from the map.
  # Critter pixels are twice as tall as wide, like terminal quarter blocks.
  $Critter = @(
    '...OOOOOOOOOOOO...',
    '...OO.OOOOOO.OO...',
    '.OOOO.OOOOOO.OOOO.',
    '...OOOOOOOOOOOO...',
    '....O.O....O.O....'
  )
  # One critter per chat, from agents-deck's own sprite sheet (user,
  # 2026-12-03: "eto dapat sheets para ma animate rin"). critters.png holds
  # all 32 rows of the repo's golden image (16 Claude + 16 Codex looks) x 7
  # frames, cut by cut_critters32.py; the next 32 rows repeat them with a dark
  # body for the orange and green tiles. Frames were drawn at clock ticks
  # 0, 3, 6, 10, 12, 16, 22 (50 ms each). Each chat keeps one look (its hat)
  # and plays its 7 frames. The repo has no license file: keep this personal.
  $Sheet = Get-Content (Join-Path $Art 'critters.json') -Raw | ConvertFrom-Json
  $atlas = New-Object System.Windows.Media.Imaging.BitmapImage
  $atlas.BeginInit()
  $atlas.UriSource = New-Object System.Uri (Join-Path $Art 'critters.png')
  $atlas.CacheOption = 'OnLoad'
  $atlas.EndInit()
  $atlas.Freeze()
  $FW = [int]$Sheet.frameW; $FH = [int]$Sheet.frameH
  $SheetTicks = @($Sheet.ticks | ForEach-Object { [int]$_ })
  $script:FrameCache = @{}
  $script:Sprites = New-Object System.Collections.ArrayList

  # The looks a chat can get, Claude and Codex taking turns so the first few
  # chats differ the most. Exited and compact rows are left out.
  $Looks = New-Object System.Collections.ArrayList
  $base = @('run', 'think', 'read', 'write', 'bash', 'web', 'plan', 'delegate', 'celebrate', 'hungry', 'wait', 'error', 'idle', 'starting')
  foreach ($p in $base) {
    foreach ($name in @($p, "codex $p")) {
      $row = [array]::IndexOf(@($Sheet.poses), $name)
      if ($row -ge 0) { [void]$Looks.Add($row) }
    }
  }
  $script:CharOf = @{}
  # Antigravity chats get the Antigravity critter (user, 2026-12-09: its logo with Claude-style eyes),
  # drawn by make_agy_critters.py into the same sheet; Claude chats never get these rows.
  $AgyLooks = @(foreach ($p in 'agy run', 'agy think', 'agy celebrate', 'agy wait') { $r = [array]::IndexOf(@($Sheet.poses), $p); if ($r -ge 0) { $r } })
  $AgyIdle = [array]::IndexOf(@($Sheet.poses), 'agy idle')
  $CxLooks = @(foreach ($p in 'cx run', 'cx think', 'cx celebrate', 'cx wait') { $r = [array]::IndexOf(@($Sheet.poses), $p); if ($r -ge 0) { $r } })
  $CxIdle = [array]::IndexOf(@($Sheet.poses), 'cx idle')

  function Get-Frame([int]$row, [bool]$dark, [int]$k) {
    $key = "$row|$dark|$k"
    if (-not $script:FrameCache.ContainsKey($key)) {
      $r = $row + $(if ($dark) { [int]$Sheet.darkRowOffset } else { 0 })
      $rect = New-Object System.Windows.Int32Rect -ArgumentList ($k * $FW), ($r * $FH), $FW, $FH
      $crop = New-Object System.Windows.Media.Imaging.CroppedBitmap -ArgumentList $atlas, $rect
      $crop.Freeze()
      $script:FrameCache[$key] = $crop
    }
    return $script:FrameCache[$key]
  }

  # Every live chat keeps its own look while it lives; no two the same.
  function Set-Characters($list) {
    $live = @($list | ForEach-Object { [string]$_.id })
    foreach ($id in @($script:CharOf.Keys)) { if ($live -notcontains $id) { $script:CharOf.Remove($id) } }
    foreach ($a in @($list | Where-Object { [string]$_.kind -notin 'agy', 'codex' } | Sort-Object { [double]$_.startedAt })) {
      $id = [string]$a.id
      if ($script:CharOf.ContainsKey($id)) { continue }
      $taken = @($script:CharOf.Values)
      $pick = 0
      for ($i = 0; $i -lt $Looks.Count; $i++) {
        if ($taken -notcontains $i) { $pick = $i; break }
      }
      $script:CharOf[$id] = $pick
    }
  }

  # A chat's critter as an image, $px / 5 of the sheet's size (5 = tile
  # size), played by the frame timer below.
  # The sheet row a chat's critter plays: its own look, or the sleeping one. Shared with the phone view.
  function Get-CharRow($a) {
    $id = [string]$a.id
    if ([string]$a.kind -eq 'codex' -and $CxLooks.Count) {
      if ($a._sleeping -and $CxIdle -ge 0) { return $CxIdle }
      return [int]$CxLooks[(Get-Hash $id) % $CxLooks.Count]
    }
    if ([string]$a.kind -eq 'agy' -and $AgyLooks.Count) {
      if ($a._sleeping -and $AgyIdle -ge 0) { return $AgyIdle }
      return [int]$AgyLooks[(Get-Hash $id) % $AgyLooks.Count]
    }
    $i = $(if ($script:CharOf.ContainsKey($id)) { $script:CharOf[$id] } else { (Get-Hash $id) % $Looks.Count })
    if ($a._sleeping) {
      # A chat on the second Claude look ("codex <pose>" rows) sleeps as that critter too (2026-12-15).
      $nm = $(if ([string]@($Sheet.poses)[[int]$Looks[$i]] -like 'codex *') { 'codex idle' } else { 'idle' })
      $zz = [array]::IndexOf(@($Sheet.poses), $nm); if ($zz -lt 0) { $zz = [array]::IndexOf(@($Sheet.poses), 'idle') }
      if ($zz -ge 0) { return $zz }
    }
    return [int]$Looks[$i]
  }
  function New-Character($a, [double]$px, [bool]$dark) {
    $row = Get-CharRow $a
    if ($a._sleeping) { $dark = $false }
    $scale = $px / 5 * 0.9
    $img = New-Object System.Windows.Controls.Image
    $img.Width = [Math]::Round($FW * $scale); $img.Height = [Math]::Round($FH * $scale)
    $img.Stretch = 'Fill'
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [System.Windows.Media.BitmapScalingMode]::NearestNeighbor)
    $img.SnapsToDevicePixels = $true
    $img.Source = Get-Frame $row $dark 0
    $img.Tag = @{ row = $row; dark = $dark; shown = 0; born = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }
    [void]$script:Sprites.Add($img)
    return $img
  }

  # Jump to a chat in the Claude app (user, 2026-12-03: "when clicked it goes
  # straight here to claude"). The app's own session files map the chat's CLI
  # id (the card's id) to its app id; claude://claude.ai/epitaxy/<app id>
  # opens that chat.
  # Every app index the deck searches. Searching only one profile missed the
  # open chats (root cause found 2026-12-07: they live in the Claude-Data index).
  $AppSessionDirs = @(foreach ($g in @((Join-Path $env:LOCALAPPDATA 'Claude-Data\*\claude-code-sessions'), (Join-Path $env:APPDATA 'Claude\claude-code-sessions'),
      (Join-Path $env:USERPROFILE 'DesktopAppCloner\profiles\*\claude-code-sessions'))) {
    Get-ChildItem $g -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName } })
  $script:AppIds = @{}
  $script:AppDirOf = @{}
  function Get-AppSessionId([string]$cliId) {
    if ($script:AppIds.ContainsKey($cliId)) { return $script:AppIds[$cliId] }
    $script:FocusAt = 0; [void](Get-AppFocus)   # fresh: the chat may be new in the index
    $newest = @($script:FocusCache.Values | Where-Object { $_.sid -and ($_.cli -eq $cliId -or $_.cli2 -eq $cliId) } | Sort-Object { $_.mtime } -Descending)[0]
    if (-not $newest) { return $null }
    $script:AppIds[$cliId] = [string]$newest.sid
    $script:AppDirOf[$cliId] = $newest.dir
    return [string]$newest.sid
  }

  # Opens Claude.exe for this account (optionally with a link). Through a hidden
  # console (user, 2026-12-03: a PowerShell window full of Claude.exe cache errors
  # opened on click): Claude.exe writes its log to whatever console it gets.
  function Start-ThisAccountClaude([string]$url, [string]$prof) {
    if (-not $prof) { return $false }
    $exe = $null
    $main = Get-CimInstance Win32_Process -Filter "Name='claude.exe'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -like "*--user-data-dir=*$prof*" -and $_.CommandLine -notlike '*--type=*' } | Select-Object -First 1
    if ($main) { $exe = $main.ExecutablePath }
    if (-not $exe) { $exe = (Get-ChildItem 'C:\Program Files\WindowsApps\Claude_*_x64__*\app\Claude.exe' -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1).FullName }
    if (-not $exe) { return $false }
    $args2 = "--headless `"$exe`" --user-data-dir=`"$prof`""
    if ($url) { $args2 += " $url" }
    Start-Process (Join-Path $env:WINDIR 'System32\conhost.exe') -ArgumentList $args2 -WindowStyle Hidden
    return $true
  }

  function Open-InClaude($a) {
    # A Codex chat: open that exact thread in the Codex app (its own codex://threads/<id> link, 2026-12-11).
    if ([string]$a.kind -eq 'codex') {
      try { Start-Process ('codex://threads/' + [string]$a.id); return $true }
      catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) open codex failed: $_"; Show-Chat "can't open Codex" 'the Codex app did not start'; return $false }
    }
    # An Antigravity chat: bring up Antigravity on that chat's folder (no link opens one conversation).
    if ([string]$a.kind -eq 'agy') {
      $exe = Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'
      if (Test-Path $exe) {
        try {
          $dir = [string]$a.cwd
          if ($dir -and (Test-Path -LiteralPath $dir)) { Start-Process $exe -ArgumentList ('"' + $dir + '"') } else { Start-Process $exe }
          return $true
        } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) open antigravity failed: $_" }
      }
      Show-Chat "can't open Antigravity" 'Antigravity.exe was not found'
      return $false
    }
    $cid = [string]$a.id
    $sid = Get-AppSessionId $cid
    if ($sid -match '^local_[A-Za-z0-9-]{8,80}$') {
      try {
        $url = "claude://claude.ai/epitaxy/$sid"
        $dir = $script:AppDirOf[$cid]
        # The default app (Store install, Claude-Data index) takes a bare link.
        # The cloned profiles need their own Claude.exe, or the link opens the wrong account.
        if (-not $dir -or $dir -like '*\Claude-Data\*') { Start-Process $url; return $true }
        if (Start-ThisAccountClaude $url (Split-Path -Parent $dir)) { return $true }
        Start-Process $url; return $true
      }
      catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) open chat failed: $_" }
    }
    # The app's session index has no record of this chat yet (checked 2026-12-07:
    # none of the deck's open chats were in it). Say so, and give the title to search for.
    Add-Content -Path $Log -Value "$(Get-Date -Format s) no app session for cli id $($a.id) (label: $($a.label))"
    $name = if ($a.label) { [string]$a.label } else { 'this chat' }
    Show-Chat "not in the app's list yet" ("search the app for: " + $name)
    return $false
  }

  # Draw rows of pixels on a canvas, one rectangle per run of the same color.
  function Add-Pixels($canvas, [string[]]$rows, [double]$x, [double]$y, [double]$pw, [double]$ph, [hashtable]$ink) {
    for ($r = 0; $r -lt $rows.Count; $r++) {
      $line = $rows[$r]
      $c = 0
      while ($c -lt $line.Length) {
        $ch = [string]$line[$c]
        $end = $c
        while (($end + 1) -lt $line.Length -and ([string]$line[$end + 1]) -ceq $ch) { $end++ }
        if ($ch -ne '.' -and $ink.ContainsKey($ch)) {
          $px = New-Object System.Windows.Shapes.Rectangle
          $px.Width = ($end - $c + 1) * $pw
          $px.Height = $ph
          $px.Fill = $ink[$ch]
          [System.Windows.Controls.Canvas]::SetLeft($px, $x + $c * $pw)
          [System.Windows.Controls.Canvas]::SetTop($px, $y + $r * $ph)
          [void]$canvas.Children.Add($px)
        }
        $c = $end + 1
      }
    }
  }

  function New-Label([string]$text, [double]$top, [double]$size, $brush, [string]$weight) {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text
    $t.FontSize = $size
    $t.FontWeight = $weight
    $t.Foreground = $brush
    $t.Width = $TW - 16
    $t.TextAlignment = 'Center'
    $t.TextTrimming = 'CharacterEllipsis'
    [System.Windows.Controls.Canvas]::SetLeft($t, 8)
    [System.Windows.Controls.Canvas]::SetTop($t, $top)
    return $t
  }

  [xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Claude Deck" Width="100" Height="100"
        WindowStyle="None" ResizeMode="NoResize" AllowsTransparency="True" Background="Transparent"
        TextOptions.TextFormattingMode="Display"
        Topmost="True" ShowInTaskbar="True" FontFamily="Segoe UI">
  <Window.Resources>
    <Style x:Key="Btn" TargetType="Border">
      <Setter Property="Height" Value="24"/>
      <Setter Property="Padding" Value="11,0"/>
      <Setter Property="CornerRadius" Value="4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Background">
        <Setter.Value><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#262626" Offset="0"/><GradientStop Color="#1A1A1A" Offset="1"/></LinearGradientBrush></Setter.Value>
      </Setter>
      <Setter Property="BorderBrush" Value="#333333"/>
      <Setter Property="RenderTransformOrigin" Value="0.5,0.5"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#262626"/>
          <Setter Property="BorderBrush" Value="#3D3D3D"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="BtnMain" TargetType="Border" BasedOn="{StaticResource Btn}">
      <Setter Property="Background">
        <Setter.Value><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#F5F5F5" Offset="0"/><GradientStop Color="#DCDCDC" Offset="1"/></LinearGradientBrush></Setter.Value>
      </Setter>
      <Setter Property="BorderBrush" Value="#F5F5F5"/>
      <Style.Triggers>
        <Trigger Property="IsMouseOver" Value="True">
          <Setter Property="Background" Value="#FFFFFF"/>
          <Setter Property="BorderBrush" Value="#FFFFFF"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="BtnGhost" TargetType="Border" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderBrush" Value="Transparent"/>
    </Style>
  </Window.Resources>
  <!-- The window is see-through and click-through; only the box and the
       critter bubble are drawn. The box grows from the bubble, down and left. -->
  <Grid>
    <Grid x:Name="Box" Width="44" Height="44" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,10,10,0" ClipToBounds="True">
      <Rectangle x:Name="BoxBg" Fill="#0B0B0B" Stroke="#262626" StrokeThickness="1"/>
      <!-- Slim box (user, 2026-12-14: "pls slimmer", the whole box): 3 px around the tiles, 1 px gaps. -->
      <DockPanel x:Name="Body" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="3,4,3,3" Opacity="0" Visibility="Hidden">
        <DockPanel DockPanel.Dock="Top" Height="36" Margin="1,0,44,4" LastChildFill="False">
          <!-- The button to the full window (user, 2026-12-03: the features
               have to show from here): Home, Agents, the answer cards.
               One button look, with a hover (user, 2026-12-07: "maganda, malinis"). -->
          <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center">
            <Border x:Name="HomeLink" Style="{StaticResource BtnMain}" ToolTip="Home, every agent, and answering the chats that need you">
              <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock x:Name="HomeIcon" Text="&#xE80F;" FontFamily="Segoe MDL2 Assets" Foreground="#111111" FontSize="11" VerticalAlignment="Center" Visibility="Collapsed"/>
                <TextBlock x:Name="HomeText" Text="Open deck" Foreground="#111111" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <!-- The Mic button was removed (user, 2026-12-14: "remove mic"). -->
          </StackPanel>
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="4,0,0,0">
            <TextBlock x:Name="Counts" Foreground="#8D8D8D" FontSize="11" VerticalAlignment="Center"/>
            <Border x:Name="CloseBox" Style="{StaticResource BtnGhost}" Margin="4,0,0,0" Width="22" Padding="0" ToolTip="Close the deck">
              <TextBlock x:Name="CloseButton" Foreground="#9A9A9A" FontSize="14" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,0,0"/>
            </Border>
          </StackPanel>
        </DockPanel>
        <!-- Scrollbar hidden, the wheel still scrolls (user, 2026-12-14: the grip can make the box shorter than its tiles). -->
        <ScrollViewer x:Name="TileScroll" VerticalScrollBarVisibility="Hidden" MaxHeight="700">
          <StackPanel x:Name="Tiles" HorizontalAlignment="Center"/>
        </ScrollViewer>
      </DockPanel>
    </Grid>
    <Grid x:Name="Avatar" Width="44" Height="44" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,10,10,0"
          Cursor="Hand" ToolTip="Click to open or close, drag to move">
      <Border Background="#181818" BorderBrush="#262626" BorderThickness="2"/>
      <Canvas x:Name="AvatarArt" Width="36" Height="20"/>
      <!-- Square badge with how many chats need you; hidden at zero. Top-left, so the red done badge
           (top-right, the user's pick) never covers it (2026-12-14). -->
      <Border x:Name="Badge" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="-8,-8,0,0"
              MinWidth="20" Height="20" Padding="4,0" Background="#FF5A0A" BorderBrush="#0C0C0C" BorderThickness="2"
              Visibility="Collapsed">
        <TextBlock x:Name="BadgeText" Foreground="#0A0A0A" FontWeight="Bold" FontSize="11"
                   HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
    </Grid>
    <!-- Chat bubble: pops out of the critter when a chat finishes. Left of the
         bubble when the deck is folded (tail points at it), under the box when open. -->
    <Grid x:Name="Chat" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,10,58,0"
          Visibility="Collapsed" Opacity="0" Cursor="Hand" ToolTip="Click to open the deck">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <Border Background="#181818" BorderBrush="#363636" BorderThickness="1" Padding="12,8,14,9" MaxWidth="260" MinHeight="44">
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="ChatTitle" Foreground="#EEEEEE" FontSize="12" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="ChatText" Foreground="#8D8D8D" FontSize="11" TextWrapping="Wrap" Margin="0,2,0,0"/>
        </StackPanel>
      </Border>
      <Canvas x:Name="ChatTail" Grid.Column="1" Width="8" Height="12" Margin="-1,0,0,0" VerticalAlignment="Center">
        <Polygon Points="0,0 8,6 0,12" Fill="#181818"/>
        <Polyline Points="0,0 8,6 0,12" Stroke="#363636" StrokeThickness="1"/>
      </Canvas>
    </Grid>
    <!-- Talk panel: type a message, pick the chat that gets it, send. Under the box. -->
    <Border x:Name="Talk" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,10,10,0" Visibility="Collapsed"
            Background="#181818" BorderBrush="#363636" BorderThickness="1" Padding="12,10,12,12">
      <StackPanel>
        <DockPanel Margin="0,0,0,8">
          <TextBlock x:Name="TalkClose" DockPanel.Dock="Right" Foreground="#8D8D8D" FontSize="14" Cursor="Hand" ToolTip="Close (esc)" Margin="10,-2,0,0"/>
          <Border x:Name="TalkDot" Width="8" Height="8" Background="#8D8D8D" Margin="0,0,8,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="TalkState" Foreground="#8D8D8D" FontSize="11" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        </DockPanel>
        <TextBox x:Name="TalkBox" MinHeight="54" MaxHeight="130" TextWrapping="Wrap" AcceptsReturn="False" VerticalScrollBarVisibility="Auto"
                 Background="#0B0B0B" Foreground="#EEEEEE" BorderBrush="#363636" BorderThickness="1" CaretBrush="#EEEEEE"
                 SelectionBrush="#5D5D5D" FontSize="12" Padding="6,5"/>
        <TextBlock Text="SEND TO" Foreground="#5D5D5D" FontSize="9.5" FontWeight="Bold" Margin="0,10,0,6"/>
        <WrapPanel x:Name="TalkChats"/>
        <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
          <Border x:Name="TalkSend" Background="#EEEEEE" Padding="14,5" Cursor="Hand">
            <TextBlock Text="send" Foreground="#121212" FontSize="11" FontWeight="SemiBold"/>
          </Border>
        </StackPanel>
      </StackPanel>
    </Border>
  </Grid>
</Window>
"@

  $window = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
  try { $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri (Join-Path $Art 'logo.ico'))) } catch {}
  $tiles = $window.FindName('Tiles')
  function Set-Press($b, [double]$to, [int]$ms) {
    $ease = New-Object System.Windows.Media.Animation.CubicEase; $ease.EasingMode = 'EaseOut'
    foreach ($dp in [System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty) {
      $an = New-Object System.Windows.Media.Animation.DoubleAnimation $to, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms)))
      $an.EasingFunction = $ease
      $b.RenderTransform.BeginAnimation($dp, $an)
    }
  }
  foreach ($bn in 'HomeLink', 'CloseBox') {
    $b = $window.FindName($bn); if (-not $b) { continue }
    $b.RenderTransform = New-Object System.Windows.Media.ScaleTransform 1, 1
    $b.Add_PreviewMouseLeftButtonDown({ param($s, $e) Set-Press $s 0.95 80 })
    $b.Add_PreviewMouseLeftButtonUp({ param($s, $e) Set-Press $s 1 160 })
    $b.Add_MouseLeave({ param($s, $e) Set-Press $s 1 160 })
  }
  $counts = $window.FindName('Counts')
  $badge = $window.FindName('Badge')
  $badgeText = $window.FindName('BadgeText')
  $close = $window.FindName('CloseButton')
  $close.Text = [string][char]0x00D7
  $window.FindName('CloseBox').Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $window.Close() })
  $window.Add_MouseLeftButtonDown({ try { $window.DragMove() } catch {} })
  $area = [System.Windows.SystemParameters]::WorkArea
  $window.Add_Loaded({
    $window.Left = $area.Right - $window.Width - 8
    $window.Top = $area.Top + 8
  })

  $orangeBrush = Get-Brush $Orange
  $blackBrush = Get-Brush '#0A0A0A'
  # Done tiles are solid green (user, 2026-12-03).
  $greenBrush = Get-Brush '#22C55E'
  $script:Shown = ''
  $script:Sprites = New-Object System.Collections.ArrayList
  $script:DoneSince = @{}

  $script:TileDrag = $null
  [DeckTileDrag]::OnClick = [Action[object]]{ param($t)
    $a = $t.Tag
    if ($a.status -eq 'needs' -and $a.ask -and $a.ask.kind -eq 'question' -and $a.ask.open) { Show-Card ([string]$a.id) } else { Open-ChatTile $a } }
  # Dropped: save the new order (settings.tileOrder) and rebuild; the rebuilt tiles sit where the slid ones are.
  [DeckTileDrag]::OnDrop = [Action[object]]{ param($r)
    try {
      $me = [int]$r[0]; $at = [int]$r[1]
      if ($me -ne $at) {
        $ids = New-Object System.Collections.ArrayList; $zz = New-Object System.Collections.ArrayList
        foreach ($row in $tiles.Children) { foreach ($t in $row.Children) { [void]$ids.Add([string]$t.Tag.id); [void]$zz.Add([bool]$t.Tag._sleeping) } }
        # Awake tiles always sort first, so a drop across the line would only snap back: keep it in its own group.
        $na = @($zz | Where-Object { -not $_ }).Count
        $at = $(if ($zz[$me]) { [Math]::Max($at, $na) } else { [Math]::Min($at, $na - 1) })
        $id = $ids[$me]; $ids.RemoveAt($me); $ids.Insert($at, $id)
        $script:Settings.tileOrder = @($ids); Save-DeckSettings
      }
      Add-Content -Path $Log -Value "$(Get-Date -Format s) $([DeckTileDrag]::Stats)"
      $script:Shown = ''; Update-Deck
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) tile drop failed: $_" } }
  function New-Tile($a) {
    $needs = $a.status -eq 'needs'
    $done = $a.status -eq 'done'
    $idle = $a.status -eq 'idle'
    $line = Get-StatusLine $a
    $verb = Get-ShortVerb ([string]$a.activity)

    $tile = New-Object System.Windows.Controls.Grid
    $tile.Width = $TW; $tile.Height = $TH
    # 4 px gaps (user, 2026-12-07: "magkadikit unti"); a little space at XS too (user, 2026-12-09: "masyadong madikit").
    $tile.Margin = $(if ([double]$script:Settings.deckSize -lt 0.7) { '3' } else { '2' })

    # Fill and the plain border.
    $bg = New-Object System.Windows.Controls.Border
    $bg.BorderThickness = '2'
    $bg.BorderBrush = $(if ($needs) { $orangeBrush } elseif ($done) { $greenBrush } else { Get-Brush $Edge })
    $bg.Background = $(if ($needs) { $orangeBrush } elseif ($done) { $greenBrush } else { Get-Brush $TileBg })
    [void]$tile.Children.Add($bg)

    # Done = green alert: the tile breathes a green glow until you open the chat
    # (user, 2026-12-07; brought back 2026-12-09, eased so it stays smooth).
    if ($done) {
      $glow = New-Object System.Windows.Media.Effects.DropShadowEffect
      $glow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString('#4ADE80'); $glow.ShadowDepth = 0; $glow.BlurRadius = 4; $glow.Opacity = 0.9
      $bg.Effect = $glow
      $pulse = New-Object System.Windows.Media.Animation.DoubleAnimation
      $pulse.From = 4; $pulse.To = 18; $pulse.AutoReverse = $true
      $pulse.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(900))
      $pulse.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
      $pe = New-Object System.Windows.Media.Animation.SineEase; $pe.EasingMode = 'EaseInOut'; $pulse.EasingFunction = $pe
      $glow.BeginAnimation([System.Windows.Media.Effects.DropShadowEffect]::BlurRadiusProperty, $pulse)
    }

    # While the chat is busy one comet with a fading tail runs round the border at an even speed
    # (21st.dev border beam; user, 2026-12-09: smooth).
    if ($a.status -eq 'working') {
      $loop = (($TW - 2) + ($TH - 2)) * 2 / 2   # border length in stroke widths
      $period = 3600
      $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
      $base = ((Get-Hash ([string]$a.id)) % [int]$loop) + (($now % $period) / $period) * $loop
      foreach ($part in @(@(22, 0.15), @(11, 0.4), @(4, 1.0))) {
        $len = $part[0]
        $run = New-Object System.Windows.Shapes.Rectangle
        $run.StrokeThickness = 2
        $run.Stroke = Get-Brush $NameInk
        $run.Opacity = $part[1]
        $run.StrokeDashCap = 'Round'
        $run.StrokeDashArray = [System.Windows.Media.DoubleCollection]::Parse("$len $($loop - $len)")
        if ($len -eq 4) {
          $hg = New-Object System.Windows.Media.Effects.DropShadowEffect
          $hg.Color = [System.Windows.Media.Colors]::White; $hg.ShadowDepth = 0; $hg.BlurRadius = 10
          $run.Effect = $hg
        }
        # Every part's leading end sits on the head's.
        $from = -($base - $len)
        $anim = New-Object System.Windows.Media.Animation.DoubleAnimation
        $anim.From = $from
        $anim.To = $from - $loop
        $anim.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($period))
        $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $run.BeginAnimation([System.Windows.Shapes.Shape]::StrokeDashOffsetProperty, $anim)
        [void]$tile.Children.Add($run)
      }
    }

    $art = New-Object System.Windows.Controls.Canvas
    [System.Windows.Media.RenderOptions]::SetEdgeMode($art, [System.Windows.Media.EdgeMode]::Aliased)
    $art.SnapsToDevicePixels = $true

    # The chat's own character (dark on the orange and green tiles).
    $loud = $needs -or $done
    $ch = New-Character $a 5 $loud
    [System.Windows.Controls.Canvas]::SetLeft($ch, [Math]::Round(($TW - $ch.Width) / 2))
    [System.Windows.Controls.Canvas]::SetTop($ch, 10)
    [void]$art.Children.Add($ch)

    # Name, then the status line.
    $nameInk = Get-Brush $(if ($loud) { '#0A0A0A' } else { $NameInk })
    $lineInk = $(if ($loud) { $blackBrush } else { Get-Brush $Gray })
    [void]$art.Children.Add((New-Label (Get-Cut ([string]$a.label) 16) 70 12 $nameInk 'SemiBold'))
    [void]$art.Children.Add((New-Label $line 88 10 $lineInk $(if ($loud) { 'SemiBold' } else { 'Normal' })))
    [void]$tile.Children.Add($art)
    if ($a._sleeping) { $tile.Opacity = 0.85 }

    # The x (not on a tile that needs you): remove this chat from the deck.
    if (-not $needs) {
      $x = New-Object System.Windows.Controls.TextBlock
      $x.Text = 'x'; $x.FontSize = 12; $x.FontWeight = 'Bold'; $x.Width = 18; $x.Height = 18; $x.TextAlignment = 'Center'
      $x.Foreground = $(if ($done) { $blackBrush } else { Get-Brush $Gray })
      $x.Background = [System.Windows.Media.Brushes]::Transparent
      $x.HorizontalAlignment = 'Right'; $x.VerticalAlignment = 'Top'; $x.Margin = '0,2,3,0'
      $x.Cursor = 'Hand'; $x.ToolTip = 'Remove from the deck'; $x.Tag = 'deck-x'
      [void]$tile.Children.Add($x)
    }

    # Every tile is a click. An open question opens its answer card; anything
    # else jumps to the chat in Claude (a done chat is marked checked too).
    # The preview press keeps the window's drag from taking the click.
    $tile.Cursor = 'Hand'
    $tile.Tag = $a
    if ($needs -and $a.ask -and $a.ask.kind -eq 'question' -and $a.ask.open) {
      $tile.ToolTip = 'Answer it. Drag to move'
    } else {
      $tile.ToolTip = 'Open this chat in Claude. Drag to move'
      # Right-click a chat to reply to it (2026-12-03: user, "make me able to reply when i right click").
      $tile.Add_PreviewMouseRightButtonUp({ param($s, $e) $e.Handled = $true; Open-ReplyTo $s.Tag })
    }
    # The x removes the chat; any other press is the drag-or-click of DeckTileDrag (user, 2026-12-14: drag to move).
    $tile.Add_PreviewMouseLeftButtonDown({ param($s, $e) if ([string]$e.OriginalSource.Tag -eq 'deck-x') { $e.Handled = $true; Remove-FromDeck $s.Tag } })
    [DeckTileDrag]::Attach($tile, $tiles)
    return $tile
  }

  # The chat's last message to you, read from its transcript (the chat pane's last
  # assistant text). Reads only the file's tail, cached by the file's write time.
  # Transcripts live in the CLI's projects folder (found 2026-12-07: the open chats
  # are in ~\.claude\projects, not in the b68 profile this used to search).
  $ProjRoots = @(@(Join-Path $env:USERPROFILE '.claude\projects') +
    @(Get-ChildItem (Join-Path $env:USERPROFILE 'DesktopAppCloner\config\*\projects') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }))
  $script:SaidCache = @{}
  function Get-LastSaid([string]$cli) {
    try {
      $f = $null
      foreach ($root in $ProjRoots) {
        if (-not (Test-Path $root)) { continue }
        $f = Get-ChildItem $root -Recurse -Depth 2 -Filter "$cli.jsonl" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { break }
      }
      if (-not $f) { return '' }
      $c = $script:SaidCache[$cli]
      if ($c -and $c.mtime -eq $f.LastWriteTimeUtc.Ticks) { return $c.text }
      $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
      try {
        $start = [Math]::Max(0, $fs.Length - 400000)
        [void]$fs.Seek($start, 'Begin')
        $sr = New-Object IO.StreamReader($fs)
        $txt = $sr.ReadToEnd()
      } finally { $fs.Close() }
      $lines = $txt -split "`n"
      $said = ''
      for ($i = $lines.Count - 1; $i -ge 0 -and -not $said; $i--) {
        $ln = $lines[$i].Trim(); if (-not $ln.StartsWith('{"parentUuid"') -and -not $ln.StartsWith('{"type"')) { continue }
        if ($ln -notmatch '"type":"assistant"') { continue }
        try { $j = $ln | ConvertFrom-Json } catch { continue }
        if ($j.type -ne 'assistant') { continue }
        $parts = @($j.message.content | Where-Object { $_.type -eq 'text' } | ForEach-Object { [string]$_.text })
        if ($parts.Count) { $said = (($parts -join ' ') -replace '\s+', ' ').Trim() }
      }
      $script:SaidCache[$cli] = @{ mtime = $f.LastWriteTimeUtc.Ticks; text = $said }
      return $said
    } catch { return '' }
  }

  # Right-click a tile: the talk panel opens with that chat already picked, and its last message shown.
  function Open-ReplyTo($a) {
    $script:TalkTo = [string]$a.id
    Show-Talk
    $said = Get-LastSaid ([string]$a.id)
    if ($said) { Set-TalkState ('last: ' + (Get-Cut $said 220)) $Orange } else { Set-TalkState 'no message from this chat yet' $Gray }
    try { [void]$talkBox.Focus() } catch {}
  }

  function Open-ChatTile($a) {
    # Only mark it seen when the chat really opened; a failed jump used to clear the green anyway.
    if ((Open-InClaude $a) -and $a.status -eq 'done') { Set-Checked $a; $script:Shown = ''; Update-Deck }
  }

  function New-EmptyTile {
    $b = New-Object System.Windows.Controls.Border
    $b.Width = $TW; $b.Height = $TH
    $b.Margin = $(if ([double]$script:Settings.deckSize -lt 0.7) { '3' } else { '2' })
    $b.Background = Get-Brush '#0F0F0F'
    $b.BorderBrush = Get-Brush '#1C1C1C'
    $b.BorderThickness = '1'
    return $b
  }

  # What the deck shows, for the phone page to draw the same tiles (user,
  # 2026-12-03: "dapat ganto rin lalabas kung coconnect sa phone"): name,
  # status line, and which sheet row each chat's critter is.
  function Write-PhoneView($list) {
    try {
      $rows = @($list | ForEach-Object {
        [ordered]@{ id = [string]$_.id; label = [string]$_.label; line = (Get-StatusLine $_); status = [string]$_.status; sleeping = [bool]$_._sleeping; row = (Get-CharRow $_); kind = $(if ($_.kind) { [string]$_.kind } else { 'claude' }) }
      })
      $json = ConvertTo-Json -InputObject @{ at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); chats = $rows } -Depth 4 -Compress
      $tmp = Join-Path $Here 'phone-view.json.tmp'
      [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
      Move-Item -Force $tmp (Join-Path $Here 'phone-view.json')
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) phone view failed: $_" }
  }

  function Update-Deck {
    $list = @(Get-Agents)
    # 'v:' prefix so an empty deck's signature never equals the '' that forces a rebuild
    # (before, an empty deck rebuilt and rewrote phone-view.json every 2 s).
    $sig = 'v:' + (($list | ForEach-Object { "$($_.id)|$($_.label)|$($_.status)|$($_._sleeping)|$($_.activity)|$($_.contextPct)|$($_.hue)|$($_.ask.id)|$($_.ask.open)" }) -join ';')
    if ($sig -eq $script:Shown -or [DeckTileDrag]::Active -or [DeckTileDrag]::Gliding) { return }
    $script:Shown = $sig

    # When each chat finished, as this deck first saw it: it celebrates for
    # 6 s (agents-deck's critterCelebration), then goes hungry.
    $nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    # Chats that just finished get a chat bubble (not the ones already done at start).
    $fresh = @()
    foreach ($a in $list) {
      $id = [string]$a.id
      if ($a.status -eq 'done') {
        if (-not $script:DoneSince.ContainsKey($id)) {
          $script:DoneSince[$id] = $nowMs
          if ($script:Booted) { $fresh += $a }
        }
      }
      elseif ($script:DoneSince.ContainsKey($id)) { $script:DoneSince.Remove($id) }
    }
    $script:Sprites.Clear()

    $n ={ param($s) @($list | Where-Object { $_.status -eq $s }).Count }
    # Only what is there: "1 needs you, 2 done".
    $parts = @()
    foreach ($s in @(@('needs', 'needs you'), @('working', 'working'), @('done', 'done'))) {
      $k = & $n $s[0]
      if ($k -gt 0) { $parts += "$k $($s[1])" }
    }
    $counts.Text = $(if ($parts.Count) { $parts -join " $Dot " } else { 'all idle' })
    $needN = & $n 'needs'
    $badge.Visibility = 'Collapsed'   # replaced by the orange pixel pill (2026-12-14)
    if ($script:NeedPill) {
      $nt = $script:NeedPill.Tag
      Set-PillText $nt $(if ($needN -gt 99) { '99+' } else { [string]$needN })
      $script:NeedPill.Visibility = $(if ($needN -gt 0) { 'Visible' } else { 'Collapsed' })
      if ($needN -gt $nt.n) { Start-BellPop $script:NeedPill }
      $nt.n = $needN
    }
    Set-Characters $list
    Write-PhoneView $list
    # Balanced rows of up to 4 (user, 2026-12-09: "pantay-pantay", no empty slots): 5 chats are
    # 3 + 2, 7 are 4 + 3. Every row starts at the same left edge, so the tiles line up in columns
    # (user, 2026-12-09: a short last row must not sit in the middle).
    $tiles.Children.Clear()
    $cols = [Math]::Max(1, [Math]::Ceiling($list.Count / [Math]::Max(1, [Math]::Ceiling($list.Count / 4))))
    # The user's own tile order (dragged) and box size (the corner grip): settings tileOrder, deckCols, deckRows.
    if ([int]$script:Settings.deckCols -gt 0) { $cols = [Math]::Max(1, [Math]::Min([int]$script:Settings.deckCols, $list.Count)) }
    $ord = @($script:Settings.tileOrder | ForEach-Object { [string]$_ })
    # Awake chats always come first, sleeping ones last (user, 2026-12-14); the dragged order holds inside each group.
    $tl = @(for ($i = 0; $i -lt $list.Count; $i++) { $k = [array]::IndexOf($ord, [string]$list[$i].id); [pscustomobject]@{ a = $list[$i]; k = $(if ($list[$i]._sleeping) { 1000000 } else { 0 }) + $(if ($k -lt 0) { 100000 + $i } else { $k }) } }) | Sort-Object k | ForEach-Object { $_.a }
    $tl = @($tl)
    $script:TileCount = $tl.Count; $script:CurCols = $cols
    $allRows = [Math]::Max(1, [Math]::Ceiling($tl.Count / $cols))
    # Every chat always shows (user, 2026-12-14: chat panes must not disappear when stretched): rows follow the columns.
    $script:CurRows = $allRows
    $tm = $(if ([double]$script:Settings.deckSize -lt 0.7) { 2 } else { 1 })
    if ($tileScroll) { $tileScroll.MaxHeight = [double]::PositiveInfinity }
    $rowPanel = $null
    for ($i = 0; $i -lt $tl.Count; $i++) {
      if ($i % $cols -eq 0) {
        $rowPanel = New-Object System.Windows.Controls.StackPanel
        $rowPanel.Orientation = 'Horizontal'; $rowPanel.HorizontalAlignment = 'Left'
        [void]$tiles.Children.Add($rowPanel)
      }
      [void]$rowPanel.Children.Add((New-Tile $tl[$i]))
    }
    if ($hw) { Update-Home $list }
    if ($script:Docked) { Update-Dock $list }
    if ($script:EdgeSide) { Update-Edge $list }

    # A new row of tiles: the open box springs to its new size.
    if ($body) {
      $oldW = $script:BoxW; $oldH = $script:BoxH
      Set-DeckSize
      if ($script:Open -and ($oldW -ne $script:BoxW -or $oldH -ne $script:BoxH)) { Start-BoxResize $script:BoxW $script:BoxH }
    }

    if ($script:TalkShown) { Set-TalkPlace; Update-TalkChats }

    # A ping when a chat newly needs you or finishes (General > Sound).
    $needNow = @($list | Where-Object { $_.status -eq 'needs' } | ForEach-Object { [string]$_.id })
    $newNeed = @($needNow | Where-Object { $script:NeedIds -notcontains $_ })
    $script:NeedIds = $needNow
    if ($script:Booted) {
      if ($newNeed.Count -gt 0) {
        $nl = @($list | Where-Object { [string]$_.id -eq [string]$newNeed[0] })[0]
        Invoke-DeckAlert 'needs' ([string]$nl.label)
      }
      elseif ($fresh.Count -gt 0) { Invoke-DeckAlert 'done' ([string]$fresh[0].label) }
    }
    # Bell = the finished chats the deck still shows as done, i.e. not opened yet (user, 2026-12-14:
    # gone once all are opened). Outside the Booted check so the first pass after a restart counts too.
    $bc = @($list | Where-Object { $_.status -eq 'done' }).Count
    $tf = Join-Path $Here 'bell-test.txt'; if (Test-Path $tf) { $bc = [int](Get-Content $tf -Raw) }  # test: force a count
    $script:BellCount = $bc; if ($script:Bell) { Update-Bell }

    # The bubble (General > Chat bubble); not over the talk panel.
    if ($script:Settings.bubble -and -not $script:TalkShown) {
      if ($fresh.Count -eq 1) { Show-Chat "$(Get-Cut ([string]$fresh[0].label) 30) is done" 'feed me, bro. click to see it' }
      elseif ($fresh.Count -gt 1) { Show-Chat "$($fresh.Count) chats are done" ((@($fresh) | ForEach-Object { Get-Cut ([string]$_.label) 18 }) -join ', ') }
    }
    $script:Booted = $true
  }

  # The morph. The box springs between the bubble (48 x 48, round) and the
  # full deck; the tiles fade in 180 ms after it starts, and on close they
  # fade out first (120 ms), then the box shrinks back into the bubble.
  $box = $window.FindName('Box')
  $boxBg = $window.FindName('BoxBg')
  $body = $window.FindName('Body')
  $avatar = $window.FindName('Avatar')
  $avatarArt = $window.FindName('AvatarArt')
  [System.Windows.Media.RenderOptions]::SetEdgeMode($avatarArt, [System.Windows.Media.EdgeMode]::Aliased)
  # The logo is the "hungry" critter the user picked (2026-12-09), animated on screen from the
  # sheet; logo.ico (the taskbar) is its first frame and stays still.
  $script:LogoRow = [array]::IndexOf(@($Sheet.poses), 'hungry'); if ($script:LogoRow -lt 0) { $script:LogoRow = 0 }
  $script:BubbleImg = $null
  try {
    $bubbleImg = New-Object System.Windows.Controls.Image
    $bubbleImg.Source = Get-Frame $script:LogoRow $false 0; $bubbleImg.Width = 42; $bubbleImg.Height = 42; $bubbleImg.Stretch = 'Uniform'
    $bubbleImg.Tag = @{ shown = 0 }
    $script:BubbleImg = $bubbleImg
    [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($bubbleImg, [System.Windows.Media.BitmapScalingMode]::NearestNeighbor)
    [System.Windows.Controls.Canvas]::SetLeft($bubbleImg, 4); [System.Windows.Controls.Canvas]::SetTop($bubbleImg, 4)
    [void]$avatarArt.Children.Clear()
    $bubbleImg.HorizontalAlignment = 'Center'; $bubbleImg.VerticalAlignment = 'Center'; $bubbleImg.Margin = '0'
    [void]$avatar.Children.Insert(1, $bubbleImg)
    # The bubble's dark square and its edge go too, so only the logo shows (user: remove black background).
    $bubbleBg = $avatar.Children[0]; $bubbleBg.Visibility = 'Collapsed'
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) bubble logo failed: $_" }
  # Done badge (user, 2026-12-14): a red pixel count of finished chats on the logo; it stays until they are opened
  # or the badge is clicked. (The bell picture above it was dropped, so bell.png is no longer needed.)
  $script:BellCount = 0; $script:BellHop = 0; $script:UpdateDot = $false; $script:BellK = 0; $script:Bell = $null; $script:NeedPill = $null; 
  try {
    $u = 2.0
    $script:BadgeSheet = $null; $script:DigitSheet = $null; $script:PillCache = @{}
    foreach ($nm in 'badge', 'digits') {
      $im = New-Object System.Windows.Media.Imaging.BitmapImage
      $im.BeginInit(); $im.UriSource = New-Object System.Uri (Join-Path $Here "$nm.png"); $im.CacheOption = 'OnLoad'; $im.EndInit(); $im.Freeze()
      if ($nm -eq 'badge') { $script:BadgeSheet = $im } else { $script:DigitSheet = $im }
    }
    # One pixel pill: badge.png pill (rows base..base+2 = 1/2/3 characters) with digits.png on top, drawn at 2x,
    # a springy pop and a small hop. Done = red rows 0-2 at the logo's top-right; needs-you = orange rows 3-5 at
    # its top-left (user, 2026-12-14: the needs badge looks like the done pill, orange, and both show at once).
    function New-PixelPill([string]$side, [int]$base) {
      $g = New-Object System.Windows.Controls.Grid
      $g.HorizontalAlignment = $side; $g.VerticalAlignment = 'Top'; $g.Visibility = 'Collapsed'
      # Not $badge for the box: that name is the old XAML needs-you badge.
      $box = New-Object System.Windows.Controls.Canvas; $box.Height = 9 * $u; $box.HorizontalAlignment = 'Left'
      $img = New-Object System.Windows.Controls.Image; $img.Height = 9 * $u; $img.Stretch = 'Fill'
      $dg = New-Object System.Windows.Controls.Canvas
      [void]$box.Children.Add($img); [void]$box.Children.Add($dg)
      [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($box, [System.Windows.Media.BitmapScalingMode]::NearestNeighbor)
      [void]$g.Children.Add($box)
      $g.Width = 34; $g.Height = 9 * $u; $g.Margin = '0'
      $sc = New-Object System.Windows.Media.ScaleTransform 1, 1; $tr = New-Object System.Windows.Media.TranslateTransform 0, 0
      $gr = New-Object System.Windows.Media.TransformGroup; $gr.Children.Add($sc); $gr.Children.Add($tr)
      $g.RenderTransform = $gr; $g.RenderTransformOrigin = '0.5,0.5'
      $g.Tag = @{ box = $box; pill = $img; digits = $dg; u = $u; base = $base; row = 0; text = ''; n = 0; bc = 0; sc = $sc; tr = $tr; owner = $g }
      [void]$avatar.Children.Add($g)
      return $g
    }
    $bell = New-PixelPill 'Right' 0
    $bell.Cursor = 'Hand'; $bell.ToolTip = 'Tapos na tasks. Click to clear'
    $script:Bell = $bell
    $script:NeedPill = New-PixelPill 'Left' 3
    $script:NeedPill.ToolTip = 'Chats that need you'
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) bell failed: $_" }
  function Start-BellPop($pill = $script:Bell) {  # the badge grows from small with a springy overshoot
    $pop = New-Object System.Windows.Media.Animation.DoubleAnimation 0.3, 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(420)))
    $pe = New-Object System.Windows.Media.Animation.ElasticEase; $pe.Oscillations = 2; $pe.Springiness = 4; $pe.EasingMode = 'EaseOut'; $pop.EasingFunction = $pe
    $sc = $pill.Tag.sc
    $sc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $pop); $sc.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $pop)
  }
  # Nag (user, 2026-12-14: if it is not clicked for a long time it should chat 'hey', with an effect): 3 min after the
  # count last went up, then every 5 min until the badge is cleared, the critter shakes, the badge pops, the done sound
  # plays and the chat bubble says a line.
  $script:NagAt = $null
  $script:AvatarShake = New-Object System.Windows.Media.TranslateTransform 0, 0
  $avatar.RenderTransform = $script:AvatarShake
  function Invoke-BellNag {
    if (-not $script:NagAt -or (Get-Date) -lt $script:NagAt -or -not $script:Bell -or -not $script:Bell.IsVisible -or $script:BellCount -le 0) { return }
    $script:NagAt = (Get-Date).AddMinutes(5)
    $n = $script:BellCount
    $lines = @("$n tapos na, silip ka naman", 'psst... naghihintay sila sayo', 'yoo, tapos na kami dito', 'hello? may tapos na oh', "bro, $n chat ready na", 'yohoo dito ang tingin')
    $shake = New-Object System.Windows.Media.Animation.DoubleAnimation -3, 3, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(60)))
    $shake.AutoReverse = $true; $shake.RepeatBehavior = New-Object System.Windows.Media.Animation.RepeatBehavior 5; $shake.FillBehavior = 'Stop'
    $script:AvatarShake.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $shake)
    Start-BellPop
    Invoke-DeckAlert 'done' 'nag'
    Show-ChatTyping 'hey!' ($lines | Get-Random)
  }
  # The pill's digits (3x5 glyphs at 2x) and width for a count text; row = 1, 2 or 3 characters.
  function Set-PillText($t, [string]$txt) {
    if ($txt -eq $t.text -or -not $script:DigitSheet) { return }
      $t.text = $txt; $t.row = [math]::Min($txt.Length, 3) - 1; $u = $t.u
      $t.digits.Children.Clear()
      for ($i = 0; $i -lt $txt.Length; $i++) {
        $g = '0123456789+'.IndexOf($txt[$i])
        $di = New-Object System.Windows.Controls.Image; $di.Width = 3 * $u; $di.Height = 5 * $u; $di.Stretch = 'Fill'
        $di.Source = New-Object System.Windows.Media.Imaging.CroppedBitmap -ArgumentList $script:DigitSheet, (New-Object System.Windows.Int32Rect -ArgumentList ($g * 4), 0, 3, 5)
        [System.Windows.Controls.Canvas]::SetLeft($di, (3 + $i * 4) * $u); [System.Windows.Controls.Canvas]::SetTop($di, 2 * $u)
        [void]$t.digits.Children.Add($di)
      }
      $t.pill.Width = (4 * $txt.Length + 5) * $u; $t.box.Width = $t.pill.Width
      $t.owner.Width = $t.pill.Width  # aligned to its side, so the pill hugs that corner of the logo
  }
  function Update-Bell {
    if (-not $script:Bell) { return }
    $t = $script:Bell.Tag
    # An available Deck update counts as one more notification (user, 2026-12-14); Update-UpdateUi sets UpdateDot.
    $n = $script:BellCount + $(if ($script:UpdateDot) { 1 } else { 0 })
    $txt = $(if ($n -gt 99) { '99+' } else { [string]$n })
    Set-PillText $t $txt
    $script:Bell.ToolTip = $(if ($script:UpdateDot) { 'Update available + tapos na tasks. Click to clear tasks' } else { 'Tapos na tasks. Click to clear' })
    $script:Bell.Visibility = $(if ($n -gt 0) { 'Visible' } else { 'Collapsed' })
    if ($n -gt $t.n) { Start-BellPop }
    # The nag counts finished chats only; an available update alone never nags.
    if ($script:BellCount -gt [int]$t.bc) { $script:NagAt = (Get-Date).AddMinutes(3) }
    if ($script:BellCount -le 0) { $script:NagAt = $null }
    $t.n = $n; $t.bc = $script:BellCount
  }
  Update-Bell  # the deck's first pass can run before the badge exists
  $script:Spring = New-Object DeckSpring
  $script:Spring.Freeze()
  # The box's dark square only shows while the deck is open or docked (user: no black square behind the logo).
  $boxBg.Opacity = 0
  $script:Open = $false
  $script:BoxW = 44; $script:BoxH = 44
  $script:BodyShift = New-Object System.Windows.Media.TranslateTransform 0, -8
  $body.RenderTransform = $script:BodyShift

  # $onDone must be attached before the animation starts (it runs on a frozen copy).
  function Start-Move($target, $prop, [double]$to, [int]$delayMs, [int]$ms, $ease, [scriptblock]$onDone) {
    $an = New-Object System.Windows.Media.Animation.DoubleAnimation
    $an.To = $to
    $an.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $an.BeginTime = [TimeSpan]::FromMilliseconds($delayMs)
    [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 60)
    if ($ease) { $an.EasingFunction = $ease }
    if ($onDone) { $an.Add_Completed($onDone) }
    $target.BeginAnimation($prop, $an)
  }

  # Square at every size (user, 2026-12-03: "box rin"), like the tiles.
  # Smooth, no bounce (user, 2026-12-03: "smooth animation when opening"):
  # a quintic ease-out at 60 fps, 420 ms; closing eases in, 260 ms.
  $script:EaseOut = New-Object System.Windows.Media.Animation.QuinticEase
  $script:EaseOut.EasingMode = 'EaseOut'; $script:EaseOut.Freeze()
  $script:EaseIn = New-Object System.Windows.Media.Animation.CubicEase
  $script:EaseIn.EasingMode = 'EaseIn'; $script:EaseIn.Freeze()
  $box.ClipToBounds = $false
  $script:BoxClip = New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect 0, 0, 44, 44)
  $box.Clip = $script:BoxClip
  function Start-BoxSpring([double]$w, [double]$h, [int]$delayMs) {
    $closing = $w -le 44
    $ms = $(if ($closing) { 300 } else { 460 })
    $ease = $(if ($closing) { $script:EaseIn } else { $script:EaseOut })
    # Where the clip is now, kept on the box's right edge when the box changes width.
    $cur = $script:BoxClip.Rect
    $oldW = $box.Width
    if (-not $closing) {
      $box.Width = $w; $box.Height = $h
      if ($oldW -gt 0) { $cur = New-Object System.Windows.Rect ($cur.X + $w - $oldW), $cur.Y, $cur.Width, $cur.Height }
    }
    $bw = $box.Width
    $to = $(if ($closing) { New-Object System.Windows.Rect ($bw - 44), 0, 44, 44 } else { New-Object System.Windows.Rect 0, 0, $w, $h })
    $an = New-Object System.Windows.Media.Animation.RectAnimation
    $an.From = $cur; $an.To = $to
    $an.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
    $an.BeginTime = [TimeSpan]::FromMilliseconds($delayMs)
    $an.EasingFunction = $ease
    [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 60)
    $script:BoxClip.BeginAnimation([System.Windows.Media.RectangleGeometry]::RectProperty, $an)
  }

  # The open box changing size (more tiles, the corner grip, Deck size) eases there as a whole (user, 2026-12-14:
  # 'smooth animation ung whole box'): the box's own width and height animate; the clip covers both sizes meanwhile.
  function Start-BoxResize([double]$w, [double]$h, [bool]$spring = $false) {
    $cw = $box.ActualWidth; $ch = $box.ActualHeight
    $script:BoxClip.BeginAnimation([System.Windows.Media.RectangleGeometry]::RectProperty, $null)
    $script:BoxClip.Rect = New-Object System.Windows.Rect 0, 0, ([Math]::Max($cw, $w)), ([Math]::Max($ch, $h))
    foreach ($pr in @(@([System.Windows.FrameworkElement]::WidthProperty, $cw, $w), @([System.Windows.FrameworkElement]::HeightProperty, $ch, $h))) {
      $an = New-Object System.Windows.Media.Animation.DoubleAnimation ([double]$pr[1]), ([double]$pr[2]), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($(if ($spring) { 520 } else { 340 }))))
      $an.EasingFunction = $(if ($spring) { $script:Spring } else { $script:EaseOut }); $an.FillBehavior = 'Stop'
      [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 60)
      if ($pr[0] -eq [System.Windows.FrameworkElement]::HeightProperty) { $an.Add_Completed({ if ($script:Open) { $script:BoxClip.Rect = New-Object System.Windows.Rect 0, 0, $script:BoxW, $script:BoxH } }) }
      $box.SetValue($pr[0], [double]$pr[2])
      $box.BeginAnimation($pr[0], $an)
    }
  }

  # At XS the header shows only icons, so it is no wider than the tiles.
  function Set-HeaderCompact([bool]$on) {
    $v = $(if ($on) { 'Collapsed' } else { 'Visible' }); $iv = $(if ($on) { 'Visible' } else { 'Collapsed' })
    foreach ($n in 'HomeText', 'Counts') { $window.FindName($n).Visibility = $v }
    $window.FindName('HomeIcon').Visibility = $iv
    $window.FindName('HomeLink').Padding = $(if ($on) { '7,0' } else { '11,0' })
    $window.FindName('CloseBox').Margin = $(if ($on) { '2,0,0,0' } else { '4,0,0,0' })
  }

  # Deck size (user, 2026-12-03: "make me able to customize its size"):
  # General > Deck size scales the tiles; the header stays readable.
  $tileScroll = $window.FindName('TileScroll')
  $script:TileScale = New-Object System.Windows.Media.ScaleTransform 1, 1
  $tileScroll.LayoutTransform = $script:TileScale
  function Set-DeckScale([double]$k) {
    if ($k -lt 0.5 -or $k -gt 2) { $k = 1 }
    $script:TileScale.ScaleX = $k; $script:TileScale.ScaleY = $k
    Set-HeaderCompact ($k -lt 0.7)
    $tileScroll.MaxHeight = [double]::PositiveInfinity   # every chat shows; no cap that could cut a row off
    if ($tiles.Children.Count -eq 0) { return }
    $script:Shown = ''; Update-Deck
    $oldW = $script:BoxW; $oldH = $script:BoxH
    Set-DeckSize
    if ($script:Open -and ($oldW -ne $script:BoxW -or $oldH -ne $script:BoxH)) { Start-BoxResize $script:BoxW $script:BoxH }
  }

  # The deck's full size from its tiles; the window grows (never shrinks) to
  # hold it plus room for the bounce. Its right edge stays put.
  function Set-DeckSize {
    $body.Width = [double]::NaN; $body.Height = [double]::NaN
    # Finite: with the size scale on the tiles, an infinite measure comes back 0.
    $tileScroll.InvalidateMeasure(); $tiles.InvalidateMeasure(); $body.InvalidateMeasure()
    $body.Measure((New-Object System.Windows.Size 4000, 4000))
    $script:BoxW = [Math]::Ceiling($body.DesiredSize.Width)
    $script:BoxH = [Math]::Ceiling($body.DesiredSize.Height)
    $body.Width = $script:BoxW - $body.Margin.Left - $body.Margin.Right
    $body.Height = $script:BoxH - $body.Margin.Top - $body.Margin.Bottom
    $needW = [Math]::Max($window.Width, $script:BoxW + 40)
    $needH = [Math]::Max($window.Height, $script:BoxH + 40)
    if ($window.IsLoaded) {
      $right = $window.Left + $window.Width
      $window.Width = $needW; $window.Height = $needH
      $window.Left = $right - $needW
    } else { $window.Width = $needW; $window.Height = $needH }
  }

  # Corner grip (user, 2026-12-14: 'pede ko mastretch in and out'): drag the box's bottom-left corner; it snaps to
  # whole columns and rows of tiles (settings deckCols, deckRows) and the box eases there. Double-click: back to auto.
  $grip = New-Object System.Windows.Controls.Canvas
  $grip.Width = 14; $grip.Height = 14; $grip.HorizontalAlignment = 'Left'; $grip.VerticalAlignment = 'Bottom'
  $grip.Background = [System.Windows.Media.Brushes]::Transparent; $grip.Cursor = 'SizeNESW'; $grip.ToolTip = 'Drag to stretch the deck. Double-click: auto size'
  foreach ($xy in @(@(3, 9), @(3, 5), @(7, 9), @(3, 1), @(7, 5), @(11, 9))) {
    $px = New-Object System.Windows.Shapes.Rectangle; $px.Width = 2; $px.Height = 2; $px.Fill = Get-Brush '#5A5A5A'
    [System.Windows.Controls.Canvas]::SetLeft($px, $xy[0]); [System.Windows.Controls.Canvas]::SetTop($px, $xy[1]); [void]$grip.Children.Add($px)
  }
  foreach ($pn in 'Opacity', 'Visibility') {
    $bd = New-Object System.Windows.Data.Binding $pn; $bd.Source = $body
    [void]$grip.SetBinding($(if ($pn -eq 'Opacity') { [System.Windows.UIElement]::OpacityProperty } else { [System.Windows.UIElement]::VisibilityProperty }), $bd)
  }
  [void]$box.Children.Add($grip)
  $grip.Add_PreviewMouseLeftButtonDown({ param($s, $e)
      if ($e.ClickCount -ge 2) { $e.Handled = $true; $script:Settings.deckCols = 0; $script:Settings.deckRows = 0; Save-DeckSettings; $script:Shown = ''; Update-Deck; Start-BoxResize $script:BoxW $script:BoxH } })
  # Tell the grip the tile grid (padding, one column/row, how many tiles) and make room for the biggest box first,
  # so the window never resizes mid-drag.
  [DeckGripDrag]::OnStart = [Action[object]]{ param($x)
    $tm = $(if ([double]$script:Settings.deckSize -lt 0.7) { 2 } else { 1 }); $k = $script:TileScale.ScaleX
    $cw = ($TW + 2 * $tm) * $k; $rh = ($TH + 2 * $tm) * $k; $n = [Math]::Max(1, $script:TileCount)
    [DeckGripDrag]::CW = $cw; [DeckGripDrag]::RH = $rh; [DeckGripDrag]::Count = $n; [DeckGripDrag]::MaxCols = [Math]::Min(8, $n)
    [DeckGripDrag]::PadW = $script:BoxW - $script:CurCols * $cw; [DeckGripDrag]::PadH = $script:BoxH - $script:CurRows * $rh
    Set-WindowAtLeast ([DeckGripDrag]::PadW + [Math]::Min(8, $n) * $cw + 70) ([DeckGripDrag]::PadH + $n * $rh + 70) }
  # Let go: the nearest whole columns and rows that the tiles can fill; the box springs there from where it was let go.
  [DeckGripDrag]::OnEnd = [Action[object]]{ param($d)
    try {
      # Only a click (no drag): keep the saved layout, just undo the window growth from OnStart.
      if ([double]$d[2] -eq 0) { $script:Shown = ''; Update-Deck; return }
      $c = [int][Math]::Max(1, [Math]::Min([DeckGripDrag]::MaxCols, [Math]::Round(([double]$d[0] - [DeckGripDrag]::PadW) / [DeckGripDrag]::CW)))
      $script:Settings.deckCols = $c; $script:Settings.deckRows = 0; Save-DeckSettings   # rows always follow the chat count
      $script:Shown = ''; Update-Deck
      Start-BoxResize $script:BoxW $script:BoxH $true
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) grip failed: $_" } }
  [DeckGripDrag]::Attach($grip, $box, $script:BoxClip)

  function Open-Deck {
    if ($script:Docked -or $script:EdgeSide) { return }
    Hide-Chat
    $script:Open = $true
    Start-Move $boxBg ([System.Windows.UIElement]::OpacityProperty) 1 0 1 $null
    $body.Visibility = 'Visible'
    Start-BoxSpring $script:BoxW $script:BoxH 0
    # The tiles fade in and settle down a few pixels while the box grows.
    Start-Move $body ([System.Windows.UIElement]::OpacityProperty) 1 120 300 $script:EaseOut
    Start-Move $script:BodyShift ([System.Windows.Media.TranslateTransform]::YProperty) 0 120 340 $script:EaseOut
  }

  function Close-Deck {
    Hide-Chat
    if ($script:TalkShown) { Hide-Talk }
    $script:Open = $false
    Start-Move $body ([System.Windows.UIElement]::OpacityProperty) 0 0 120 $script:EaseIn { if (-not $script:Open) { $body.Visibility = 'Hidden' } }
    Start-Move $script:BodyShift ([System.Windows.Media.TranslateTransform]::YProperty) -8 0 120 $script:EaseIn
    Start-BoxSpring 44 44 90
    if (-not $script:Docked -and -not $script:EdgeSide) { Start-Move $boxBg ([System.Windows.UIElement]::OpacityProperty) 0 150 120 $script:EaseIn }
  }

  # Click the critter to open or close; drag it to move the deck. The drag is
  # our own (DeckEdge.ps1), so edges can pull it in like a magnet; dropped on
  # the taskbar it docks there, near an edge it sticks as the edge pill.
  $avatar.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true
      if ($script:Bell -and $script:Bell.IsVisible -and $script:Bell.IsMouseOver) { foreach ($d in @(Get-Agents | Where-Object { $_.status -eq 'done' })) { Set-Checked $d }; $script:BellCount = 0; Update-Bell; if ($script:UpdateDot) { try { Show-Chat 'update available' 'Click the version in the sidebar to update.' } catch {} }; $script:Shown = ''; Update-Deck; return }
      Start-BubblePress $e })
  $avatar.Add_MouseMove({ param($s, $e) Move-Bubble $e })
  $avatar.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; End-Bubble })

  # Right-click the bubble, or click "claude deck" in the open deck, for the
  # full window (Home, Agents, About, answer cards). It lives in DeckHome.ps1.
  . (Join-Path $Here 'DeckHome.ps1')
  # The talk panel, settings, the phone page, General and Troubleshoot.
  $script:TalkShown = $false
  $script:NeedIds = @()
  . (Join-Path $Here 'DeckTalk.ps1')
  Set-DeckScale ([double]$script:Settings.deckSize)
  # Taskbar mode: the row of critters on the taskbar (DeckDock.ps1).
  . (Join-Path $Here 'DeckDock.ps1')
  # Edge dock: the black pill on the left, right or bottom edge (DeckEdge.ps1).
  . (Join-Path $Here 'DeckEdge.ps1')
  # Updates: checks the GitHub repo, one click pulls and restarts (DeckUpdate.ps1 + deck_update.py).
  . (Join-Path $Here 'DeckUpdate.ps1')
  # Project resume cards on Home (DeckResume.ps1).
  . (Join-Path $Here 'DeckResume.ps1')
  # Caption template library page (DeckTemplates.ps1).
  . (Join-Path $Here 'DeckTemplates.ps1')
  # Collapsible sidebar rail with the smooth width animation (DeckSide.ps1).
  . (Join-Path $Here 'DeckSide.ps1')
  # Stats card flyout, like Claudoscope's widget (DeckStats.ps1).
  . (Join-Path $Here 'DeckStats.ps1')
  $window.Add_Loaded({
    if ($script:Settings.edge -in @('left', 'right', 'top', 'bottom')) { Dock-Edge ([string]$script:Settings.edge) ([double]$script:Settings.edgePos) }
    elseif ($script:Settings.docked) { Dock-Deck ([double]$script:Settings.dockX) }
  })
  $avatar.Add_MouseRightButtonUp({ Show-StatsFromRightClick $avatar 'Left' })
  $window.FindName('HomeLink').Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Show-Home })
  $avatar.ToolTip = 'Click to open or close, right-click for stats and the full deck, drag to move'

  # The chat bubble (user, 2026-12-03: "make a chat bubble that chats me if
  # done"). It springs out of the critter, stays 8 s, a click opens the deck.
  $script:Booted = $false
  $script:ChatShown = $false
  $chatBox = $window.FindName('Chat')
  $chatTitle = $window.FindName('ChatTitle')
  $chatText = $window.FindName('ChatText')
  $chatTail = $window.FindName('ChatTail')
  $chatScale = New-Object System.Windows.Media.ScaleTransform 1, 1
  $chatBox.RenderTransform = $chatScale
  $chatBox.RenderTransformOrigin = '1,0.5'
  $chatTimer = New-Object System.Windows.Threading.DispatcherTimer
  $chatTimer.Interval = [TimeSpan]::FromSeconds(8)
  $chatTimer.Add_Tick({ Hide-Chat })
  $chatBox.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Hide-Chat; Show-Home })

  # The window is see-through, so it can grow to hold the bubble; its right edge stays.
  function Set-WindowAtLeast([double]$w, [double]$h) {
    $needW = [Math]::Max($window.Width, $w)
    $needH = [Math]::Max($window.Height, $h)
    if ($needW -eq $window.Width -and $needH -eq $window.Height) { return }
    $right = $window.Left + $window.Width
    $window.Width = $needW; $window.Height = $needH
    $window.Left = $right - $needW
  }

  function Show-Chat([string]$title, [string]$text) {
    $chatTitle.Text = $title
    $chatText.Text = $text
    if ($script:Open) {
      $chatBox.Margin = "0,$($script:BoxH + 18),10,0"
      $chatTail.Visibility = 'Collapsed'
      Set-WindowAtLeast ($script:BoxW + 40) ($script:BoxH + 110)
    } else {
      $chatBox.Margin = '0,10,58,0'
      $chatTail.Visibility = 'Visible'
      Set-WindowAtLeast 350 110
    }
    $script:ChatShown = $true
    $chatBox.Visibility = 'Visible'
    foreach ($p in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
      $chatScale.BeginAnimation($p, $null)
      $chatScale.SetValue($p, [double]0.6)
      Start-Move $chatScale $p 1 0 500 $script:Spring
    }
    Start-Move $chatBox ([System.Windows.UIElement]::OpacityProperty) 1 0 160 $null
    $chatTimer.Stop(); $chatTimer.Start()
  }

  # The nag types first (user, 2026-12-14: make the chat noticeable, typing dots): ".", "..", "..." for about
  # 1.2 s, then the line, so it reads like the critter is chatting with you.
  $script:TypingTimer = New-Object System.Windows.Threading.DispatcherTimer
  $script:TypingTimer.Interval = [TimeSpan]::FromMilliseconds(400)
  $script:TypingTimer.Add_Tick({
    $tt = $script:TypingTimer.Tag; $tt.n++
    if ($tt.n -ge 3 -or -not $script:ChatShown) { $script:TypingTimer.Stop(); if ($script:ChatShown) { $chatText.Text = $tt.text; $chatTimer.Stop(); $chatTimer.Start() }; return }
    $chatText.Text = '.' * (($tt.n % 3) + 1)
  })
  function Show-ChatTyping([string]$title, [string]$text) {
    Show-Chat $title '.'
    $script:TypingTimer.Stop(); $script:TypingTimer.Tag = @{ n = 0; text = $text }; $script:TypingTimer.Start()
  }

  function Hide-Chat {
    $script:TypingTimer.Stop()
    $chatTimer.Stop()
    if (-not $script:ChatShown) { return }
    $script:ChatShown = $false
    Start-Move $chatBox ([System.Windows.UIElement]::OpacityProperty) 0 0 150 $null { if (-not $script:ChatShown) { $chatBox.Visibility = 'Collapsed' } }
  }

  $timer = New-Object System.Windows.Threading.DispatcherTimer
  $timer.Interval = [TimeSpan]::FromSeconds(2)
  $timer.Add_Tick({ if ([DeckTileDrag]::Active -or [DeckTileDrag]::Gliding -or [DeckGripDrag]::Active) { return }; try { Update-Deck; Invoke-BellNag; Update-Ages; Update-Pages } catch { $script:Shown = ''; Add-Content -Path $Log -Value "$(Get-Date -Format s) refresh failed: $_" } })
  $timer.Start()
  Update-Deck

  # On start the bubble shows first, then morphs into the deck.
  $kick = New-Object System.Windows.Threading.DispatcherTimer
  $kick.Interval = [TimeSpan]::FromMilliseconds(600)
  $script:Kicks = 0
  $kick.Add_Tick({
    $script:Kicks++
    if ($script:Open) { Close-Deck } else { Open-Deck }
    $kick.Interval = [TimeSpan]::FromMilliseconds(1500)
    if (-not $Demo -or $script:Kicks -ge 3) { $kick.Stop() }
  })
  $kick.Start()

  # Play the critters: every 50 ms each one shows the sheet's frame for this
  # moment of a 25-tick (1.25 s) loop, the timeline the sheet was drawn on.
  # Only while the deck or the full window is open. Critters of tiles that
  # were rebuilt away get dropped.
  $script:Tick = 0
  $frames = New-Object System.Windows.Threading.DispatcherTimer
  $frames.Interval = [TimeSpan]::FromMilliseconds([int]$Sheet.tickMs)
  $frames.Add_Tick({
    try {
      if ([DeckTileDrag]::Active) { return }  # a tile is being dragged: give it every frame
      $script:Tick = ($script:Tick + 1) % 25
      $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
      for ($n = $script:Sprites.Count - 1; $n -ge 0; $n--) {
        $img = $script:Sprites[$n]
        if (-not $img.IsLoaded -and ($now - $img.Tag.born) -gt 3000) { $script:Sprites.RemoveAt($n) }
      }
      $k = 0
      for ($i = $SheetTicks.Count - 1; $i -ge 0; $i--) { if ($SheetTicks[$i] -le $script:Tick) { $k = $i; break } }
      # The logo bubble plays whenever it is on screen.
      # Both pills cycle their colours (done: red, pink, orange; needs-you: red-orange to amber) and hop now and then.
      $pills = @(@($script:Bell, $script:NeedPill) | Where-Object { $_ -and $_.IsVisible })
      if ($pills.Count -and $script:BadgeSheet) {
        $script:BellK = ($script:BellK + 1) % 24
        $hopNow = ($script:BellK -eq 0 -and (++$script:BellHop % 3) -eq 0)   # about every 3.6 s
        foreach ($pl in $pills) {
          $bt = $pl.Tag; $r = $bt.base + $bt.row; $ck = "$r|$script:BellK"
          if (-not $script:PillCache.ContainsKey($ck)) { $pc = New-Object System.Windows.Media.Imaging.CroppedBitmap -ArgumentList $script:BadgeSheet, (New-Object System.Windows.Int32Rect -ArgumentList ($script:BellK * 17), ($r * 9), (4 * $bt.row + 9), 9); $pc.Freeze(); $script:PillCache[$ck] = $pc }
          $bt.pill.Source = $script:PillCache[$ck]
          if ($hopNow) {
            $hop = New-Object System.Windows.Media.Animation.DoubleAnimation 0, (-3 * $bt.u), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(140)))
            $hop.AutoReverse = $true; $he = New-Object System.Windows.Media.Animation.QuadraticEase; $he.EasingMode = 'EaseOut'; $hop.EasingFunction = $he
            $bt.tr.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $hop) } } }
      $bi = $script:BubbleImg
      if ($bi -and $bi.IsVisible -and $bi.Tag.shown -ne $k) { $bi.Source = Get-Frame $script:LogoRow $false $k; $bi.Tag.shown = $k }
      if (-not $script:Open -and -not $script:Docked -and -not $script:EdgeSide -and -not $homeWin.IsVisible) { return }
      foreach ($img in $script:Sprites) {
        $t = $img.Tag
        if ($t.shown -ne $k) { $img.Source = Get-Frame $t.row $t.dark $k; $t.shown = $k }
      }
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) frame failed: $_" }
  })
  $frames.Start()

  # Show, not ShowDialog: a modal deck would disable the full window.
  $window.Add_Closed({
    $script:Quitting = $true
    try { Stop-Phone } catch {}
    try { $homeWin.Close() } catch {}
    $window.Dispatcher.InvokeShutdown()
  })
  $window.Show()
  # With ErrorActionPreference Stop, an error in any click/timer handler would end Run() and close the deck: log it instead.
  $window.Dispatcher.Add_UnhandledException({ param($s, $e) Add-Content -Path $Log -Value "$(Get-Date -Format s) handler error: $($e.Exception.Message)"; $e.Handled = $true })
  [System.Windows.Threading.Dispatcher]::Run()
}
catch {
  Add-Content -Path $Log -Value "$(Get-Date -Format s) $($_ | Out-String)"
}
finally {
  if ($script:Mutex) { try { $script:Mutex.ReleaseMutex() } catch {} }
}
