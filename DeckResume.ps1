# Project resume cards on Home (user, 2026-12-10). Dot-sourced by ClaudeDeck.ps1 after DeckUpdate.ps1. ASCII only.
# Reads "## Resume" from every vault Projects/*.md (top level), shows project + next step in Home's right column.
# Click a card: opens the talk box with "resume <project>" so you pick a chat and send.

$script:VaultProjects = 'D:\second brain\Second Brain\Projects'

function Get-ResumeCards {
  $out = @()
  if (-not (Test-Path -LiteralPath $script:VaultProjects)) { return $out }
  foreach ($f in (Get-ChildItem -LiteralPath $script:VaultProjects -Filter '*.md' -File | Sort-Object LastWriteTime -Descending)) {
    try {
      $txt = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8
      if ($txt -notmatch '(?ms)^## Resume\s*\r?\n(.*?)(?=^## |\z)') { continue }
      $blk = $Matches[1]
      $next = ''
      if ($blk -match '(?m)^- Next step:\s*(.+)$') { $next = $Matches[1].Trim() }
      if (-not $next -and $blk -match '(?m)^- Status:\s*(.+)$') { $next = $Matches[1].Trim() }
      if (-not $next) { continue }
      $next = ($next -replace '\[\[|\]\]|`', '')
      $out += [pscustomobject]@{ name = $f.BaseName; next = $next; when = $f.LastWriteTime }
    } catch {}
  }
  return $out
}

function Update-ResumeCards {
  $hw.ProjList.Children.Clear()
  $cards = @(Get-ResumeCards | Select-Object -First 8)
  $hw.ProjLabel.Visibility = $(if ($cards.Count) { 'Visible' } else { 'Collapsed' })
  foreach ($c in $cards) {
    $b = New-Object System.Windows.Controls.Border
    $b.Padding = '10,8,10,8'; $b.Margin = '0,0,0,6'; $b.Cursor = 'Hand'
    $b.Background = Get-Brush '#141414'; $b.CornerRadius = '6'
    $b.Tag = [string]$c.name
    $b.ToolTip = [string]$c.next
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text ([string]$c.name) 12 $NameInk 'SemiBold'))
    $n = [string]$c.next
    if ($n.Length -gt 110) { $n = $n.Substring(0, 107) + '...' }
    $t = New-Text $n 10 $Gray; $t.TextWrapping = 'Wrap'; $t.Margin = '0,3,0,0'
    [void]$sp.Children.Add($t)
    $b.Child = $sp
    $b.Add_PreviewMouseLeftButtonUp({
      param($s, $e)
      $e.Handled = $true
      try { Show-Talk; $talkBox.Text = "resume $($s.Tag)"; $talkBox.CaretIndex = $talkBox.Text.Length; [void]$talkBox.Focus() }
      catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) resume card failed: $_" }
    })
    [void]$hw.ProjList.Children.Add($b)
  }
}

try { Update-ResumeCards } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) resume cards failed: $_" }
$script:ResumeTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ResumeTimer.Interval = [TimeSpan]::FromSeconds(60)
$script:ResumeTimer.Add_Tick({ try { Update-ResumeCards } catch {} })
$script:ResumeTimer.Start()
