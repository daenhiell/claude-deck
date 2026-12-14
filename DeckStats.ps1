# DeckStats.ps1 - the Stats card (user, 2026-12-10, after Claudoscope's menu bar widget): a small dark card that
# flies out of the sidebar's Stats item. Today's sessions / projects / tokens / messages, an hourly graph, the
# active session in a green card, and the 3 most recent. Data from deck_stats.py (stats.json, refreshed on open).
$script:StatsFile = Join-Path $Here 'stats.json'
$script:StatsPop = $null
$script:StatsProc = $null

function Format-Tok([double]$n) {
  if ($n -ge 1e6) { return ('{0:N1}M' -f ($n / 1e6)) }
  if ($n -ge 1e3) { return ('{0:N0}K' -f ($n / 1e3)) }
  return ('{0:N0}' -f $n)
}

function New-Mono([string]$text, [double]$size, $ink, [string]$weight = 'Normal') {
  $t = New-Text $text $size $ink $weight
  $t.FontFamily = New-Object System.Windows.Media.FontFamily 'Consolas'
  return $t
}

function New-Rule {
  $r = New-Object System.Windows.Controls.Border
  $r.Height = 1; $r.Background = Get-Brush '#262626'; $r.Margin = '0,9,0,9'
  return $r
}

function New-StatsGraph($hours) {
  $w = 244; $h = 46; $top = 8; $bot = 14
  $c = New-Object System.Windows.Controls.Canvas
  $c.Width = $w; $c.Height = $h + 14; $c.Margin = '0,8,0,0'
  $vals = @($hours | ForEach-Object { [double]$_ })
  if ($vals.Count -lt 2) { $vals = @(0, 0) }
  $mx = ($vals | Measure-Object -Maximum).Maximum; if ($mx -le 0) { $mx = 1 }
  $pts = @()
  $peak = 0
  for ($i = 0; $i -lt $vals.Count; $i++) {
    $x = $w * $i / ($vals.Count - 1); $y = $top + ($h - $top - $bot) * (1 - $vals[$i] / $mx)
    $pts += ,(New-Object System.Windows.Point $x, $y)
    if ($vals[$i] -gt $vals[$peak]) { $peak = $i }
  }
  # Smooth curve: a Catmull-Rom spline turned into cubic beziers.
  $fig = New-Object System.Windows.Media.PathFigure; $fig.StartPoint = $pts[0]
  for ($i = 0; $i -lt $pts.Count - 1; $i++) {
    $p0 = $pts[[Math]::Max($i - 1, 0)]; $p1 = $pts[$i]; $p2 = $pts[$i + 1]; $p3 = $pts[[Math]::Min($i + 2, $pts.Count - 1)]
    $c1 = New-Object System.Windows.Point ($p1.X + ($p2.X - $p0.X) / 6), ($p1.Y + ($p2.Y - $p0.Y) / 6)
    $c2 = New-Object System.Windows.Point ($p2.X - ($p3.X - $p1.X) / 6), ($p2.Y - ($p3.Y - $p1.Y) / 6)
    [void]$fig.Segments.Add((New-Object System.Windows.Media.BezierSegment $c1, $c2, $p2, $true))
  }
  $lineGeo = New-Object System.Windows.Media.PathGeometry; [void]$lineGeo.Figures.Add($fig)
  $areaFig = $fig.Clone()
  [void]$areaFig.Segments.Add((New-Object System.Windows.Media.LineSegment (New-Object System.Windows.Point $w, ($h - $bot + 6)), $false))
  [void]$areaFig.Segments.Add((New-Object System.Windows.Media.LineSegment (New-Object System.Windows.Point 0, ($h - $bot + 6)), $false))
  $areaFig.IsClosed = $true
  $areaGeo = New-Object System.Windows.Media.PathGeometry; [void]$areaGeo.Figures.Add($areaFig)
  $grad = New-Object System.Windows.Media.LinearGradientBrush
  $grad.StartPoint = New-Object System.Windows.Point 0, 0; $grad.EndPoint = New-Object System.Windows.Point 0, 1
  [void]$grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#4034D399')), 0))
  [void]$grad.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#0034D399')), 1))
  $area = New-Object System.Windows.Shapes.Path; $area.Data = $areaGeo; $area.Fill = $grad
  $ln = New-Object System.Windows.Shapes.Path; $ln.Data = $lineGeo; $ln.Stroke = Get-Brush '#34D399'; $ln.StrokeThickness = 1.6
  [void]$c.Children.Add($area); [void]$c.Children.Add($ln)
  # Peak marker with a faint guide line, like the reference's hover point.
  $px = $pts[$peak].X; $py = $pts[$peak].Y
  $guide = New-Object System.Windows.Shapes.Line
  $guide.X1 = $px; $guide.X2 = $px; $guide.Y1 = $py; $guide.Y2 = $h - $bot + 6; $guide.Stroke = Get-Brush '#2234D399'; $guide.StrokeThickness = 1
  [void]$c.Children.Add($guide)
  $dotp = New-Object System.Windows.Shapes.Ellipse; $dotp.Width = 7; $dotp.Height = 7
  $dotp.Fill = Get-Brush '#34D399'; $dotp.Stroke = Get-Brush '#0F0F0F'; $dotp.StrokeThickness = 1.5
  [System.Windows.Controls.Canvas]::SetLeft($dotp, $px - 3.5); [System.Windows.Controls.Canvas]::SetTop($dotp, $py - 3.5)
  [void]$c.Children.Add($dotp)
  # Hour labels along the bottom.
  foreach ($hr in 0, 6, 12, 18, 23) {
    $t = New-Mono ('{0:00}' -f $hr) 9 '#6B6B6B'
    $tx = $w * $hr / 23
    [System.Windows.Controls.Canvas]::SetLeft($t, [Math]::Min([Math]::Max($tx - 6, 0), $w - 14)); [System.Windows.Controls.Canvas]::SetTop($t, $h)
    [void]$c.Children.Add($t)
  }
  return $c
}

# A stat in the TraceRocket style: a colour dot and a small label, the big number underneath.
# Funnel stats (2026-12-11, copied from @umitceliks "A funnel you actually want to look at", measured every 100 ms):
# tabs with a sliding white underline and a dot + range label on the right; four columns (label, rolling number, share)
# split by dashed lines; a stream of square halftone dots flowing left to right inside a glowing outline, with a soft
# glow behind; a total callout under it. Each tab has its own colour; switching flashes the dots white (about 150 ms),
# then the new colour settles in (about 350 ms) while the numbers roll. The tabs auto-cycle every 3.5 s until one is clicked.
$script:StatsReveal = $false
$script:Funnel = $null
$script:FunnelThemes = @{
  sunset = @('F0506E', 'F97316', 'FCD34D')
  violet = @('E879F9', 'A855F7', '7C3AED')
  teal   = @('34D399', '14B8A6', '22D3EE')
}

function Format-Inv([double]$n) { return $n.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture) }

function New-FunnelGradient($cols, [string]$alpha = 'FF') {
  $g = New-Object System.Windows.Media.LinearGradientBrush
  $g.StartPoint = New-Object System.Windows.Point 0, 0; $g.EndPoint = New-Object System.Windows.Point 1, 0
  $offs = @(0, 0.55, 1)
  for ($k = 0; $k -lt 3; $k++) {
    [void]$g.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString("#$alpha" + $cols[$k])), $offs[$k]))
  }
  return $g
}

# Tiled square dots that slide right forever: $dots are @(x, y, size) inside a $tw x $th tile.
function New-FlowDots([double]$tw, [double]$th, $dots, [double]$secs) {
  $grp = New-Object System.Windows.Media.GeometryGroup
  foreach ($d in $dots) { [void]$grp.Children.Add((New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect $d[0], $d[1], $d[2], $d[2]))) }
  $dr = New-Object System.Windows.Media.GeometryDrawing ([System.Windows.Media.Brushes]::White), $null, $grp
  $b = New-Object System.Windows.Media.DrawingBrush $dr
  $b.TileMode = 'Tile'; $b.Stretch = 'None'
  $b.Viewport = New-Object System.Windows.Rect 0, 0, $tw, $th; $b.ViewportUnits = 'Absolute'
  $b.Viewbox = New-Object System.Windows.Rect 0, 0, $tw, $th; $b.ViewboxUnits = 'Absolute'
  $tt = New-Object System.Windows.Media.TranslateTransform
  $b.Transform = $tt
  $an = New-Object System.Windows.Media.Animation.DoubleAnimation 0, $tw, (New-Object System.Windows.Duration ([TimeSpan]::FromSeconds($secs)))
  $an.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
  [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 30)
  $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $an)
  return $b
}

function Get-FunnelSegments($vals) {
  $seg = @(0.0, 0.0, 0.0, 0.0)
  $v = @($vals | ForEach-Object { [double]$_ })
  for ($i = 0; $i -lt $v.Count; $i++) { $seg[[Math]::Min([int][Math]::Floor($i / 6), 3)] += $v[$i] }
  return $seg
}

