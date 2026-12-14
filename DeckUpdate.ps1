# Claude Deck updates (user, 2026-12-10). Dot-sourced by ClaudeDeck.ps1 after DeckEdge.ps1. Kept ASCII-only.
# deck_update.py does the git work: `check` fetches from GitHub and writes update.json, `apply` pulls (fast-forward only),
# parses every .ps1 and rolls back if one is broken. This file only asks it, shows "update available" in the full window's
# sidebar (and one chat bubble per new version), and restarts the deck after a good update.

$script:UpdateFile = Join-Path $Here 'update.json'
$script:UpdateBusy = $false
$script:UpdateProc = $null
$script:CheckProc = $null
$script:UpdateToldSha = ''
$script:NextCheck = (Get-Date).AddSeconds(30)
$script:VersionText = [string]$hw.Version.Text
$script:VersionInk = $hw.Version.Foreground

function Start-DeckPy([string[]]$pyArgs, [bool]$capture) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Python
  $psi.Arguments = (@($pyArgs | ForEach-Object { '"' + $_ + '"' }) -join ' ')
  $psi.WorkingDirectory = $Here
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $capture
  return [System.Diagnostics.Process]::Start($psi)
}

function Get-UpdateInfo {
  try { if (Test-Path -LiteralPath $script:UpdateFile) { return (Get-Content -LiteralPath $script:UpdateFile -Raw | ConvertFrom-Json) } } catch {}
  return $null
}

function Start-UpdateCheck {
  if ($script:CheckProc -and -not $script:CheckProc.HasExited) { return }
  try { $script:CheckProc = Start-DeckPy @((Join-Path $Here 'deck_update.py'), 'check') $false } catch {}
}

# Shows or clears "update available" in the sidebar. Cheap: it only reads update.json.
function Update-UpdateUi {
  if ($script:UpdateBusy) { return }
  $i = Get-UpdateInfo
  $up = [bool]($i -and [int]$i.behind -gt 0)
  if ($up -ne $script:UpdateDot) { $script:UpdateDot = $up; Update-Bell }
  if ($up) {
    $hw.Version.Text = 'update available - click'
    $hw.Version.Foreground = Get-Brush $NameInk
    $hw.Version.Cursor = 'Hand'
    if ([string]$i.sha -ne $script:UpdateToldSha) {
      $script:UpdateToldSha = [string]$i.sha
      try { Show-Chat 'update available' "$([int]$i.behind) new change(s) on GitHub. Click, then click the version in the sidebar." } catch {}
    }
  } else {
    $hw.Version.Text = $script:VersionText
    $hw.Version.Foreground = $script:VersionInk
    $hw.Version.Cursor = 'Arrow'
  }
}

function Install-DeckUpdate {
  if ($script:UpdateBusy) { return }
  $script:UpdateBusy = $true
  $hw.Version.Text = 'updating...'
  try {
    $script:UpdateProc = Start-DeckPy @((Join-Path $Here 'deck_update.py'), 'apply') $true
    $script:UpdateOut = $script:UpdateProc.StandardOutput.ReadToEndAsync()
  } catch {
    $script:UpdateBusy = $false; Update-UpdateUi
    try { Show-Chat 'update failed' 'Python or git did not start.' } catch {}
    return
  }
  $waiter = New-Object System.Windows.Threading.DispatcherTimer
  $waiter.Interval = [TimeSpan]::FromMilliseconds(400)
  $waiter.Add_Tick({
    param($s, $e)
    if (-not $script:UpdateProc.HasExited) { return }
    $s.Stop()
    $script:UpdateBusy = $false
    $res = $null
    try { $res = ($script:UpdateOut.Result | ConvertFrom-Json) } catch {}
    if ($res -and $res.ok) { Restart-Deck; return }
    Update-UpdateUi
    $msg = $(if ($res) { [string]$res.message } else { 'The updater gave no answer.' })
    Add-Content -Path $Log -Value "$(Get-Date -Format s) update: $msg"
    try { Show-Chat 'update failed' $msg } catch {}
  })
  $waiter.Start()
}

$hw.Version.Add_MouseLeftButtonUp({
  $i = Get-UpdateInfo
  if ($i -and [int]$i.behind -gt 0) { Install-DeckUpdate }
})

# Check about 30 s after start, then every 30 min; the tick itself never touches git.
$script:UpdateTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:UpdateTimer.Interval = [TimeSpan]::FromSeconds(20)
$script:UpdateTimer.Add_Tick({
  try {
    Update-LimitChip
    if ((Get-Date) -ge $script:NextCheck) { Start-UpdateCheck; $script:NextCheck = (Get-Date).AddMinutes(30) }
    Update-UpdateUi
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) update tick failed: $_" }
})
$script:UpdateTimer.Start()

# Limit watch (user, 2026-12-10): deck_limit.py writes limit.json; the 20 s tick reads it and refreshes it every 2 min.
$script:LimitFile = Join-Path $Here 'limit.json'
$script:NextLimit = Get-Date
$script:LimitProc = $null
function Update-LimitChip {
  if ((Get-Date) -ge $script:NextLimit -and -not ($script:LimitProc -and -not $script:LimitProc.HasExited)) {
    try { $script:LimitProc = Start-DeckPy @((Join-Path $Here 'deck_limit.py')) $false } catch {}
    $script:NextLimit = (Get-Date).AddMinutes(2)
  }
  try {
    if (-not (Test-Path -LiteralPath $script:LimitFile)) { return }
    $l = Get-Content -LiteralPath $script:LimitFile -Raw | ConvertFrom-Json
    if ($l.active) {
      $k = [math]::Round([double]$l.tokens / 1000)
      $hw.LimitChip.Text = "5h window: ${k}k tokens $Dot resets $($l.reset) ($([int]$l.mins_left) min)"
    } else { $hw.LimitChip.Text = "5h window: fresh, nothing used" }
  } catch {}
}
