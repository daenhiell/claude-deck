# Edge dock (user, 2026-12-03, from a phone-sidebar picture: "gusto ko ganyan
# exactly, pede sa side at pwede as bottom, make their box circle, magnetic
# feel kapag ididikit"; then "dapat sa taas rin, full green kapag tapos na,
# drag smoothly like liquid"). Drag the bubble near any edge (left, right,
# top, bottom): it is pulled in and snaps into a black pill that flows out
# of that edge on soft S-curves. One circle per chat: its critter, a ring
# filled to its context % in its status color (a done chat is a full green
# ring), the % under it. A gear circle at the end opens the full deck.
# Dragging is liquid: the pill and the bubble follow the pointer on a spring,
# and pulling the pill off its edge stretches it like goo until it lets go.
# Dot-sourced after DeckDock.ps1. ASCII only.

$EdgeT = 58      # how far the pill reaches in from the edge
$EdgeS = 44      # length of the S-curve where it flows out of the edge
$EdgeRoom = 0    # extra room in the window for the goo to stretch into
$EdgeWT = $EdgeT + $EdgeRoom
$ItemW = 46; $ItemH = 42
$StepSide = 46; $StepFlat = 46
$Inv = [Globalization.CultureInfo]::InvariantCulture
$script:EdgeSide = ''
$script:EdgeCenter = -1
$script:EdgeLen = 200
$script:EdgeStretch = 0

$edgeWin = New-Object System.Windows.Window
$edgeWin.WindowStyle = 'None'
$edgeWin.AllowsTransparency = $true
$edgeWin.Background = [System.Windows.Media.Brushes]::Transparent
$edgeWin.Topmost = $true
$edgeWin.ShowInTaskbar = $false
$edgeWin.ShowActivated = $false
$edgeWin.ResizeMode = 'NoResize'
$edgeWin.Title = 'Claude Deck edge'
$edgeRoot = New-Object System.Windows.Controls.Canvas
$edgeShape = New-Object System.Windows.Shapes.Path
$edgeShape.Fill = Get-Brush '#000000'
$edgeItems = New-Object System.Windows.Controls.StackPanel
[void]$edgeRoot.Children.Add($edgeShape)
[void]$edgeRoot.Children.Add($edgeItems)
$edgeScale = New-Object System.Windows.Media.ScaleTransform 1, 1
# The whole pill drawn at 80% (user, 2026-12-03: "make the sidebar smaller"), shrinking toward its edge.
$EdgeK = 0.8
$edgeGroup = New-Object System.Windows.Media.TransformGroup
[void]$edgeGroup.Children.Add($edgeScale)
[void]$edgeGroup.Children.Add((New-Object System.Windows.Media.ScaleTransform $EdgeK, $EdgeK))
$edgeRoot.RenderTransform = $edgeGroup
$edgeWin.Content = $edgeRoot
$script:EdgeHwnd = [IntPtr]::Zero
$edgeWin.Add_SourceInitialized({
  $script:EdgeHwnd = (New-Object System.Windows.Interop.WindowInteropHelper $edgeWin).Handle
  [DeckTop]::NoActivate($script:EdgeHwnd)
})
$edgeWin.Add_MouseRightButtonUp({ Show-StatsFromRightClick $edgeWin $(switch ([string]$script:EdgeSide) { 'left' { 'Right' } 'top' { 'Bottom' } 'bottom' { 'Top' } default { 'Left' } }) })

function Test-EdgeAlongY { return $script:EdgeSide -in @('left', 'right') }

# A point given along the edge (u) and in from it (v), in window pixels.
function Get-EdgeXY([double]$u, [double]$v) {
  switch ($script:EdgeSide) {
    'right' { $x = $EdgeWT - $v; $y = $u }
    'left' { $x = $v; $y = $u }
    'top' { $x = $u; $y = $v }
    default { $x = $u; $y = $EdgeWT - $v }
  }
  return [string]::Format($Inv, '{0:0.##},{1:0.##}', $x, $y)
}