function Format-FunnelNum([double]$n, [string]$kind) { if ($kind -eq 'tok') { return (Format-Tok $n) } else { return ('{0:N0}' -f $n) } }

function Start-FunnelRoll($tbs, $from, $to, [string]$kind, [int]$ms) {
  $roll = New-Object System.Windows.Threading.DispatcherTimer
  $roll.Interval = [TimeSpan]::FromMilliseconds(30)
  $roll.Tag = @{ tbs = $tbs; from = $from; to = $to; kind = $kind; ms = $ms; t0 = [DateTime]::Now }
  $roll.Add_Tick({ param($s, $e) $t = $s.Tag
    $p = [Math]::Min(([DateTime]::Now - $t.t0).TotalMilliseconds / $t.ms, 1); $q = 1 - [Math]::Pow(1 - $p, 4)
    for ($k = 0; $k -lt $t.tbs.Count; $k++) { $t.tbs[$k].Text = Format-FunnelNum ([Math]::Round($t.from[$k] + ($t.to[$k] - $t.from[$k]) * $q)) $t.kind }
    if ($p -ge 1) { $s.Stop() } })
  $roll.Start()
}

# Columns + stream for one dataset. Returns @{ root; nums; seg }.
function New-FunnelBody($seg, $cols, [string]$kind, [bool]$zeroNums, [bool]$flash) {
  $W = 238; $FH = 58
  $total = ($seg | Measure-Object -Sum).Sum
  $mx = ($seg | Measure-Object -Maximum).Maximum; if ($mx -le 0) { $mx = 1 }
  $cw = $W / 4
  # One rounded bar per column (user 2026-12-11: "bar na lang", zero columns just faded).
  $shape = New-Object System.Windows.Media.GeometryGroup
  $zeroGeo = New-Object System.Windows.Media.GeometryGroup
  for ($i = 0; $i -lt 4; $i++) {
    $x0 = $i * $cw + $(if ($i -eq 0) { 0 } else { 6 }); $x1 = ($i + 1) * $cw - 6
    if ($seg[$i] -gt 0) {
      $h = 8 + ($FH - 8) * [Math]::Sqrt($seg[$i] / $mx)
      [void]$shape.Children.Add((New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect $x0, ($FH - $h), ($x1 - $x0), $h), 4, 4))
    } else {
      [void]$zeroGeo.Children.Add((New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect $x0, ($FH - 4), ($x1 - $x0), 4), 2, 2))
    }
  }

  $root = New-Object System.Windows.Controls.Grid
  $rd1 = New-Object System.Windows.Controls.RowDefinition; $rd1.Height = 'Auto'
  $rd2 = New-Object System.Windows.Controls.RowDefinition; $rd2.Height = New-Object System.Windows.GridLength ($FH + 6)
  [void]$root.RowDefinitions.Add($rd1); [void]$root.RowDefinitions.Add($rd2)
  for ($i = 0; $i -lt 4; $i++) { [void]$root.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition)) }
  for ($i = 1; $i -lt 4; $i++) {
    $ln = New-Object System.Windows.Shapes.Rectangle
    $ln.Width = 1; $ln.HorizontalAlignment = 'Left'; $ln.Stroke = Get-Brush '#262626'; $ln.StrokeThickness = 1
    $ln.StrokeDashArray = New-Object System.Windows.Media.DoubleCollection; $ln.StrokeDashArray.Add(2); $ln.StrokeDashArray.Add(3)
    [System.Windows.Controls.Grid]::SetColumn($ln, $i); [System.Windows.Controls.Grid]::SetRowSpan($ln, 2)
    [void]$root.Children.Add($ln)
  }
  $labels = @('00-06', '06-12', '12-18', '18-24')
  $heads = @(); $nums = @()
  for ($i = 0; $i -lt 4; $i++) {
    $hp = New-Object System.Windows.Controls.StackPanel; $hp.Margin = $(if ($i -eq 0) { '0,10,0,10' } else { '7,10,0,10' })
    [void]$hp.Children.Add((New-Text $labels[$i] 9 '#8A8A8A'))
    $nt = New-Text $(if ($zeroNums) { '0' } else { Format-FunnelNum $seg[$i] $kind }) 13 '#F2F2F2' 'SemiBold'; $nt.Margin = '0,3,0,0'
    [void]$hp.Children.Add($nt)
    [void]$hp.Children.Add((New-Text $(if ($total -gt 0) { '{0:0.0}%' -f (100 * $seg[$i] / $total) } else { '0.0%' }) 9 '#555555'))
    [System.Windows.Controls.Grid]::SetColumn($hp, $i)
    [void]$root.Children.Add($hp)
    $heads += $hp; $nums += $nt
  }
  $cv = New-Object System.Windows.Controls.Canvas
  $cv.Width = $W; $cv.Height = $FH; $cv.HorizontalAlignment = 'Left'; $cv.VerticalAlignment = 'Top'
  [System.Windows.Controls.Grid]::SetRow($cv, 1); [System.Windows.Controls.Grid]::SetColumnSpan($cv, 4)
  # Soft glow behind the stream.
  $bloom = New-Object System.Windows.Shapes.Path; $bloom.Data = $shape; $bloom.Fill = New-FunnelGradient $cols; $bloom.Opacity = 0.28
  $blur = New-Object System.Windows.Media.Effects.BlurEffect; $blur.Radius = 18; $bloom.Effect = $blur
  [void]$cv.Children.Add($bloom)
  $body = New-Object System.Windows.Shapes.Path; $body.Data = $shape; $body.Fill = New-FunnelGradient $cols '1E'
  [void]$cv.Children.Add($body)
  $dense = New-FlowDots 4 4 @(,@(1, 1, 2.1)) 0.55
  $sparse = New-FlowDots 26 9 @(@(2, 1, 2.4), @(10, 6, 2.2), @(18, 2.5, 2.4), @(23, 6.5, 2.0)) 1.1
  foreach ($layer in @(@($dense, 0.55), @($sparse, 1.0))) {
    $r = New-Object System.Windows.Shapes.Rectangle; $r.Width = $W; $r.Height = $FH
    $r.Fill = New-FunnelGradient $cols; $r.OpacityMask = $layer[0]; $r.Opacity = $layer[1]; $r.Clip = $shape
    [void]$cv.Children.Add($r)
  }
  # Hover highlights, one per column.
  $highs = @()
  for ($i = 0; $i -lt 4; $i++) {
    $hr = New-Object System.Windows.Shapes.Rectangle; $hr.Width = $W; $hr.Height = $FH
    $hr.Fill = [System.Windows.Media.Brushes]::White; $hr.OpacityMask = $dense; $hr.Opacity = 0
    $hr.Clip = New-Object System.Windows.Media.CombinedGeometry 'Intersect', $shape, (New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect ($i * $cw), 0, $cw, $FH))
    [void]$cv.Children.Add($hr); $highs += $hr
  }
  $glow = New-Object System.Windows.Media.Effects.DropShadowEffect
  $glow.ShadowDepth = 0; $glow.BlurRadius = 10; $glow.Opacity = 0.9; $glow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString('#' + $cols[1])
  $edge = New-Object System.Windows.Shapes.Path; $edge.Data = $shape
  $edge.Stroke = New-FunnelGradient $cols; $edge.StrokeThickness = 1.3; $edge.Effect = $glow
  [void]$cv.Children.Add($edge)
  # Empty columns: a faint flat bar, no glow.
  $zb = New-Object System.Windows.Shapes.Path; $zb.Data = $zeroGeo; $zb.Fill = New-FunnelGradient $cols; $zb.Opacity = 0.18
  [void]$cv.Children.Add($zb)
  # The white flash when the data changes: every dot lights up, then fades into the new colour.
  if ($flash) {
    $fl = New-Object System.Windows.Shapes.Rectangle; $fl.Width = $W; $fl.Height = $FH
    $fl.Fill = [System.Windows.Media.Brushes]::White; $fl.OpacityMask = $dense; $fl.Clip = $shape; $fl.Opacity = 0
    [void]$cv.Children.Add($fl)
    $fa = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    [void]$fa.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame 0.95, ([System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds(120)))))
    [void]$fa.KeyFrames.Add((New-Object System.Windows.Media.Animation.EasingDoubleKeyFrame 0, ([System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds(480)))))
    $fl.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fa)
  }
  [void]$root.Children.Add($cv)
  for ($i = 0; $i -lt 4; $i++) {
    $hit = New-Object System.Windows.Controls.Border
    $hit.Background = [System.Windows.Media.Brushes]::Transparent
    [System.Windows.Controls.Grid]::SetColumn($hit, $i); [System.Windows.Controls.Grid]::SetRowSpan($hit, 2)
    $hit.Tag = @{ i = $i; heads = $heads; highs = $highs }
    $hit.Add_MouseEnter({ param($s, $e) $t = $s.Tag
      if ($script:Funnel) { $script:Funnel.hover = $true }
      for ($k = 0; $k -lt 4; $k++) {
        $t.heads[$k].BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation $(if ($k -eq $t.i) { 1 } else { 0.3 }), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(160)))))
        $t.highs[$k].BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation $(if ($k -eq $t.i) { 0.9 } else { 0 }), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(160)))))
      } })
    $hit.Add_MouseLeave({ param($s, $e) $t = $s.Tag
      if ($script:Funnel) { $script:Funnel.hover = $false }
      for ($k = 0; $k -lt 4; $k++) {
        $t.heads[$k].BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(200)))))
        $t.highs[$k].BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation 0, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(200)))))
      } })
    [void]$root.Children.Add($hit)
  }
  return @{ root = $root; nums = $nums; cv = $cv; W = $W; FH = $FH }
}

