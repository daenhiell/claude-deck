# Taskbar mode (user, 2026-12-03: "kapag dinragg ang claude deck jan, lilipat
# sila jan at mawawala ung bg nito"). Drag the bubble onto the taskbar and the
# deck becomes a row of tiny critters sitting on it, no box, no background.
# Click a critter: its answer card, or its chat in Claude. Drag the row up off
# the taskbar to get the bubble back. Dot-sourced by ClaudeDeck.ps1 after
# DeckTalk.ps1 (same process, same variables). ASCII only.

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class DeckTop {
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
  // Back on top of the taskbar, without moving, sizing or taking focus.
  public static void Top(IntPtr h) { SetWindowPos(h, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); }
  // Clicks don't take focus from the app you're in; no Alt+Tab entry.
  public static void NoActivate(IntPtr h) { SetWindowLong(h, -20, GetWindowLong(h, -20) | 0x08000000 | 0x80); }
}
"@

$script:Docked = $false
$DockCell = 46

$dockWin = New-Object System.Windows.Window
$dockWin.WindowStyle = 'None'
$dockWin.AllowsTransparency = $true
$dockWin.Background = [System.Windows.Media.Brushes]::Transparent
$dockWin.Topmost = $true
$dockWin.ShowInTaskbar = $false
$dockWin.ShowActivated = $false
$dockWin.ResizeMode = 'NoResize'
$dockWin.SizeToContent = 'Width'
$dockWin.Title = 'Claude Deck taskbar'
$dockRow = New-Object System.Windows.Controls.StackPanel
$dockRow.Orientation = 'Horizontal'
$dockWin.Content = $dockRow
$script:DockHwnd = [IntPtr]::Zero
$dockWin.Add_SourceInitialized({
  $script:DockHwnd = (New-Object System.Windows.Interop.WindowInteropHelper $dockWin).Handle
  [DeckTop]::NoActivate($script:DockHwnd)
})
$dockWin.Add_MouseRightButtonUp({ Show-StatsFromRightClick $dockWin 'Top' })

# The taskbar's strip at the bottom of the main screen (in WPF units). With
# an auto-hiding taskbar the work area reaches the bottom: use 48.
function Get-Taskbar {
  $sh = [System.Windows.SystemParameters]::PrimaryScreenHeight
  $wa = [System.Windows.SystemParameters]::WorkArea
  $h = $sh - $wa.Bottom
  if ($h -lt 24) { $h = 48 }
  return @{ top = $sh - $h; height = $h; left = $wa.Left; right = $wa.Right }
}

function Get-DockStatusBrush([string]$status) {
  switch ($status) {
    'needs' { return $orangeBrush }
    'done' { return $greenBrush }
    'working' { return (Get-Brush '#EEEEEE') }
  }
  return $null
}

function Update-Dock($list) {
  $dockRow.Children.Clear()
  if (-not $script:Docked) { return }
  $h = $dockWin.Height
  if (@($list).Count -eq 0) {
    # No chats: the deck's own little critter, so there's something to drag.
    $cell = New-Object System.Windows.Controls.Grid
    $cell.Width = $DockCell; $cell.Height = $h
    $cell.Background = Get-Brush '#01000000'
    $art = New-Object System.Windows.Controls.Canvas
    $art.Width = 36; $art.Height = 24
    $art.HorizontalAlignment = 'Center'; $art.VerticalAlignment = 'Center'
    [System.Windows.Media.RenderOptions]::SetEdgeMode($art, [System.Windows.Media.EdgeMode]::Aliased)
    Add-Pixels $art $Critter 0 0 2 4 @{ O = $orangeBrush }
    [void]$cell.Children.Add($art)
    $cell.ToolTip = 'Claude Deck: no chats. Drag up to get the bubble back, right-click for the full deck'
    $cell.Add_PreviewMouseLeftButtonDown({ param($s, $e) Start-DockPress $s $e })
    [void]$dockRow.Children.Add($cell)
    return
  }
  foreach ($a in $list) {
    $cell = New-Object System.Windows.Controls.Grid
    $cell.Width = $DockCell; $cell.Height = $h
    $cell.Background = Get-Brush '#01000000'
    $cell.Cursor = 'Hand'
    $cell.Tag = $a
    $ch = New-Character $a 2.8 $false
    $ch.HorizontalAlignment = 'Center'; $ch.VerticalAlignment = 'Center'
    $ch.Margin = '0,0,0,6'
    if ($a.status -eq 'needs') {
      $tt = New-Object System.Windows.Media.TranslateTransform
      $ch.RenderTransform = $tt
      $an = New-Object System.Windows.Media.Animation.DoubleAnimation
      $an.From = 0; $an.To = -3
      $an.Duration = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(260))
      $an.AutoReverse = $true
      $an.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
      $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $an)
    }
    [void]$cell.Children.Add($ch)
    $fill = Get-DockStatusBrush ([string]$a.status)
    if ($fill) {
      $bar = New-Object System.Windows.Shapes.Rectangle
      $bar.Width = 18; $bar.Height = 3
      $bar.Fill = $fill
      $bar.HorizontalAlignment = 'Center'; $bar.VerticalAlignment = 'Bottom'
      $bar.Margin = '0,0,0,4'
      [void]$cell.Children.Add($bar)
    }
    $cell.ToolTip = "$([string]$a.label) $Dot $(Get-StatusLine $a)"
    $cell.Add_PreviewMouseLeftButtonDown({ param($s, $e) Start-DockPress $s $e })
    [void]$dockRow.Children.Add($cell)
  }
}