# The pill: out of the edge on an S-curve, along, and back in on another.
# $T is its depth (more while it is being pulled off the edge).
function Set-EdgeShape([double]$L, [double]$T) {
  $S = $EdgeS + ($T - $EdgeT) * 0.6
  $p = { param($u, $v) Get-EdgeXY $u $v }
  $d = "M $(& $p (-2) 0) L $(& $p 0 0) " +
    "C $(& $p (0.55 * $S) 0) $(& $p (0.3 * $S) $T) $(& $p $S $T) " +
    "L $(& $p ($L - $S) $T) " +
    "C $(& $p ($L - 0.3 * $S) $T) $(& $p ($L - 0.55 * $S) 0) $(& $p $L 0) " +
    "L $(& $p ($L + 2) 0) Z"
  $edgeShape.Data = [System.Windows.Media.Geometry]::Parse($d)
}

function Get-RingBrush([string]$status) {
  switch ($status) {
    'needs' { return $orangeBrush }
    'done' { return $greenBrush }
    'working' { return (Get-Brush '#EEEEEE') }
  }
  return (Get-Brush '#8D8D8D')
}

# The ring's filled part, clockwise from the top.
function New-RingArc([double]$pct, $brush) {
  $c = 19; $r = 17.5
  if ($pct -ge 99.5) {
    $e = New-Object System.Windows.Shapes.Ellipse
    $e.Width = 2 * $r + 3; $e.Height = 2 * $r + 3
    $e.Stroke = $brush; $e.StrokeThickness = 3
    return $e
  }
  $ang = [Math]::Max(4, $pct / 100 * 360)
  $t = ($ang - 90) * [Math]::PI / 180
  $fig = New-Object System.Windows.Media.PathFigure
  $fig.StartPoint = New-Object System.Windows.Point $c, ($c - $r)
  $seg = New-Object System.Windows.Media.ArcSegment
  $seg.Point = New-Object System.Windows.Point ($c + $r * [Math]::Cos($t)), ($c + $r * [Math]::Sin($t))
  $seg.Size = New-Object System.Windows.Size $r, $r
  $seg.IsLargeArc = $ang -gt 180
  $seg.SweepDirection = 'Clockwise'
  [void]$fig.Segments.Add($seg)
  $geo = New-Object System.Windows.Media.PathGeometry
  [void]$geo.Figures.Add($fig)
  $path = New-Object System.Windows.Shapes.Path
  $path.Data = $geo
  $path.Stroke = $brush; $path.StrokeThickness = 3
  $path.StrokeStartLineCap = 'Round'; $path.StrokeEndLineCap = 'Round'
  return $path
}

function New-EdgeCircle {
  $g = New-Object System.Windows.Controls.Grid
  $g.Width = 38; $g.Height = 38
  $g.HorizontalAlignment = 'Center'; $g.VerticalAlignment = 'Top'
  $g.VerticalAlignment = 'Center'; $g.Margin = '0'
  return $g
}

function New-EdgeLabel([string]$text, [string]$ink) {
  $t = New-Object System.Windows.Controls.TextBlock
  $t.Text = $text
  $t.Foreground = Get-Brush $ink; $t.FontSize = 10
  $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Bottom'; $t.Margin = '0,0,0,1'
  return $t
}