function Set-FunnelTab([int]$idx, [bool]$user) {
  $f = $script:Funnel
  if (-not $f -or $idx -eq $f.idx) { return }
  if ($user -and $f.auto) { $f.auto.Stop() }
  $new = $f.sets[$idx]
  $f.idx = $idx
  for ($k = 0; $k -lt $f.tabs.Count; $k++) {
    $f.tabs[$k].Foreground = Get-Brush $(if ($k -eq $idx) { '#F2F2F2' } else { '#6B6B6B' })
  }
  # Underline slides to the new tab.
  $tb = $f.tabs[$idx]
  $px = $tb.TranslatePoint((New-Object System.Windows.Point 0, 0), $f.tabRow).X
  $d = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(320))
  $ez = New-Object System.Windows.Media.Animation.CubicEase; $ez.EasingMode = 'EaseInOut'
  $ax = New-Object System.Windows.Media.Animation.DoubleAnimation $px, $d; $ax.EasingFunction = $ez
  $aw = New-Object System.Windows.Media.Animation.DoubleAnimation $tb.ActualWidth, $d; $aw.EasingFunction = $ez
  $f.uline.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $ax)
  $f.uline.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $aw)
  # New body: flash white, then the new colour; old body fades out underneath.
  $nb = New-FunnelBody $new.seg $script:FunnelThemes[$new.theme] $new.kind $true $true
  $nb.root.Opacity = 0
  [void]$f.host.Children.Add($nb.root)
  $fi = New-Object System.Windows.Media.Animation.DoubleAnimation 0, 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(200)))
  $fi.BeginTime = [TimeSpan]::FromMilliseconds(110)
  $nb.root.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fi)
  $prev = $f.body.root
  $fo = New-Object System.Windows.Media.Animation.DoubleAnimation 0, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(120)))
  $fo.Add_Completed({ try { if ($script:Funnel) { foreach ($c in @($script:Funnel.host.Children)) { if ($c -ne $script:Funnel.body.root) { $script:Funnel.host.Children.Remove($c) } } } } catch {} })
  $prev.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fo)
  $f.body = $nb
  Start-FunnelRoll $nb.nums @(0, 0, 0, 0) $new.seg $new.kind 650
  Start-FunnelRoll @($f.callNum) @(0) @(($new.seg | Measure-Object -Sum).Sum) $new.kind 650
  $f.callLbl.Text = $new.label; $f.callCap.Text = $new.cap
}

function New-StatsFunnel($s) {
  $sets = @(
    @{ name = 'Tokens'; seg = (Get-FunnelSegments $s.hours); kind = 'tok'; theme = 'sunset'; label = 'Tokens today'; cap = 'input + output + cache writes' },
    @{ name = 'Messages'; seg = (Get-FunnelSegments $s.mhours); kind = 'num'; theme = 'violet'; label = 'Messages today'; cap = ('{0} sessions, {1} projects' -f $s.sessions, $s.projects) },
    @{ name = 'Output'; seg = (Get-FunnelSegments $s.ohours); kind = 'tok'; theme = 'teal'; label = 'Output today'; cap = 'tokens Claude wrote' })
  $reveal = $script:StatsReveal; $script:StatsReveal = $false
  $wrap = New-Object System.Windows.Controls.StackPanel
  $wrap.Margin = '0,12,0,0'
  # Tabs row: tabs left, dot + range right, a hairline under it with the sliding underline.
  $row = New-Object System.Windows.Controls.DockPanel
  $rt = New-Object System.Windows.Controls.StackPanel; $rt.Orientation = 'Horizontal'; $rt.VerticalAlignment = 'Center'
  $yd = New-Object System.Windows.Shapes.Ellipse; $yd.Width = 5; $yd.Height = 5; $yd.Fill = Get-Brush '#FACC15'; $yd.Margin = '0,0,5,0'; $yd.VerticalAlignment = 'Center'
  [void]$rt.Children.Add($yd); [void]$rt.Children.Add((New-Text 'Today' 9 '#8A8A8A'))
  [System.Windows.Controls.DockPanel]::SetDock($rt, 'Right')
  [void]$row.Children.Add($rt)
  $tabRow = New-Object System.Windows.Controls.StackPanel; $tabRow.Orientation = 'Horizontal'
  $tabs = @()
  for ($k = 0; $k -lt 3; $k++) {
    $t = New-Text $sets[$k].name 11 $(if ($k -eq 0) { '#F2F2F2' } else { '#6B6B6B' }) 'SemiBold'
    $t.Margin = '0,0,14,8'; $t.Cursor = 'Hand'; $t.Tag = $k
    $t.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Set-FunnelTab ([int]$s.Tag) $true })
    [void]$tabRow.Children.Add($t); $tabs += $t
  }
  [void]$row.Children.Add($tabRow)
  [void]$wrap.Children.Add($row)
  $lineGrid = New-Object System.Windows.Controls.Grid
  $hair = New-Object System.Windows.Controls.Border; $hair.Height = 1; $hair.Background = Get-Brush '#1F1F1F'; $hair.VerticalAlignment = 'Bottom'
  [void]$lineGrid.Children.Add($hair)
  $ul = New-Object System.Windows.Controls.Border; $ul.Height = 2; $ul.Background = Get-Brush '#F2F2F2'; $ul.HorizontalAlignment = 'Left'; $ul.Width = 38
  $ul.RenderTransform = New-Object System.Windows.Media.TranslateTransform 0, 0
  [void]$lineGrid.Children.Add($ul)
  [void]$wrap.Children.Add($lineGrid)
  $hostGrid = New-Object System.Windows.Controls.Grid
  [void]$wrap.Children.Add($hostGrid)
  $body = New-FunnelBody $sets[0].seg $script:FunnelThemes['sunset'] 'tok' $reveal $false
  [void]$hostGrid.Children.Add($body.root)
  # Callout under the stream, like "Recovery rate 46.8%".
  $call = New-Object System.Windows.Controls.DockPanel; $call.Margin = '0,6,0,0'
  $tot = ($sets[0].seg | Measure-Object -Sum).Sum
  $cn = New-Text $(if ($reveal) { '0' } else { Format-FunnelNum $tot 'tok' }) 22 '#F2F2F2' 'SemiBold'; $cn.VerticalAlignment = 'Center'
  [System.Windows.Controls.DockPanel]::SetDock($cn, 'Right')
  [void]$call.Children.Add($cn)
  $cs = New-Object System.Windows.Controls.StackPanel; $cs.VerticalAlignment = 'Center'
  $cl = New-Text $sets[0].label 10 '#8A8A8A'; $cc = New-Text $sets[0].cap 9 '#555555'
  [void]$cs.Children.Add($cl); [void]$cs.Children.Add($cc)
  [void]$call.Children.Add($cs)
  [void]$wrap.Children.Add($call)
  if ($script:Funnel -and $script:Funnel.auto) { $script:Funnel.auto.Stop() }
  $script:Funnel = @{ sets = $sets; idx = 0; tabs = $tabs; tabRow = $tabRow; uline = $ul; host = $hostGrid; body = $body; callNum = $cn; callLbl = $cl; callCap = $cc; hover = $false; auto = $null }
  $tabs[0].Add_Loaded({ param($s, $e) try { $script:Funnel.uline.Width = $s.ActualWidth } catch {} })
  # Auto-cycle the tabs (the reference video's colour changes) until the user picks one or the card closes.
  $auto = New-Object System.Windows.Threading.DispatcherTimer
  $auto.Interval = [TimeSpan]::FromMilliseconds(3500)
  $auto.Add_Tick({ param($s, $e)
    $f = $script:Funnel
    if (-not $f -or -not $script:StatsPop -or -not $script:StatsPop.IsOpen) { $s.Stop(); return }
    if ($f.hover) { return }
    Set-FunnelTab (($f.idx + 1) % 3) $false })
  $script:Funnel.auto = $auto
  $auto.Start()
  if ($reveal) {
    $cv = $body.cv
    $clip = New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect 0, -14, 0, ($body.FH + 28))
    $cv.Clip = $clip
    $ra = New-Object System.Windows.Media.Animation.RectAnimation (New-Object System.Windows.Rect 0, -14, ($body.W + 14), ($body.FH + 28)), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(900)))
    $ez = New-Object System.Windows.Media.Animation.QuinticEase; $ez.EasingMode = 'EaseOut'; $ra.EasingFunction = $ez
    $ra.Add_Completed({ try { $cv.Clip = $null } catch {} }.GetNewClosure())
    $clip.BeginAnimation([System.Windows.Media.RectangleGeometry]::RectProperty, $ra)
    Start-FunnelRoll $body.nums @(0, 0, 0, 0) $sets[0].seg 'tok' 800
    Start-FunnelRoll @($cn) @(0) @($tot) 'tok' 800
  }
  return $wrap
}