# A press on the row: drag it, or (no move) a click on that critter.
function Start-DockPress($s, $e) {
  $e.Handled = $true
  $x0 = $dockWin.Left; $y0 = $dockWin.Top
  try { $dockWin.DragMove() } catch {}
  $moved = [Math]::Abs($dockWin.Left - $x0) -ge 3 -or [Math]::Abs($dockWin.Top - $y0) -ge 3
  if (-not $moved) {
    $a = $s.Tag
    if (-not $a) { return }
    if ($a.status -eq 'needs' -and $a.ask -and $a.ask.kind -eq 'question' -and $a.ask.open) { Show-Card ([string]$a.id) }
    else { Open-ChatTile $a }
    return
  }
  $tb = Get-Taskbar
  if ($dockWin.Top + $dockWin.Height / 2 -lt $tb.top - 16) {
    Undock-Deck ($dockWin.Left + $DockCell / 2) $dockWin.Top
  } else {
    $dockWin.Top = $tb.top
    $script:Settings.dockX = [Math]::Round($dockWin.Left)
    Save-DeckSettings
  }
}

function Dock-Deck([double]$x) {
  $boxBg.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation ([double](1), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(1))))))
  if ($script:Open) { Close-Deck }
  if ($script:EdgeSide) { Clear-Edge }
  Hide-Chat
  if ($script:TalkShown) { Hide-Talk }
  $tb = Get-Taskbar
  if ($x -lt $tb.left) { $x = $tb.left + 12 }
  if ($x -gt $tb.right - $DockCell) { $x = $tb.right - $DockCell * 2 }
  $script:Docked = $true
  $dockWin.Height = $tb.height
  $dockWin.Top = $tb.top
  $dockWin.Left = $x
  $window.Hide()
  $script:Settings.docked = $true
  $script:Settings.dockX = [Math]::Round($x)
  Save-DeckSettings
  $script:Shown = ''
  Update-Deck
  $dockWin.Show()
  if ($script:DockHwnd -ne [IntPtr]::Zero) { [DeckTop]::Top($script:DockHwnd) }
  $dockTop.Start()
  if ($hw -and $homeWin.IsVisible) { Build-General }
}

function Undock-Deck([double]$cx, [double]$y) {
  $boxBg.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation ([double]($(if ($script:Open) { 1 } else { 0 })), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(1))))))
  $script:Docked = $false
  $dockTop.Stop()
  $dockWin.Hide()
  $dockRow.Children.Clear()
  $script:Settings.docked = $false
  Save-DeckSettings
  $wa = [System.Windows.SystemParameters]::WorkArea
  # Put the bubble (44 px, 10 px in from the window's top right) under the pointer.
  $window.Left = $cx - ($window.Width - 10 - 22)
  $window.Top = [Math]::Max($wa.Top, [Math]::Min($y, $wa.Bottom - 64) - 10)
  $window.Show()
  $script:Shown = ''
  Update-Deck
  if ($hw -and $homeWin.IsVisible) { Build-General }
}

# The taskbar comes to the front whenever it's clicked; climb back on top.
$dockTop = New-Object System.Windows.Threading.DispatcherTimer
$dockTop.Interval = [TimeSpan]::FromMilliseconds(800)
$dockTop.Add_Tick({ if ($script:Docked -and $script:DockHwnd -ne [IntPtr]::Zero) { [DeckTop]::Top($script:DockHwnd) } })

# Dropping the bubble on the taskbar docks it (called after the bubble's drag).
function Test-DockDrop {
  $wa = [System.Windows.SystemParameters]::WorkArea
  $bubbleMid = $window.Top + 10 + 22
  if ($bubbleMid -gt $wa.Bottom) {
    Dock-Deck ($window.Left + $window.Width - 10 - 22 - $DockCell / 2)
    return $true
  }
  return $false
}