function New-EdgeItem($a) {
  $cell = New-Object System.Windows.Controls.Grid
  $cell.Width = $ItemW; $cell.Height = $ItemH
  $cell.Background = Get-Brush '#01000000'
  $cell.Cursor = 'Hand'
  $cell.Tag = $a
  $ring = New-EdgeCircle
  $done = $a.status -eq 'done'
  if ($done) {
    # A finished chat is a green card like the deck tile (user, 2026-12-03: "dapat ganto sa sidebar").
    $card = New-Object System.Windows.Controls.Border
    $card.Width = 38; $card.Height = 38; $card.CornerRadius = '19'
    $card.Background = $greenBrush
    $card.HorizontalAlignment = 'Center'; $card.VerticalAlignment = 'Center'
    # Alert: a green ripple that keeps going out from a finished chat (user, 2026-12-03: "i want alert green animation").
    $ripple = New-Object System.Windows.Controls.Border
    $ripple.Width = 38; $ripple.Height = 38; $ripple.CornerRadius = '19'
    $ripple.BorderThickness = '2'; $ripple.BorderBrush = $greenBrush
    $ripple.HorizontalAlignment = 'Center'; $ripple.VerticalAlignment = 'Center'
    $ripple.RenderTransformOrigin = '0.5,0.5'
    $rs = New-Object System.Windows.Media.ScaleTransform 1, 1
    $ripple.RenderTransform = $rs
    $rd = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(1100))
    $rep = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $ease = New-Object System.Windows.Media.Animation.CubicEase; $ease.EasingMode = 'EaseOut'
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
      $sa = New-Object System.Windows.Media.Animation.DoubleAnimation 1.0, 1.5, $rd
      $sa.EasingFunction = $ease; $sa.RepeatBehavior = $rep
      $rs.BeginAnimation($prop, $sa)
    }
    $oa = New-Object System.Windows.Media.Animation.DoubleAnimation 0.9, 0.0, $rd
    $oa.EasingFunction = $ease; $oa.RepeatBehavior = $rep
    $ripple.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $oa)
    [void]$cell.Children.Add($ripple)
    [void]$cell.Children.Add($card)
    $ch = New-Character $a 1.5 $true
    $ch.HorizontalAlignment = 'Center'; $ch.VerticalAlignment = 'Center'
    [void]$ring.Children.Add($ch)
  } else {
    $track = New-Object System.Windows.Shapes.Ellipse
    $track.Stroke = Get-Brush '#2E2E2E'; $track.StrokeThickness = 3
    [void]$ring.Children.Add($track)
    $pct = [Math]::Min(100, [Math]::Max(0, [double]$a.contextPct))
    $brush = Get-RingBrush ([string]$a.status)
    $fill = $(if ($pct -gt 0) { $pct } elseif ($a.status -ne 'idle') { 100 } else { 0 })
    if ($fill -gt 0) { [void]$ring.Children.Add((New-RingArc $fill $brush)) }
    $ch = New-Character $a 1.6 $false
    $ch.HorizontalAlignment = 'Center'; $ch.VerticalAlignment = 'Center'
    $ch.Clip = New-Object System.Windows.Media.EllipseGeometry (New-Object System.Windows.Point ($ch.Width / 2), ($ch.Height / 2)), 14, 14
    [void]$ring.Children.Add($ch)
  }  [void]$cell.Children.Add($ring)
  $cell.ToolTip = "$([string]$a.label) $Dot $(Get-StatusLine $a)"
  $cell.Add_PreviewMouseLeftButtonDown({ param($s, $e) Start-EdgePress $s $e })
  return $cell
}

# The deck's own logo at the start of the pill: a handle to grab it by
# (user, 2026-12-03: "ung logo pa rin ng deck lalabas sa sidebar for easy drag").
function New-EdgeHandle {
  $cell = New-Object System.Windows.Controls.Grid
  $cell.Width = $ItemW; $cell.Height = $ItemH
  $cell.Background = Get-Brush '#01000000'
  $cell.Cursor = 'SizeAll'
  $cell.Tag = 'handle'
  $art = New-Object System.Windows.Controls.Canvas
  $art.Width = 36; $art.Height = 20
  $art.HorizontalAlignment = 'Center'; $art.VerticalAlignment = 'Center'
  [System.Windows.Media.RenderOptions]::SetEdgeMode($art, [System.Windows.Media.EdgeMode]::Aliased)
  Add-Pixels $art $Critter 0 0 2 4 @{ O = $orangeBrush }
  [void]$cell.Children.Add($art)
  $cell.ToolTip = 'Drag to move along the edge, pull it away to get the bubble back. Click for the full deck'
  $cell.Add_PreviewMouseLeftButtonDown({ param($s, $e) Start-EdgePress $s $e })
  return $cell
}