# Usage bar (2026-12-11, copied from @kshvbgde's storage scanner, measured frame by frame):
# big number "of" a scale, a status line, one stacked bar of square dots split by session (each segment its own
# colour, tinted fill, rounded glowing outline; the unused rest is a faint grey dot track), then a legend.
# Opening sweeps the bar in left to right with a white glowing front while the number counts up and the status
# reads "Counting <session>"; hovering a segment lights it and dims the rest. Rescan replays the sweep.
$script:BarColors = @('3B82F6', '22C55E', 'EC4899', 'A855F7', '06B6D4', 'EAB308', 'F97316')

function New-DotBrush([string]$hex, [double]$pitch = 4, [double]$dot = 2.2) {
  $dr = New-Object System.Windows.Media.GeometryDrawing (Get-Brush $hex), $null, (New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect 0, 0, $dot, $dot))
  $b = New-Object System.Windows.Media.DrawingBrush $dr
  $b.TileMode = 'Tile'; $b.Stretch = 'None'
  $b.Viewport = New-Object System.Windows.Rect 0, 0, $pitch, $pitch; $b.ViewportUnits = 'Absolute'
  $b.Viewbox = New-Object System.Windows.Rect 0, 0, $pitch, $pitch; $b.ViewboxUnits = 'Absolute'
  return $b
}

function Get-NiceScale([double]$n) {
  foreach ($m in @(1e5, 1.5e5, 2e5, 3e5, 5e5, 7.5e5, 1e6, 1.5e6, 2e6, 3e6, 5e6, 7.5e6, 1e7, 1.5e7, 2e7, 3e7, 5e7, 7.5e7, 1e8, 1.5e8, 2e8, 3e8, 5e8, 7.5e8, 1e9)) { if ($n * 1.15 -le $m) { return $m } }
  return $n * 1.15
}

function Set-BarStatus($st, [string]$lead, [string]$rest, [string]$hex) {
  $st.dot.Visibility = $(if ($hex) { 'Visible' } else { 'Collapsed' })
  if ($hex) { $st.dot.Fill = Get-Brush ('#' + $hex) }
  $st.lead.Text = $lead; $st.rest.Text = $rest
}

function Start-BarSweep($b) {
  if ($b.timer) { $b.timer.Stop() }
  $b.front.Opacity = 1
  $tm = New-Object System.Windows.Threading.DispatcherTimer
  $tm.Interval = [TimeSpan]::FromMilliseconds(16)
  $tm.Tag = @{ b = $b; t0 = [DateTime]::Now; ms = 1700 }
  $tm.Add_Tick({ param($s, $e) $t = $s.Tag; $b = $t.b
    $p = [Math]::Min(([DateTime]::Now - $t.t0).TotalMilliseconds / $t.ms, 1); $q = 1 - [Math]::Pow(1 - $p, 3)
    $x = $b.used * $q
    $b.clip.Rect = New-Object System.Windows.Rect 0, 0, ([Math]::Max($x, 0.01)), $b.H
    [System.Windows.Controls.Canvas]::SetLeft($b.front, $x - 5)
    $b.num.Text = Format-Tok ($b.total * $q)
    $cur = $null; foreach ($sg in $b.segs) { if ($x -ge $sg.x0) { $cur = $sg } }
    if ($cur -and $p -lt 1) { Set-BarStatus $b.st 'Counting' $cur.title $null }
    if ($p -ge 1) {
      $s.Stop()
      $b.front.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation 0, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(350)))))
      Set-BarStatus $b.st $b.doneLead $b.doneRest $null
    } })
  $b.timer = $tm
  $tm.Start()
}

