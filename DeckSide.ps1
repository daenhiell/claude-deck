# DeckSide.ps1 - the Home window sidebar as a collapsible rail (user, 2026-12-10, copied from the
# "Actually Good Looking Sidebar Menu" video): the chevron shrinks it to an icon rail and back.
# Collapse: labels fade out first (120 ms), then the width eases down (380 ms); expand is the reverse.
# Rail icons get a tooltip with the name. Clicking the logo opens the floating deck.
$script:SideOpen = $true
$script:SideNames = @('Home', 'Agents', 'Clients', 'Library', 'Templates', 'Stats', 'General', 'Trouble', 'About')
$script:SideLabels = @{ Home = 'Home'; Agents = 'Agents'; Clients = 'Clients'; Library = 'Library'; Templates = 'Templates'; Stats = 'Stats'; General = 'General'; Trouble = 'Troubleshoot'; About = 'About' }
$script:SideFade = @($hw.SideTitle, $hw.Version, $hw.LblDeck, $hw.LblApp, $hw.NavBadge)
foreach ($n in $script:SideNames) {
  $hw["Nav${n}Text"].Tag = $hw["Ic$n"]
  $hw["Ic$n"].Foreground = $hw["Nav${n}Text"].Foreground
  $script:SideFade += $hw["Nav${n}Text"]
}

function Start-SideFade($el, [double]$to, [int]$ms, [int]$delay) {
  $a = New-Object System.Windows.Media.Animation.DoubleAnimation
  $a.To = $to; $a.Duration = [TimeSpan]::FromMilliseconds($ms); $a.BeginTime = [TimeSpan]::FromMilliseconds($delay)
  $el.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $a)
}

function Invoke-SideLater([int]$ms, [scriptblock]$act) {
  $t = New-Object System.Windows.Threading.DispatcherTimer
  $t.Interval = [TimeSpan]::FromMilliseconds($ms)
  $t.Tag = $act
  $t.Add_Tick({ param($s, $e) $s.Stop(); try { & $s.Tag } catch {} })
  $t.Start()
}

function Set-SideRail([bool]$open) {
  if ($open -eq $script:SideOpen) { return }
  $script:SideOpen = $open
  $ease = New-Object System.Windows.Media.Animation.CubicEase
  $ease.EasingMode = 'EaseInOut'
  $w = New-Object System.Windows.Media.Animation.DoubleAnimation
  $w.From = $hw.SideBar.ActualWidth; $w.To = $(if ($open) { 208 } else { 68 })
  $w.Duration = [TimeSpan]::FromMilliseconds(380); $w.EasingFunction = $ease
  # Collapse: text goes first, then the panel narrows. Expand: the panel widens, then the text comes back.
  $w.BeginTime = [TimeSpan]::FromMilliseconds($(if ($open) { 0 } else { 110 }))
  $hw.SideBar.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $w)
  foreach ($el in $script:SideFade) {
    if ($open) { Start-SideFade $el 1 200 230 } else { Start-SideFade $el 0 120 0 }
  }
  foreach ($n in $script:SideNames) { $hw["Nav$n"].ToolTip = $(if ($open) { $null } else { $script:SideLabels[$n] }) }
  $hw.SideToggleGlyph.Text = $(if ($open) { [string][char]0xE76B } else { [string][char]0xE76C })
  if ($open) { Invoke-SideLater 160 { $hw.SideToggle.HorizontalAlignment = 'Right' } } else { Invoke-SideLater 330 { $hw.SideToggle.HorizontalAlignment = 'Center' } }
}

$hw.SideToggle.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Set-SideRail (-not $script:SideOpen) })
$hw.SideHead.Add_PreviewMouseLeftButtonUp({ param($s, $e)
  $e.Handled = $true
  try { if (-not $script:Open) { Open-Deck } } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) side logo -> deck failed: $_" }
})