function New-EdgeGear {
  $cell = New-Object System.Windows.Controls.Grid
  $cell.Width = $ItemW; $cell.Height = $ItemH
  $cell.Background = Get-Brush '#01000000'
  $cell.Cursor = 'Hand'
  $cell.Tag = 'gear'
  # The deck logo instead of a gear (user, 2026-12-03): click opens the deck, drag moves the pill.
  $g = New-Object System.Windows.Controls.Image
  $g.Source = $bubbleBmp; $g.Width = 28; $g.Height = 28; $g.Stretch = 'Uniform'
  [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($g, 'HighQuality')
  $g.HorizontalAlignment = 'Center'; $g.VerticalAlignment = 'Center'
  [void]$cell.Children.Add($g)  # no ring behind the logo (user, 2026-12-03)
  $cell.ToolTip = 'Open the full deck. Pull the pill off the edge to get the bubble back'
  $cell.Add_PreviewMouseLeftButtonDown({ param($s, $e) Start-EdgePress $s $e })
  return $cell
}

# Rebuild the pill for these chats.
function Update-Edge($list) {
  if (-not $script:EdgeSide) { return }
  $edgeItems.Children.Clear()
  foreach ($a in @($list)) { [void]$edgeItems.Children.Add((New-EdgeItem $a)) }
  [void]$edgeItems.Children.Add((New-EdgeGear))
  $n = $edgeItems.Children.Count
  $alongY = Test-EdgeAlongY
  $step = $(if ($alongY) { $StepSide } else { $StepFlat })
  $lead = $EdgeS - 4
  $script:EdgeLen = 2 * $lead + $n * $step
  if ($alongY) {
    $edgeItems.Orientation = 'Vertical'
    foreach ($c in $edgeItems.Children) { $c.Margin = "0,0,0,$($step - $ItemH)" }
    $edgeWin.Width = $EdgeWT; $edgeWin.Height = $script:EdgeLen
  } else {
    $edgeItems.Orientation = 'Horizontal'
    foreach ($c in $edgeItems.Children) { $c.Margin = "0,0,$($step - $ItemW),0" }
    $edgeWin.Width = $script:EdgeLen; $edgeWin.Height = $EdgeWT
  }
  Set-EdgeLook
  Set-EdgePlace $script:EdgeCenter
}

# Shape and where the circles sit, for the current stretch.
function Set-EdgeLook {
  $T = $EdgeT + $script:EdgeStretch
  Set-EdgeShape $script:EdgeLen $T
  $lead = $EdgeS - 4
  $alongY = Test-EdgeAlongY
  $step = $(if ($alongY) { $StepSide } else { $StepFlat })
  # The circles ride at the outer part of the goo.
  $mid = $T - $EdgeT / 2
  switch ($script:EdgeSide) {
    'right' { $x = $EdgeWT - $mid - $ItemW / 2; $y = $lead }
    'left' { $x = $mid - $ItemW / 2; $y = $lead }
    'top' { $x = $lead + ($step - $ItemW) / 2; $y = $mid - $ItemH / 2 + 1 }
    default { $x = $lead + ($step - $ItemW) / 2; $y = $EdgeWT - $mid - $ItemH / 2 + 1 }
  }
  [System.Windows.Controls.Canvas]::SetLeft($edgeItems, $x)
  [System.Windows.Controls.Canvas]::SetTop($edgeItems, $y)
}

# Flush against its edge of the work area, centered on $c along it.
function Set-EdgePlace([double]$c) {
  $wa = [System.Windows.SystemParameters]::WorkArea
  if (Test-EdgeAlongY) {
    if ($c -lt 0) { $c = ($wa.Top + $wa.Bottom) / 2 }
    $edgeWin.Top = [Math]::Round([Math]::Max($wa.Top, [Math]::Min($c - $edgeWin.Height / 2, $wa.Bottom - $edgeWin.Height)))
    $edgeWin.Left = $(if ($script:EdgeSide -eq 'right') { $wa.Right - $EdgeWT } else { $wa.Left })
  } else {
    if ($c -lt 0) { $c = ($wa.Left + $wa.Right) / 2 }
    $edgeWin.Left = [Math]::Round([Math]::Max($wa.Left, [Math]::Min($c - $edgeWin.Width / 2, $wa.Right - $edgeWin.Width)))
    $edgeWin.Top = $(if ($script:EdgeSide -eq 'top') { $wa.Top } else { $wa.Bottom - $EdgeWT })
  }
}

# Stick to an edge: the pill grows out of the edge with an elastic snap.
function Dock-Edge([string]$side, [double]$center) {
  $boxBg.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation ([double](1), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(1))))))
  if ($script:Open) { Close-Deck }
  Hide-Chat
  if ($script:TalkShown) { Hide-Talk }
  if ($script:Docked) { $script:Docked = $false; $dockTop.Stop(); $dockWin.Hide(); $script:Settings.docked = $false }
  $script:EdgeSide = $side
  $script:EdgeCenter = $center
  $script:EdgeStretch = 0
  $script:Settings.edge = $side
  $script:Settings.edgePos = [Math]::Round($center)
  Save-DeckSettings
  $window.Hide()
  $script:Shown = ''
  Update-Deck
  $edgeRoot.RenderTransformOrigin = $(switch ($side) { 'right' { '1,0.5' } 'left' { '0,0.5' } 'top' { '0.5,0' } default { '0.5,1' } })
  Start-EdgeSnap
  $edgeWin.Show()
  if ($script:EdgeHwnd -ne [IntPtr]::Zero) { [DeckTop]::Top($script:EdgeHwnd) }
  $edgeTop.Start()
  if ($hw -and $homeWin.IsVisible) { Build-General }
}