function New-UsageBar($s) {
  $W = 238; $H = 26
  $parts = @($s.parts | Where-Object { $_ })
  $total = [double]$s.tokens
  $scale = Get-NiceScale $total
  $wrap = New-Object System.Windows.Controls.StackPanel; $wrap.Margin = '0,10,0,0'
  # Header: big number + "of <scale> today", Rescan on the right.
  $hd = New-Object System.Windows.Controls.DockPanel
  $rs = New-Text 'Rescan' 10 '#6B6B6B'; $rs.Cursor = 'Hand'; $rs.VerticalAlignment = 'Center'
  [System.Windows.Controls.DockPanel]::SetDock($rs, 'Right'); [void]$hd.Children.Add($rs)
  $np = New-Object System.Windows.Controls.StackPanel; $np.Orientation = 'Horizontal'
  $num = New-Text '0' 22 '#F2F2F2' 'SemiBold'
  $of = New-Text ('of ' + (Format-Tok $scale) + ' tokens today') 10 '#8A8A8A'; $of.VerticalAlignment = 'Bottom'; $of.Margin = '6,0,0,4'
  [void]$np.Children.Add($num); [void]$np.Children.Add($of); [void]$hd.Children.Add($np)
  [void]$wrap.Children.Add($hd)
  # Status line: dot (on hover), lead, mono detail.
  $sl = New-Object System.Windows.Controls.StackPanel; $sl.Orientation = 'Horizontal'; $sl.Margin = '0,3,0,9'
  $sd = New-Object System.Windows.Shapes.Rectangle; $sd.Width = 7; $sd.Height = 7; $sd.RadiusX = 2; $sd.RadiusY = 2; $sd.Margin = '0,0,6,0'; $sd.VerticalAlignment = 'Center'; $sd.Visibility = 'Collapsed'
  $sld = New-Text '' 10 '#D4D4D4' 'SemiBold'
  $slr = New-Mono '' 9.5 '#6B6B6B'; $slr.Margin = '6,1,0,0'; $slr.TextTrimming = 'CharacterEllipsis'; $slr.MaxWidth = 170
  [void]$sl.Children.Add($sd); [void]$sl.Children.Add($sld); [void]$sl.Children.Add($slr)
  [void]$wrap.Children.Add($sl)
  # The bar.
  $bar = New-Object System.Windows.Controls.Grid; $bar.Height = $H; $bar.Width = $W; $bar.HorizontalAlignment = 'Left'
  $track = New-Object System.Windows.Controls.Border; $track.CornerRadius = 4; $track.BorderBrush = Get-Brush '#1E1E1E'; $track.BorderThickness = 1
  $track.Background = New-DotBrush '#1C1C1C'
  [void]$bar.Children.Add($track)
  $cv = New-Object System.Windows.Controls.Canvas; $cv.Width = $W; $cv.Height = $H; $cv.HorizontalAlignment = 'Left'
  $clip = New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect 0, 0, 0.01, $H)
  $cv.Clip = $clip
  [void]$bar.Children.Add($cv)
  $segs = @(); $x = 0.0
  for ($i = 0; $i -lt $parts.Count; $i++) {
    $pt = $parts[$i]; $hex = $script:BarColors[$i % $script:BarColors.Count]
    $sw = [Math]::Max(4, $W * [double]$pt.tokens / $scale)
    $g = New-Object System.Windows.Controls.Grid; $g.Width = $sw; $g.Height = $H
    $bg = New-Object System.Windows.Controls.Border; $bg.CornerRadius = 4; $bg.Background = Get-Brush ('#26' + $hex)
    [void]$g.Children.Add($bg)
    $dots = New-Object System.Windows.Controls.Border; $dots.CornerRadius = 4; $dots.Background = New-DotBrush ('#' + $hex); $dots.Margin = '2'; $dots.Opacity = 0.85
    [void]$g.Children.Add($dots)
    $ol = New-Object System.Windows.Controls.Border; $ol.CornerRadius = 4; $ol.BorderBrush = Get-Brush ('#' + $hex); $ol.BorderThickness = 1.2
    $gl = New-Object System.Windows.Media.Effects.DropShadowEffect; $gl.ShadowDepth = 0; $gl.BlurRadius = 8; $gl.Opacity = 0.7; $gl.Color = [System.Windows.Media.ColorConverter]::ConvertFromString('#' + $hex)
    $ol.Effect = $gl
    [void]$g.Children.Add($ol)
    $g.Background = [System.Windows.Media.Brushes]::Transparent
    [System.Windows.Controls.Canvas]::SetLeft($g, $x)
    [void]$cv.Children.Add($g)
    $segs += @{ x0 = $x; el = $g; hex = $hex; title = [string]$pt.title; info = ('{0}  {1} msgs{2}' -f (Format-Tok $pt.tokens), $pt.msgs, $(if ($pt.ago) { ', ' + $pt.ago } else { '' })) }
    $x += $sw
  }
  # The white glowing front that leads the sweep.
  $front = New-Object System.Windows.Shapes.Rectangle; $front.Width = 6; $front.Height = $H
  $front.Fill = New-DotBrush '#FFFFFF' 3 2; $front.Opacity = 0
  $fg = New-Object System.Windows.Media.Effects.DropShadowEffect; $fg.ShadowDepth = 0; $fg.BlurRadius = 12; $fg.Opacity = 1; $fg.Color = [System.Windows.Media.Colors]::White
  $front.Effect = $fg
  $fc = New-Object System.Windows.Controls.Canvas; $fc.Width = $W; $fc.Height = $H; $fc.HorizontalAlignment = 'Left'; $fc.IsHitTestVisible = $false
  [void]$fc.Children.Add($front); [void]$bar.Children.Add($fc)
  [void]$wrap.Children.Add($bar)
  $st = @{ dot = $sd; lead = $sld; rest = $slr }
  $doneRest = ('{0} sessions, {1} msgs' -f $s.sessions, $s.msgs)
  $b = @{ used = $x; total = $total; H = $H; clip = $clip; front = $front; num = $num; segs = $segs; st = $st; doneLead = 'Today'; doneRest = $doneRest; timer = $null }
  # Hover: light this segment, dim the others, show its details.
  foreach ($sg in $segs) {
    $sg.el.Tag = @{ me = $sg; b = $b }
    $sg.el.Add_MouseEnter({ param($o, $e) $t = $o.Tag
      foreach ($k in $t.b.segs) { $k.el.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation $(if ($k -eq $t.me) { 1 } else { 0.3 }), (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(180))))) }
      Set-BarStatus $t.b.st $t.me.title $t.me.info $t.me.hex })
    $sg.el.Add_MouseLeave({ param($o, $e) $t = $o.Tag
      foreach ($k in $t.b.segs) { $k.el.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Object System.Windows.Media.Animation.DoubleAnimation 1, (New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds(220))))) }
      Set-BarStatus $t.b.st $t.b.doneLead $t.b.doneRest $null })
  }
  $rs.Tag = $b
  $rs.Add_PreviewMouseLeftButtonUp({ param($o, $e) $e.Handled = $true; Start-BarSweep $o.Tag })
  # Legend: two columns, colour square, title, tokens.
  $lg = New-Object System.Windows.Controls.Grid; $lg.Margin = '0,10,0,0'
  [void]$lg.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition)); [void]$lg.ColumnDefinitions.Add((New-Object System.Windows.Controls.ColumnDefinition))
  $rows = [Math]::Ceiling($parts.Count / 2)
  for ($r = 0; $r -lt $rows; $r++) { $rd = New-Object System.Windows.Controls.RowDefinition; $rd.Height = 'Auto'; [void]$lg.RowDefinitions.Add($rd) }
  for ($i = 0; $i -lt $parts.Count; $i++) {
    $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = $(if ($i % 2 -eq 0) { '0,0,8,6' } else { '8,0,0,6' })
    $sq = New-Object System.Windows.Shapes.Rectangle; $sq.Width = 8; $sq.Height = 8; $sq.RadiusX = 2; $sq.RadiusY = 2; $sq.Fill = Get-Brush ('#' + $segs[$i].hex); $sq.Margin = '0,0,6,0'; $sq.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($sq, 'Left'); [void]$row.Children.Add($sq)
    $tv = New-Text (Format-Tok $parts[$i].tokens) 10 '#8A8A8A'; [System.Windows.Controls.DockPanel]::SetDock($tv, 'Right'); [void]$row.Children.Add($tv)
    $tn = New-Text ([string]$parts[$i].title) 10 '#D4D4D4'; $tn.TextTrimming = 'CharacterEllipsis'; $tn.Margin = '0,0,6,0'
    [void]$row.Children.Add($tn)
    [System.Windows.Controls.Grid]::SetRow($row, [Math]::Floor($i / 2)); [System.Windows.Controls.Grid]::SetColumn($row, $i % 2)
    [void]$lg.Children.Add($row)
  }
  if ($parts.Count -eq 0) { [void]$lg.Children.Add((New-Text 'No tokens yet today' 10 '#6B6B6B')) }
  [void]$wrap.Children.Add($lg)
  # Sweep on first open; a data refresh shows the finished bar at once.
  $reveal = $script:StatsReveal; $script:StatsReveal = $false
  if ($reveal) { Set-BarStatus $st 'Counting' '' $null; Start-BarSweep $b }
  else { $clip.Rect = New-Object System.Windows.Rect 0, 0, $W, $H; $num.Text = Format-Tok $total; Set-BarStatus $st $b.doneLead $b.doneRest $null }
  return $wrap
}

function New-StatCell([string]$value, [string]$label, [string]$color = '#34D399') {
  $sp = New-Object System.Windows.Controls.StackPanel
  $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'
  $d = New-Object System.Windows.Shapes.Ellipse; $d.Width = 6; $d.Height = 6; $d.Fill = Get-Brush $color; $d.Margin = '0,0,6,0'; $d.VerticalAlignment = 'Center'
  [void]$row.Children.Add($d)
  [void]$row.Children.Add((New-Text $label 9 '#9A9A9A'))
  [void]$sp.Children.Add($row)
  $n = New-Text $value 18 '#F2F2F2' 'SemiBold'; $n.Margin = '0,2,0,0'
  [void]$sp.Children.Add($n)
  return $sp
}

function Get-ShortModel([string]$m) {
  if (-not $m -or $m -like '<*') { return '' }
  return ($m -replace '^claude-', '')
}

function New-StatsMenuRow([string]$glyph, [string]$text, [scriptblock]$act) {
  $r = New-Object System.Windows.Controls.Border
  $r.Padding = '2,6'; $r.Cursor = 'Hand'; $r.Background = [System.Windows.Media.Brushes]::Transparent; $r.Tag = $act
  $d = New-Object System.Windows.Controls.DockPanel
  $g = New-Text $glyph 13 '#8D8D8D'; $g.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $g.Width = 24; $g.VerticalAlignment = 'Center'
  [void]$d.Children.Add($g); [void]$d.Children.Add((New-Text $text 12 '#EEEEEE'))
  $r.Child = $d
  $r.Add_MouseEnter({ param($s, $e) $s.Background = Get-Brush '#1E1E1E' })
  $r.Add_MouseLeave({ param($s, $e) $s.Background = [System.Windows.Media.Brushes]::Transparent })
  $r.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Close-StatsCard; try { & $s.Tag } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) stats menu failed: $_" } })
  return $r
}

# One meter row: label on the left, value on the right, a thin bar under it. Frac is 0..1 (how full the bar is).
$script:MeterPalettes = @{
  '5-hour limit'        = @('22D3EE', '3B82F6', '8B5CF6')
  'Weekly - all models' = @('EC4899', 'A855F7', '6366F1')
  'Higgsfield team'     = @('34D399', '14B8A6', '06B6D4')
  'Higgsfield you'      = @('F472B6', 'C084FC', '60A5FA')
  'Kie.ai'              = @('FACC15', 'FB923C', 'F43F5E')
  'ElevenLabs'          = @('E5E7EB', '94A3B8', '475569')
}