function Start-EdgeSnap {
  $alongY = Test-EdgeAlongY
  $out = $(if ($alongY) { [System.Windows.Media.ScaleTransform]::ScaleXProperty } else { [System.Windows.Media.ScaleTransform]::ScaleYProperty })
  $along = $(if ($alongY) { [System.Windows.Media.ScaleTransform]::ScaleYProperty } else { [System.Windows.Media.ScaleTransform]::ScaleXProperty })
  # Smooth, no bounce (user, 2026-12-03: "smooth, no liquidy").
  $el = $script:EaseOut
  $a1 = New-Object System.Windows.Media.Animation.DoubleAnimation 0.0, 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(420)))
  $a1.EasingFunction = $el
  [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($a1, 60)
  $a2 = New-Object System.Windows.Media.Animation.DoubleAnimation 0.85, 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(420)))
  $a2.EasingFunction = $script:EaseOut
  $a3 = New-Object System.Windows.Media.Animation.DoubleAnimation 0.0, 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(220)))
  $edgeRoot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a3)
  $edgeScale.BeginAnimation($out, $a1)
  $edgeScale.BeginAnimation($along, $a2)
}

# Hide the pill without bringing the bubble back (another mode takes over).
function Clear-Edge {
  $script:EdgeSide = ''
  $script:EdgeDrag = $null
  $edgeTop.Stop()
  $edgeWin.Hide()
  $edgeItems.Children.Clear()
  $script:Settings.edge = ''
  Save-DeckSettings
}

# Pulled off the edge: back to the bubble, under the pointer.
function Undock-Edge($p) {
  $boxBg.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation ([double]($(if ($script:Open) { 1 } else { 0 })), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(1))))))
  Clear-Edge
  $wa = [System.Windows.SystemParameters]::WorkArea
  $window.Left = $p.X - ($window.Width - 10 - 22)
  $window.Top = [Math]::Max($wa.Top - 10, [Math]::Min($p.Y, $wa.Bottom - 64) - 32)
  $window.Show()
  $script:Shown = ''
  Update-Deck
  if ($hw -and $homeWin.IsVisible) { Build-General }
}

# Where the pointer is on screen, in WPF units.
function Get-ScreenPoint($e, $win) {
  $p = $win.PointToScreen($e.GetPosition($win))
  $src = [System.Windows.PresentationSource]::FromVisual($win)
  if ($src) { $p = $src.CompositionTarget.TransformFromDevice.Transform($p) }
  return $p
}

# --- Liquid motion -------------------------------------------------------
# One spring per moving thing, stepped every frame: it chases its target,
# overshoots a little and settles, so drags feel like liquid, not a sticker.
function New-Spring([double]$x) { return @{ x = $x; v = 0.0; to = $x } }
# Ease toward the target, no overshoot (the sidebar: smooth, not liquid).
function Step-Ease($s, [double]$k) {
  $s.x += ($s.to - $s.x) * $k
  $s.v = 0
  if ([Math]::Abs($s.to - $s.x) -lt 0.3) { $s.x = $s.to; return $false }
  return $true
}