function New-Meter([string]$label, [string]$value, [double]$frac, [string]$color, [string]$note = '') {
  $g = New-Object System.Windows.Controls.StackPanel; $g.Margin = '0,0,0,11'
  $row = New-Object System.Windows.Controls.DockPanel
  $v = New-Text $value 11 '#F2F2F2' 'SemiBold'
  [System.Windows.Controls.DockPanel]::SetDock($v, 'Right')
  [void]$row.Children.Add($v)
  if ($note) {
    $n = New-Text $note 9 '#6B6B6B'; $n.Margin = '0,0,10,0'; $n.VerticalAlignment = 'Center'
    [System.Windows.Controls.DockPanel]::SetDock($n, 'Right')
    [void]$row.Children.Add($n)
  }
  [void]$row.Children.Add((New-Text $label 11 '#DADADA'))
  [void]$g.Children.Add($row)
  $frac = [Math]::Max([Math]::Min($frac, 1), 0)
  $tk = New-Object System.Windows.Controls.Border; $tk.Height = 4; $tk.Margin = '0,5,0,0'; $tk.Background = Get-Brush '#242424'; $tk.CornerRadius = 2
  $gr = New-Object System.Windows.Controls.Grid
  $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength $frac, 'Star'
  $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = New-Object System.Windows.GridLength (1 - $frac), 'Star'
  [void]$gr.ColumnDefinitions.Add($c1); [void]$gr.ColumnDefinitions.Add($c2)
  # Each meter has its own moving gradient (user 2026-12-11: "ibang color, gradient, nag iiba colors");
  # a red or yellow warning colour still wins.
  $pal = $script:MeterPalettes[$label]
  if (-not $pal) { $pal = @('8B5CF6', 'EC4899', '22D3EE') }
  if ($color -eq '#F87171') { $pal = @('F87171', 'F43F5E', 'FB923C') } elseif ($color -eq '#FBBF24') { $pal = @('FBBF24', 'F97316', 'FDE047') }
  $gb = New-Object System.Windows.Media.LinearGradientBrush
  $gb.StartPoint = New-Object System.Windows.Point 0, 0; $gb.EndPoint = New-Object System.Windows.Point 0.5, 0
  $gb.SpreadMethod = 'Reflect'
  for ($k = 0; $k -lt 3; $k++) { [void]$gb.GradientStops.Add((New-Object System.Windows.Media.GradientStop ([System.Windows.Media.ColorConverter]::ConvertFromString('#' + $pal[$k])), ($k / 2))) }
  $tt = New-Object System.Windows.Media.TranslateTransform; $gb.RelativeTransform = $tt
  $an = New-Object System.Windows.Media.Animation.DoubleAnimation 0, 1, (New-Object System.Windows.Duration ([TimeSpan]::FromSeconds(3.2)))
  $an.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
  [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 30)
  $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $an)
  $f = New-Object System.Windows.Controls.Border; $f.Background = $gb; $f.CornerRadius = 2
  $glow = New-Object System.Windows.Media.Effects.DropShadowEffect; $glow.ShadowDepth = 0; $glow.BlurRadius = 8; $glow.Opacity = 0.65
  $glow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString('#' + $pal[1]); $f.Effect = $glow
  [System.Windows.Controls.Grid]::SetColumn($f, 0); [void]$gr.Children.Add($f)
  $tk.Child = $gr
  [void]$g.Children.Add($tk)
  return $g
}

function New-SectionTitle([string]$text) {
  $t = New-Mono $text 9 '#6B6B6B'; $t.Margin = '0,16,0,9'
  return $t
}

# Card background: near black with a faint dot grid, as in the reference.
function New-CardDots {
  $grp = New-Object System.Windows.Media.DrawingGroup
  [void]$grp.Children.Add((New-Object System.Windows.Media.GeometryDrawing (Get-Brush '#0B0B0B'), $null, (New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect 0, 0, 9, 9))))
  [void]$grp.Children.Add((New-Object System.Windows.Media.GeometryDrawing (Get-Brush '#191919'), $null, (New-Object System.Windows.Media.RectangleGeometry (New-Object System.Windows.Rect 4, 4, 1, 1))))
  $b = New-Object System.Windows.Media.DrawingBrush $grp
  $b.TileMode = 'Tile'; $b.Stretch = 'None'
  $b.Viewport = New-Object System.Windows.Rect 0, 0, 9, 9; $b.ViewportUnits = 'Absolute'
  $b.Viewbox = New-Object System.Windows.Rect 0, 0, 9, 9; $b.ViewboxUnits = 'Absolute'
  return $b
}

function Build-StatsCardInner([bool]$menu = $false) {
  $s = $null
  try { if (Test-Path -LiteralPath $script:StatsFile) { $s = Get-Content -LiteralPath $script:StatsFile -Raw | ConvertFrom-Json } } catch {}
  $box = New-Object System.Windows.Controls.Border
  $box.Width = 272; $box.Background = Get-Brush '#0F0F0F'; $box.BorderBrush = Get-Brush '#2A2A2A'; $box.BorderThickness = 1; $box.Padding = '16,14,16,10'
  $sp = New-Object System.Windows.Controls.StackPanel
  $box.Child = $sp
  [void]$sp.Children.Add((New-Mono 'CLAUDE DECK' 11 '#EEEEEE' 'Bold'))
  if (-not $s) {
    $w = New-Text 'Reading your sessions...' 11 '#8D8D8D'; $w.Margin = '0,12,0,6'
    [void]$sp.Children.Add($w)
    return $box
  }
  # Today: four numbers and the day's curve (user 2026-12-11: "balik sa green stats").
  $grid = New-Object System.Windows.Controls.Primitives.UniformGrid
  $grid.Columns = 4; $grid.Margin = '0,14,0,0'
  [void]$grid.Children.Add((New-StatCell ([string]$s.sessions) 'Sessions' '#9A9A9A'))
  [void]$grid.Children.Add((New-StatCell ([string]$s.projects) 'Projects' '#34D399'))
  [void]$grid.Children.Add((New-StatCell (Format-Tok $s.tokens) 'Tokens' '#FBBF24'))
  [void]$grid.Children.Add((New-StatCell (Format-Tok $s.msgs) 'Messages' '#38BDF8'))
  [void]$sp.Children.Add($grid)
  [void]$sp.Children.Add((New-StatsGraph $s.hours))

  # Limits: every bar is "how much is used" for Claude, "how much is left" for Higgsfield.
  $lh = New-Object System.Windows.Controls.DockPanel
  $lt = New-SectionTitle 'LIMITS'
  $rf = New-Text $(if ($script:LimitAsked) { $script:LimitAsked } else { 'refresh' }) 10 '#8D8D8D'
  $rf.Cursor = 'Hand'; $rf.Margin = '0,16,0,9'; $rf.ToolTip = 'Tokens and Higgsfield now; plan % from a free Claude chat'
  [System.Windows.Controls.DockPanel]::SetDock($rf, 'Right')
  $rf.Add_MouseEnter({ param($s, $e) $s.Foreground = Get-Brush '#EEEEEE' })
  $rf.Add_MouseLeave({ param($s, $e) $s.Foreground = Get-Brush '#8D8D8D' })
  $rf.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $s.Text = (Invoke-LimitRefresh) })
  [void]$lh.Children.Add($rf); [void]$lh.Children.Add($lt)
  [void]$sp.Children.Add($lh)
  $pu = $null
  try { $pf = Join-Path $Here 'plan_usage.json'; if (Test-Path -LiteralPath $pf) { $pu = Get-Content -LiteralPath $pf -Raw | ConvertFrom-Json } } catch {}
  if ($pu -and @($pu.windows).Count -gt 0) {
    foreach ($w in @($pu.windows)) {
      $rs = ([datetime]$w.resetsAt).ToLocalTime()
      $over = $rs -lt (Get-Date)
      $fmt = $(if ($rs -lt (Get-Date).AddHours(30)) { 'ddd h:mm tt' } else { 'MMM d' })
      $pc = $(if ($over) { 0 } else { [double]$w.percent / 100 })
      $col = $(if ($pc -ge 0.9) { '#F87171' } elseif ($pc -ge 0.7) { '#FBBF24' } else { '#3B82F6' })
      [void]$sp.Children.Add((New-Meter ([string]$w.label) $(if ($over) { '-' } else { ([string]$w.percent + '%') }) $pc $col ('resets ' + $rs.ToString($fmt))))
    }
  }
  if ($s.higgs -and $null -ne $s.higgs.spent) {
    $hg = $s.higgs
    if ($null -ne $hg.pool) {
      [void]$sp.Children.Add((New-Meter 'Higgsfield team' (('{0:N0}' -f [double]$hg.pool)) ([double]$hg.pool / [double]$hg.pool_limit) '#60A5FA' 'this month'))
    }
    $lf = [double]$hg.left / [double]$hg.limit
    $hcol = $(if ($lf -ge 0.5) { '#A78BFA' } elseif ($lf -ge 0.2) { '#FBBF24' } else { '#F87171' })
    [void]$sp.Children.Add((New-Meter 'Higgsfield you' ((('{0:N2}' -f [double]$hg.left).TrimEnd('0').TrimEnd('.')) + ' left') $lf $hcol ('resets ' + [string]$hg.resets)))
  }
  # Other AI credits (Kie.ai, ElevenLabs): one row per key found in keys.json, from deck_stats.py.
  foreach ($ai in @($s.ai)) {
    if (-not $ai) { continue }
    $af = [double]$ai.frac
    $acol = $(if ($null -eq $ai.left) { '#6B6B6B' } elseif ($af -ge 0.5) { '#34D399' } elseif ($af -ge 0.2) { '#FBBF24' } else { '#F87171' })
    $av = $(if ($null -eq $ai.left) { '-' } else { ('{0:N0}' -f [double]$ai.left) + ' left' })
    [void]$sp.Children.Add((New-Meter ([string]$ai.label) $av $af $acol ([string]$ai.note)))
  }

  # Now: the live session, as a plain row.
  if ($s.active) {
    $a = $s.active
    [void]$sp.Children.Add((New-SectionTitle 'NOW'))
    $row = New-Object System.Windows.Controls.DockPanel
    $pulse = New-Object System.Windows.Shapes.Ellipse
    $pulse.Width = 6; $pulse.Height = 6; $pulse.Fill = Get-Brush '#22C55E'; $pulse.Margin = '0,0,8,0'; $pulse.VerticalAlignment = 'Center'
    [void]$row.Children.Add($pulse)
    $md = New-Mono (Get-ShortModel $a.model) 9 '#6B6B6B'
    [System.Windows.Controls.DockPanel]::SetDock($md, 'Right')
    [void]$row.Children.Insert(0, $md)
    $nm = New-Text ([string]$a.title) 12 '#F2F2F2' 'SemiBold'; $nm.TextTrimming = 'CharacterEllipsis'
    [void]$row.Children.Add($nm)
    [void]$sp.Children.Add($row)
  }
  if (@($s.recent).Count -gt 0) {
    [void]$sp.Children.Add((New-SectionTitle 'RECENT'))
    foreach ($r in @($s.recent)) {
      $dp = New-Object System.Windows.Controls.DockPanel; $dp.Margin = '0,0,0,7'
      $ag = New-Text ([string]$r.ago) 10 '#5D5D5D'
      [System.Windows.Controls.DockPanel]::SetDock($ag, 'Right')
      [void]$dp.Children.Add($ag)
      $tt = New-Text ([string]$r.title) 11 '#CFCFCF'; $tt.TextTrimming = 'CharacterEllipsis'
      [void]$dp.Children.Add($tt)
      [void]$sp.Children.Add($dp)
    }
  }
  if ($menu) {
    $ru = New-Rule; $ru.Margin = '0,8,0,4'
    [void]$sp.Children.Add($ru)
    [void]$sp.Children.Add((New-StatsMenuRow ([string][char]0xE80F) 'Dashboard' { Show-Home }))
    [void]$sp.Children.Add((New-StatsMenuRow ([string][char]0xE7E8) 'Quit Claude Deck' { $window.Close() }))
  }
  return $box
}