function Step-Spring($s, [double]$k, [double]$damp) {
  $s.v = ($s.v + ($s.to - $s.x) * $k) * $damp
  $s.x += $s.v
  return ([Math]::Abs($s.to - $s.x) -gt 0.3 -or [Math]::Abs($s.v) -gt 0.3)
}
$script:SpEdgeC = New-Spring 0      # the pill's center along its edge
$script:SpEdgeS = New-Spring 0      # how far it is stretched off the edge
$script:SpBubX = New-Spring 0       # the bubble window
$script:SpBubY = New-Spring 0
$script:Liquid = $false
$script:LiquidHook = $null
function Start-Liquid {
  if ($script:Liquid) { return }
  $script:Liquid = $true
  if (-not $script:LiquidHook) {
    $script:LiquidHook = [EventHandler]{ Step-Liquid }
  }
  [System.Windows.Media.CompositionTarget]::add_Rendering($script:LiquidHook)
}
function Stop-Liquid {
  if (-not $script:Liquid) { return }
  $script:Liquid = $false
  [System.Windows.Media.CompositionTarget]::remove_Rendering($script:LiquidHook)
}
function Step-Liquid {
  try {
    $busy = $false
    if ($script:EdgeSide) {
      $b1 = Step-Ease $script:SpEdgeC 0.4
      $b2 = $false; $script:SpEdgeS.x = 0; $script:SpEdgeS.to = 0
      $script:EdgeCenter = $script:SpEdgeC.x
      $script:EdgeStretch = 0
      Set-EdgePlace $script:EdgeCenter
      $busy = $b1 -or $b2 -or $script:EdgeDrag
    }
    if ($script:BubbleDrag -or $script:BubbleSettle) {
      $b3 = Step-Ease $script:SpBubX 0.45
      $b4 = Step-Ease $script:SpBubY 0.45
      $window.Left = [Math]::Round($script:SpBubX.x); $window.Top = [Math]::Round($script:SpBubY.x)
      if (-not $script:BubbleDrag -and -not $b3 -and -not $b4) { $script:BubbleSettle = $false }
      $busy = $true
    }
    if (-not $busy) { Stop-Liquid }
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) liquid failed: $_"; Stop-Liquid }
}