# The "something went wrong" panel (style from the 21st.dev error screen): pixel ?! mark, plain message, Try again and
# Go to dashboard, and an expandable error id that is also written to ClaudeDeck.log.
function New-ErrButton([string]$text, [bool]$primary, [scriptblock]$act) {
  $b = New-Object System.Windows.Controls.Border
  $b.Padding = '12,6'; $b.Cursor = 'Hand'; $b.Margin = '0,0,6,0'; $b.CornerRadius = '8'; $b.BorderThickness = 1
  $b.Background = Get-Brush $(if ($primary) { '#F2F2F2' } else { '#1A1A1A' })
  $b.BorderBrush = Get-Brush $(if ($primary) { '#F2F2F2' } else { '#333333' })
  $b.Child = New-Text $text 11 $(if ($primary) { '#111111' } else { '#EEEEEE' }) 'SemiBold'
  $b.Tag = $act
  $b.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { & $s.Tag } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) error panel action failed: $_" } })
  return $b
}

function Build-StatsError($err, [bool]$menu = $false) {
  $id = 'err_' + (-join ((48..57) + (97..122) | Get-Random -Count 7 | ForEach-Object { [char]$_ }))
  $msg = [string]$err
  try { Add-Content -Path $Log -Value "$(Get-Date -Format s) stats card failed ($id): $msg" } catch {}
  $box = New-Object System.Windows.Controls.Border
  $box.Width = 272; $box.Background = Get-Brush '#0F0F0F'; $box.BorderBrush = Get-Brush '#2A2A2A'; $box.BorderThickness = 1; $box.Padding = '16,18,16,14'
  $sp = New-Object System.Windows.Controls.StackPanel; $sp.HorizontalAlignment = 'Center'
  $box.Child = $sp
  # Pixel mark: a white ?! with grey dust around it.
  $rows = @('.1111.', '1....1', '.....1', '....1.', '...1..', '......', '...1..')
  $bang = @('11', '11', '11', '11', '11', '..', '11')
  $cv = New-Object System.Windows.Controls.Canvas; $cv.Width = 104; $cv.Height = 44; $cv.HorizontalAlignment = 'Center'
  $px = 5
  $dust = @(@(2,1),@(5,0),@(9,2),@(1,4),@(14,1),@(17,3),@(19,5),@(0,7),@(12,6),@(16,8),@(3,8),@(20,1),@(7,7),@(18,7))
  foreach ($d in $dust) { $q = New-Object System.Windows.Shapes.Rectangle; $q.Width = 3; $q.Height = 3; $q.Fill = Get-Brush '#4A4A4A'; [System.Windows.Controls.Canvas]::SetLeft($q, $d[0] * 5); [System.Windows.Controls.Canvas]::SetTop($q, $d[1] * 4 + 2); [void]$cv.Children.Add($q) }
  for ($y = 0; $y -lt 7; $y++) {
    for ($x = 0; $x -lt 6; $x++) { if ($rows[$y][$x] -eq '1') { $q = New-Object System.Windows.Shapes.Rectangle; $q.Width = $px; $q.Height = $px; $q.Fill = [System.Windows.Media.Brushes]::White; [System.Windows.Controls.Canvas]::SetLeft($q, 28 + $x * $px); [System.Windows.Controls.Canvas]::SetTop($q, 4 + $y * $px); [void]$cv.Children.Add($q) } }
    for ($x = 0; $x -lt 2; $x++) { if ($bang[$y][$x] -eq '1') { $q = New-Object System.Windows.Shapes.Rectangle; $q.Width = $px; $q.Height = $px; $q.Fill = [System.Windows.Media.Brushes]::White; [System.Windows.Controls.Canvas]::SetLeft($q, 64 + $x * $px); [System.Windows.Controls.Canvas]::SetTop($q, 4 + $y * $px); [void]$cv.Children.Add($q) } }
  }
  [void]$sp.Children.Add($cv)
  $h = New-Text 'Something went wrong' 14 '#F2F2F2' 'SemiBold'; $h.HorizontalAlignment = 'Center'; $h.Margin = '0,12,0,0'
  [void]$sp.Children.Add($h)
  $m = New-Text 'We could not load your stats. Your data is safe, and the error was logged.' 10 '#8D8D8D'; $m.TextWrapping = 'Wrap'; $m.TextAlignment = 'Center'; $m.Margin = '0,6,0,0'; $m.Width = 220
  [void]$sp.Children.Add($m)
  $btns = New-Object System.Windows.Controls.StackPanel; $btns.Orientation = 'Horizontal'; $btns.HorizontalAlignment = 'Center'; $btns.Margin = '0,14,0,0'
  $again = { if ($script:StatsPop -and $script:StatsPop.IsOpen -and $script:StatsPop.Child) { $script:StatsPop.Child.Child = Build-StatsCard $script:StatsMenu } }
  [void]$btns.Children.Add((New-ErrButton 'Try again' $true $again))
  [void]$btns.Children.Add((New-ErrButton 'Go to dashboard' $false { Close-StatsCard; Show-Home }))
  [void]$sp.Children.Add($btns)
  # Error details: closed by default, click the row to open; the copy glyph puts id + message on the clipboard.
  $det = New-Object System.Windows.Controls.Border
  $det.Margin = '0,14,0,0'; $det.Padding = '10,7'; $det.BorderBrush = Get-Brush '#2A2A2A'; $det.BorderThickness = 1; $det.CornerRadius = '8'; $det.Cursor = 'Hand'; $det.Width = 240
  $dsp = New-Object System.Windows.Controls.StackPanel
  $drow = New-Object System.Windows.Controls.DockPanel
  $cp = New-Text ([string][char]0xE8C8) 11 '#8D8D8D'; $cp.FontFamily = New-Object System.Windows.Media.FontFamily 'Segoe MDL2 Assets'; $cp.Tag = "$id`n$msg"
  [System.Windows.Controls.DockPanel]::SetDock($cp, 'Right')
  $cp.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { [System.Windows.Clipboard]::SetText([string]$s.Tag); $s.Text = [string][char]0xE73E } catch {} })
  [void]$drow.Children.Add($cp)
  $idt = New-Mono $id 9 '#8D8D8D'; $idt.Margin = '0,0,10,0'; $idt.VerticalAlignment = 'Center'
  [System.Windows.Controls.DockPanel]::SetDock($idt, 'Right')
  [void]$drow.Children.Add($idt)
  [void]$drow.Children.Add((New-Text 'Error details' 11 '#EEEEEE' 'SemiBold'))
  [void]$dsp.Children.Add($drow)
  $body = New-Text $(if ($msg.Length -gt 300) { $msg.Substring(0, 300) + '...' } else { $msg }) 9 '#8D8D8D'
  $body.TextWrapping = 'Wrap'; $body.Margin = '0,8,0,0'; $body.Visibility = 'Collapsed'
  [void]$dsp.Children.Add($body)
  $det.Child = $dsp; $det.Tag = $body
  $det.Add_PreviewMouseLeftButtonUp({ param($s, $e) $s.Tag.Visibility = $(if ($s.Tag.Visibility -eq 'Visible') { 'Collapsed' } else { 'Visible' }) })
  [void]$sp.Children.Add($det)
  if ($menu) {
    $ru = New-Rule; $ru.Margin = '0,12,0,4'; $ru.Width = 240
    [void]$sp.Children.Add($ru)
    [void]$sp.Children.Add((New-StatsMenuRow ([string][char]0xE7E8) 'Quit Claude Deck' { $window.Close() }))
  }
  return $box
}

# Whatever goes wrong while drawing the card, the user gets the panel above instead of a blank popup.
function Build-StatsCard([bool]$menu = $false) {
  try { return (Build-StatsCardInner $menu) } catch { return (Build-StatsError $_ $menu) }
}

$script:StatsClosing = $false
$script:StatsMenu = $false

# Both directions are animated: opening fades and settles in (a quintic ease-out), closing eases out faster.
function Start-StatsAnim($wrap, [bool]$open) {
  $ms = $(if ($open) { 220 } else { 130 })
  $ease = $(if ($open) { New-Object System.Windows.Media.Animation.QuinticEase } else { New-Object System.Windows.Media.Animation.CubicEase })
  $ease.EasingMode = $(if ($open) { 'EaseOut' } else { 'EaseIn' })
  $dur = New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms))
  $tg = $wrap.RenderTransform
  $pairs = @(
    @($wrap, [System.Windows.UIElement]::OpacityProperty, $(if ($open) { 0 } else { 1 }), $(if ($open) { 1 } else { 0 })),
    @($tg.Children[0], [System.Windows.Media.ScaleTransform]::ScaleXProperty, $(if ($open) { 0.96 } else { 1 }), $(if ($open) { 1 } else { 0.97 })),
    @($tg.Children[0], [System.Windows.Media.ScaleTransform]::ScaleYProperty, $(if ($open) { 0.96 } else { 1 }), $(if ($open) { 1 } else { 0.97 })),
    @($tg.Children[1], [System.Windows.Media.TranslateTransform]::YProperty, $(if ($open) { 8 } else { 0 }), $(if ($open) { 0 } else { 4 })))
  $first = $true
  foreach ($p in $pairs) {
    $an = New-Object System.Windows.Media.Animation.DoubleAnimation
    $an.From = $p[2]; $an.To = $p[3]; $an.Duration = $dur; $an.EasingFunction = $ease
    [System.Windows.Media.Animation.Timeline]::SetDesiredFrameRate($an, 60)
    if ($first -and -not $open) { $an.Add_Completed({ try { if ($script:StatsPop) { $script:StatsPop.IsOpen = $false } } catch {}; $script:StatsClosing = $false }) }
    $first = $false
    $p[0].BeginAnimation($p[1], $an)
  }
}

function Close-StatsCard {
  $pop = $script:StatsPop
  if (-not $pop -or -not $pop.IsOpen -or $script:StatsClosing) { return }
  $script:StatsClosing = $true
  try { [System.Windows.Input.Mouse]::Capture($null) } catch {}
  Start-StatsAnim $pop.Child $false
}

function Show-StatsCard($target = $null, [string]$placement = 'Right', [bool]$menu = $false) {
  if ($script:StatsPop -and $script:StatsPop.IsOpen) { Close-StatsCard; return }
  if (-not $target) { $target = $hw.NavStats }
  $script:StatsMenu = $menu; $script:StatsClosing = $false
  $script:StatsReveal = $true
  $pop = New-Object System.Windows.Controls.Primitives.Popup
  $pop.AllowsTransparency = $true
  $pop.PlacementTarget = $target; $pop.Placement = $placement; $pop.StaysOpen = $true
  $pop.HorizontalOffset = $(if ($placement -eq 'Left') { -8 } else { 8 })
  # The wrapper is what animates and what holds the mouse; a refresh swaps only its child.
  $wrap = New-Object System.Windows.Controls.Border
  $wrap.Padding = '0'
  $wrap.RenderTransformOrigin = New-Object System.Windows.Point 0.5, 0.5
  $tg = New-Object System.Windows.Media.TransformGroup
  [void]$tg.Children.Add((New-Object System.Windows.Media.ScaleTransform 0.96, 0.96))
  [void]$tg.Children.Add((New-Object System.Windows.Media.TranslateTransform 0, 8))
  $wrap.RenderTransform = $tg; $wrap.Opacity = 0
  $wrap.Child = Build-StatsCard $menu
  $pop.Child = $wrap
  $script:StatsPop = $pop
  $pop.IsOpen = $true
  Start-StatsAnim $wrap $true
  # Outside click (or losing the mouse) closes it, with the closing animation.
  $wrap.Add_PreviewMouseDown({ param($s, $e) $p = $e.GetPosition($s); if ($p.X -lt 0 -or $p.Y -lt 0 -or $p.X -gt $s.ActualWidth -or $p.Y -gt $s.ActualHeight) { Close-StatsCard } })
  $wrap.Add_LostMouseCapture({ param($s, $e) if (-not $script:StatsClosing) { Close-StatsCard } })
  $captured = $false
  try { $captured = [System.Windows.Input.Mouse]::Capture($wrap, [System.Windows.Input.CaptureMode]::SubTree) } catch {}
  if (-not $captured) { $pop.StaysOpen = $false }
  # Fresh numbers: all four limit rows together (user, 2026-12-14). Plan numbers over 15 min old -> the full
  # refresh (stats script + a free chat writes plan_usage.json); otherwise just the stats script.
  $stale = $true
  try { $pu0 = Get-Content -LiteralPath (Join-Path $Here 'plan_usage.json') -Raw | ConvertFrom-Json; $stale = ([DateTimeOffset]::Parse([string]$pu0.at).UtcDateTime -lt [DateTime]::UtcNow.AddMinutes(-15)) } catch {}
  if ($stale) { try { [void](Invoke-LimitRefresh) } catch {}; return }
  try {
    $script:StatsProc = Start-DeckPy @((Join-Path $Here 'deck_stats.py')) $false
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(2200)
    $t.Add_Tick({ param($s, $e) $s.Stop(); try { if ($script:StatsPop -and $script:StatsPop.IsOpen -and -not $script:StatsClosing) { $script:StatsPop.Child.Child = Build-StatsCard $script:StatsMenu } } catch {} })
    $t.Start()
  } catch {}
}

# Refresh (user, 2026-12-12): tokens and Higgsfield come from deck_stats.py on this PC. The plan percent can only
# be read by a Claude chat (get_usage), so a free chat gets a one-line job through the say folder and writes
# plan_usage.json; the card redraws when the stats script is done and again when the chat has written.
$script:LimitAsked = ''
function Invoke-LimitRefresh {
  $pf = Join-Path $Here 'plan_usage.json'
  $job = "sync limits for Claude Deck: call get_usage, then write $pf as JSON {""plan"":<plan>,""at"":<UTC now ISO>,""windows"":[{""label"":""5-hour limit"",""percent"":<n>,""resetsAt"":<ISO>},{""label"":""Weekly - all models"",""percent"":<n>,""resetsAt"":<ISO>}]}. Do nothing else and reply only: synced."
  $list = @(Get-Agents | Where-Object { [string]$_.kind -notin 'agy', 'codex' -and $_.status -in 'idle', 'done' })
  $msg = 'no free chat for plan %'
  if ($list.Count -gt 0 -and (Send-Say ([string]$list[0].id) $job)) { $msg = 'asked ' + [string]$list[0].label }
  if ($msg.Length -gt 28) { $msg = $msg.Substring(0, 27) + '...' }
  $script:LimitAsked = $msg
  try { $script:StatsProc = Start-DeckPy @((Join-Path $Here 'deck_stats.py')) $false } catch {}
  foreach ($ms in 2200, 30000) {
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); try { if ($script:StatsPop -and $script:StatsPop.IsOpen -and -not $script:StatsClosing) { $script:StatsPop.Child.Child = Build-StatsCard $script:StatsMenu } } catch {} })
    $t.Start()
  }
  return $msg
}

# Right-click on the deck: the boxes and chat panes fold away first (smoothly, as when you click the bubble shut),
# then the card eases in beside the bubble.
function Show-StatsFromRightClick($target, [string]$placement) {
  if ($script:StatsPop -and $script:StatsPop.IsOpen) { Close-StatsCard; return }
  $wait = 0
  try {
    if ($script:Open) { Close-Deck; $wait = 160 }
    else { Hide-Chat; if ($script:TalkShown) { Hide-Talk; $wait = 160 } }
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) right-click fold failed: $_" }
  if ($wait -eq 0) { Show-StatsCard $target $placement $true; return }
  $t = New-Object System.Windows.Threading.DispatcherTimer
  $t.Interval = [TimeSpan]::FromMilliseconds($wait)
  $t.Tag = @($target, $placement)
  $t.Add_Tick({ param($s, $e) $s.Stop(); try { Show-StatsCard $s.Tag[0] $s.Tag[1] $true } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) stats card failed: $_" } })
  $t.Start()
}

$hw.NavStats.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
$hw.NavStats.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { Show-StatsCard } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) stats card failed: $_" } })