# Dragging is Windows' own window drag now (user, 2026-12-03: "not smooth
# enough when i drag"): the system moves the window, not script every frame.
# DeckMagnet (C#) sees each step of the move (WM_MOVING): it pulls the bubble
# toward the screen edges, and keeps the pill on its edge until the pointer
# is pulled 90 px away, then lets it follow the pointer.
Add-Type -ReferencedAssemblies ([System.Windows.Interop.HwndSource].Assembly.Location), ([System.Windows.Threading.Dispatcher].Assembly.Location) @"
using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;
public class DeckMagnet {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
  [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
  public int Mode;              // 0 off, 1 bubble (pulled to edges), 2 pill (held on its edge)
  public int WL, WT, WR, WB;    // work area, device pixels
  public int BubX, BubY, BubS;  // the bubble inside its window, device pixels
  public int Pull = 110, LetGo = 90;
  public string Side = "";
  public bool Free;
  public static int[] Cursor() { POINT c; GetCursorPos(out c); return new int[] { c.X, c.Y }; }
  public void Attach(IntPtr hwnd) { HwndSource.FromHwnd(hwnd).AddHook(new HwndSourceHook(Hook)); }
  double Toward(double gap) {
    if (gap >= Pull || gap <= -30) return 0;
    double k = Math.Pow(1 - Math.Max(0, gap) / Pull, 2) * 0.8;
    return gap * k;
  }
  IntPtr Hook(IntPtr hwnd, int msg, IntPtr wp, IntPtr lp, ref bool handled) {
    if (msg != 0x0216 || Mode == 0) return IntPtr.Zero;
    RECT r = (RECT)Marshal.PtrToStructure(lp, typeof(RECT));
    int w = r.R - r.L, h = r.B - r.T;
    if (Mode == 1) {
      double bx = r.L + BubX, by = r.T + BubY;
      double dx = Toward(WR - (bx + BubS)) - Toward(bx - WL);
      double dy = Toward(WB - (by + BubS)) - Toward(by - WT);
      r.L += (int)Math.Round(dx); r.T += (int)Math.Round(dy);
    } else {
      int[] c = Cursor();
      double away = Side == "right" ? WR - c[0] : Side == "left" ? c[0] - WL : Side == "top" ? c[1] - WT : WB - c[1];
      if (away > LetGo) Free = true;
      if (!Free) {
        if (Side == "right") r.L = WR - w; else if (Side == "left") r.L = WL;
        else if (Side == "top") r.T = WT; else r.T = WB - h;
        if (Side == "right" || Side == "left") r.T = Math.Max(WT, Math.Min(r.T, WB - h));
        else r.L = Math.Max(WL, Math.Min(r.L, WR - w));
      }
    }
    r.R = r.L + w; r.B = r.T + h;
    Marshal.StructureToPtr(r, lp, false);
    handled = true;
    return new IntPtr(1);
  }
}
"@
$script:Magnet = New-Object DeckMagnet
$script:MagnetOn = @{}
function Get-DeviceScale($win) {
  $src = [System.Windows.PresentationSource]::FromVisual($win)
  if ($src) { return [double]$src.CompositionTarget.TransformToDevice.M11 }
  return 1.0
}
function Use-Magnet($win) {
  $h = (New-Object System.Windows.Interop.WindowInteropHelper $win).Handle
  if (-not $script:MagnetOn.ContainsKey([string]$h)) { $script:Magnet.Attach($h); $script:MagnetOn[[string]$h] = $true }
  $k = Get-DeviceScale $win
  $wa = [System.Windows.SystemParameters]::WorkArea
  $m = $script:Magnet
  $m.WL = [int][Math]::Round($wa.Left * $k); $m.WT = [int][Math]::Round($wa.Top * $k)
  $m.WR = [int][Math]::Round($wa.Right * $k); $m.WB = [int][Math]::Round($wa.Bottom * $k)
  $m.Pull = [int](110 * $k); $m.LetGo = [int](90 * $k)
  return $k
}

# Press on the pill: drag slides it along its edge (or off it, past 90 px);
# a click opens that chat, the deck (gear or logo), or its answer card.
$script:EdgeDrag = $null
function Start-EdgePress($s, $e) {
  $e.Handled = $true
  $k = Use-Magnet $edgeWin
  $m = $script:Magnet
  $m.Side = $script:EdgeSide; $m.Free = $false; $m.Mode = 2
  $c0 = [DeckMagnet]::Cursor()
  try { $edgeWin.DragMove() } catch {}
  $m.Mode = 0
  $c1 = [DeckMagnet]::Cursor()
  $moved = [Math]::Abs($c1[0] - $c0[0]) -gt 4 * $k -or [Math]::Abs($c1[1] - $c0[1]) -gt 4 * $k
  if (-not $moved) {
    $a = $s.Tag
    if ($a -eq 'gear' -or $a -eq 'handle') { Show-Home; return }
    if (-not $a) { return }
    if ($a.status -eq 'needs' -and $a.ask -and $a.ask.kind -eq 'question' -and $a.ask.open) { Show-Card ([string]$a.id) }
    else { Open-ChatTile $a }
    return
  }
  if ($m.Free) {
    Undock-Edge (New-Object System.Windows.Point ($c1[0] / $k), ($c1[1] / $k))
    return
  }
  $script:EdgeCenter = $(if (Test-EdgeAlongY) { $edgeWin.Top + $edgeWin.Height / 2 } else { $edgeWin.Left + $edgeWin.Width / 2 })
  $script:SpEdgeC = New-Spring $script:EdgeCenter
  Set-EdgePlace $script:EdgeCenter
  $script:Settings.edgePos = [Math]::Round($script:EdgeCenter)
  Save-DeckSettings
}

# Keep it above other topmost windows (the taskbar, mostly).
$edgeTop = New-Object System.Windows.Threading.DispatcherTimer
$edgeTop.Interval = [TimeSpan]::FromMilliseconds(800)
$edgeTop.Add_Tick({ if ($script:EdgeSide -and $script:EdgeHwnd -ne [IntPtr]::Zero) { [DeckTop]::Top($script:EdgeHwnd) } })

# The bubble's own drag: it follows the pointer on a spring, and near any
# edge (all four) it is pulled in, harder the closer it gets; let go close
# enough and it sticks there as the pill.
$EdgePull = 110
$EdgeStick = 44
$script:BubbleDrag = $null
$script:BubbleSettle = $false
function Get-BubbleGaps([double]$left, [double]$top) {
  $wa = [System.Windows.SystemParameters]::WorkArea
  $bx = $left + $window.Width - 10 - 44; $by = $top + 10
  return @{ right = $wa.Right - ($bx + 44); left = $bx - $wa.Left; bottom = $wa.Bottom - ($by + 44); top = $by - $wa.Top; cx = $bx + 22; cy = $by + 22 }
}
# Glide the bubble into the wall before the pill takes over, so attaching is
# one smooth motion instead of a jump.
$script:SlideH = $null
function Start-BubbleSlide([string]$side, [double]$center) {
  $wa = [System.Windows.SystemParameters]::WorkArea
  $x0 = $window.Left; $y0 = $window.Top
  $x1 = $x0; $y1 = $y0
  switch ($side) {
    'right' { $x1 = $wa.Right - ($window.Width - 10) }
    'left' { $x1 = $wa.Left - ($window.Width - 54) }
    'top' { $y1 = $wa.Top - 10 }
    default { $y1 = $wa.Bottom - 54 }
  }
  $script:Slide = @{ side = $side; c = $center; x0 = $x0; y0 = $y0; x1 = $x1; y1 = $y1; sw = [System.Diagnostics.Stopwatch]::StartNew() }
  if ($script:SlideH) { [System.Windows.Media.CompositionTarget]::remove_Rendering($script:SlideH) }
  $script:SlideH = [EventHandler]{
    $sl = $script:Slide
    $t = [Math]::Min(1.0, $sl.sw.Elapsed.TotalMilliseconds / 180.0)
    $q = 1 - [Math]::Pow(1 - $t, 3)
    $window.Left = [Math]::Round($sl.x0 + ($sl.x1 - $sl.x0) * $q)
    $window.Top = [Math]::Round($sl.y0 + ($sl.y1 - $sl.y0) * $q)
    $window.Opacity = 1 - 0.6 * $q
    if ($t -ge 1) {
      [System.Windows.Media.CompositionTarget]::remove_Rendering($script:SlideH); $script:SlideH = $null
      Dock-Edge $sl.side $sl.c
      $window.Opacity = 1
    }
  }
  [System.Windows.Media.CompositionTarget]::add_Rendering($script:SlideH)
}

function Start-BubblePress($e) {
  # Windows' own drag, pulled toward the edges by DeckMagnet (not while the
  # deck box is open: then it just moves).
  $k = Use-Magnet $window
  $m = $script:Magnet
  $m.BubX = [int][Math]::Round(($window.Width - 10 - 44) * $k); $m.BubY = [int][Math]::Round(10 * $k); $m.BubS = [int][Math]::Round(44 * $k)
  $m.Mode = $(if ($script:Open) { 0 } else { 1 })
  $c0 = [DeckMagnet]::Cursor()
  try { $window.DragMove() } catch {}
  $m.Mode = 0
  $c1 = [DeckMagnet]::Cursor()
  $moved = [Math]::Abs($c1[0] - $c0[0]) -gt 3 * $k -or [Math]::Abs($c1[1] - $c0[1]) -gt 3 * $k
  if (-not $moved) {
    if ($script:Open) { Close-Deck } else { Open-Deck }
    return
  }
  if ($script:Open) { return }
  if (Test-DockDrop) { return }
  $g = Get-BubbleGaps $window.Left $window.Top
  $best = ''; $bestGap = $EdgeStick
  foreach ($side in @('right', 'left', 'bottom', 'top')) { if ($g[$side] -lt $bestGap) { $best = $side; $bestGap = $g[$side] } }
  if ($best) { Start-BubbleSlide $best $(if ($best -in @('top', 'bottom')) { $g.cx } else { $g.cy }) }
}
# The drag above does it all; kept so the bubble's other handlers stay valid.
function Move-Bubble($e) { }
function End-Bubble { }
