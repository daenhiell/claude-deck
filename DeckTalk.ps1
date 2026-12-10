# Claude Deck: the mic and talk panel, settings, the phone page, and the
# General and Troubleshoot pages. Dot-sourced by ClaudeDeck.ps1 after
# DeckHome.ps1 (same process, same windows). Kept ASCII-only.
#
# Mic (user, 2026-12-03: "add a microphone which I can talk to them"):
# Windows' own recorder (MCI) takes the mic, mic.py turns it into text with
# faster-whisper on this PC, the talk panel shows it to check, you pick a chat
# and press send. The deck writes say\<session id>.json and that chat's mod
# sends it as your prompt once the chat is free. Nothing goes without "send".
#
# Phone (user picked the phone over a Bluetooth board, 2026-12-03): phone.py
# serves a page on the home Wi-Fi with every chat, question answering and a
# talk box. Off until turned on in General; a phone pairs once with a PIN.

$DeckDir = Join-Path $env:USERPROFILE '.claude\claude-deck'
$SayDir = Join-Path $DeckDir 'say'
$MicWav = Join-Path $DeckDir 'mic.wav'
$SettingsFile = Join-Path $DeckDir 'settings.json'
$PhoneState = Join-Path $DeckDir 'phone.json'
$PhoneDevices = Join-Path $DeckDir 'phone-devices.json'
$Python = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'
if (-not (Test-Path $Python)) { $Python = 'python.exe' }
if (-not (Test-Path $SayDir)) { [void](New-Item -ItemType Directory -Path $SayDir -Force) }

if (-not ('DeckMci' -as [type])) {
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class DeckMci {
  [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
  static extern int mciSendString(string cmd, StringBuilder ret, int len, IntPtr cb);
  [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
  static extern bool mciGetErrorString(int err, StringBuilder text, int len);
  [DllImport("winmm.dll")]
  public static extern int waveInGetNumDevs();
  public static string Run(string cmd) {
    var sb = new StringBuilder(256);
    int e = mciSendString(cmd, sb, 256, IntPtr.Zero);
    if (e == 0) return "";
    var t = new StringBuilder(256);
    mciGetErrorString(e, t, 256);
    return t.Length > 0 ? t.ToString() : ("mci error " + e);
  }
}
"@
}

# ---- Settings ----------------------------------------------------------------

function Get-DeckSettings {
  $s = @{ sound = $true; voice = $false; voiceName = 'Microsoft Zira Desktop'; voiceRate = 0; soundNeeds = ''; soundDone = ''; bubble = $true; micModel = 'small'; deckSize = 1; docked = $false; dockX = -1; edge = ''; edgePos = -1; phone = $false; phonePort = 8790; phoneHost = '0.0.0.0'; phoneNotify = $false; notifyTopic = ''; notifyTitles = $false; notifyServer = 'https://ntfy.sh' }
  if (Test-Path $SettingsFile) {
    try {
      $j = [IO.File]::ReadAllText($SettingsFile) | ConvertFrom-Json
      foreach ($p in $j.PSObject.Properties) { if ($s.ContainsKey($p.Name)) { $s[$p.Name] = $p.Value } }
    } catch {}
  }
  return $s
}

function Save-DeckSettings {
  try { [IO.File]::WriteAllText($SettingsFile, ($script:Settings | ConvertTo-Json), (New-Object Text.UTF8Encoding($false))) }
  catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) settings save failed: $_" }
}

$script:Settings = Get-DeckSettings

# ---- Mic -----------------------------------------------------------------------

$script:MicOn = $false
$script:MicAt = $null
$script:MicJob = $null

function Start-Mic {
  [void][DeckMci]::Run('close deckmic')
  $err = [DeckMci]::Run('open new type waveaudio alias deckmic')
  if ($err) { return $err }
  # 16 kHz mono 16-bit is what Whisper wants; if the card refuses, its default works too.
  [void][DeckMci]::Run('set deckmic bitspersample 16 samplespersec 16000 channels 1 bytespersec 32000 alignment 2')
  $err = [DeckMci]::Run('record deckmic')
  if ($err) { [void][DeckMci]::Run('close deckmic'); return $err }
  $script:MicOn = $true
  $script:MicAt = Get-Date
  return ''
}

function Stop-Mic([bool]$keep) {
  if (-not $script:MicOn) { return 'not recording' }
  $script:MicOn = $false
  $err = [DeckMci]::Run('stop deckmic')
  if ($keep -and -not $err) {
    if (Test-Path $MicWav) { Remove-Item $MicWav -Force -ErrorAction SilentlyContinue }
    $err = [DeckMci]::Run("save deckmic `"$MicWav`"")
  }
  [void][DeckMci]::Run('close deckmic')
  return $err
}

# Whisper runs as its own process so the deck never freezes; a timer checks on it.
$micPoll = New-Object System.Windows.Threading.DispatcherTimer
$micPoll.Interval = [TimeSpan]::FromMilliseconds(250)
$micPoll.Add_Tick({
  try {
    $j = $script:MicJob
    if (-not $j) { $micPoll.Stop(); return }
    if (-not $j.p.HasExited) {
      if (((Get-Date) - $j.at).TotalSeconds -gt 120) {
        try { $j.p.Kill() } catch {}
        $micPoll.Stop(); $script:MicJob = $null
        Complete-Talk '' 'whisper took too long'
      }
      return
    }
    $micPoll.Stop(); $script:MicJob = $null
    $out = [string]$j.out.Result
    Remove-Item $MicWav -Force -ErrorAction SilentlyContinue
    $r = $null
    try { $r = $out | ConvertFrom-Json } catch {}
    if ($r -and $r.error) { Complete-Talk '' ([string]$r.error) }
    elseif ($r) { Complete-Talk ([string]$r.text) '' }
    else {
      Add-Content -Path $Log -Value "$(Get-Date -Format s) whisper failed: $([string]$j.err.Result)"
      Complete-Talk '' 'whisper failed (see Troubleshoot)'
    }
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) mic poll failed: $_" }
})

function Start-Transcribe {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Python
  $psi.Arguments = "`"$(Join-Path $Here 'mic.py')`" `"$MicWav`" $($script:Settings.micModel)"
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $script:MicJob = @{ p = $p; out = $p.StandardOutput.ReadToEndAsync(); err = $p.StandardError.ReadToEndAsync(); at = Get-Date }
  $micPoll.Start()
}

# One message for one chat. The chat's mod reads it, blanks the file and sends
# it as the person's prompt; "n" stops a message going twice.
function Send-Say([string]$id, [string]$text) {
  if ($id -notmatch '^[A-Za-z0-9-]{8,64}$') { return $false }
  $text = $text.Trim()
  if (-not $text -or $text.Length -gt 4000) { return $false }
  try {
    $file = Join-Path $SayDir "$id.json"
    $tmp = "$file.tmp"
    $msg = [ordered]@{ n = [guid]::NewGuid().ToString('N'); text = $text; at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); from = 'deck' }
    [IO.File]::WriteAllText($tmp, ($msg | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $file -Force
    return $true
  } catch {
    Add-Content -Path $Log -Value "$(Get-Date -Format s) say failed: $_"
    return $false
  }
}

# ---- Talk panel (floating deck) ----------------------------------------------

$talk = $window.FindName('Talk')
$talkState = $window.FindName('TalkState')
$talkDot = $window.FindName('TalkDot')
$talkBox = $window.FindName('TalkBox')
$talkChats = $window.FindName('TalkChats')
$talkSend = $window.FindName('TalkSend')
$talkAgain = $window.FindName('TalkAgain')
$talkAgainText = $window.FindName('TalkAgainText')
$talkClose = $window.FindName('TalkClose')
$micLink = $window.FindName('MicLink')
$micText = $window.FindName('MicText')
$talkClose.Text = [string][char]0x00D7
$script:TalkTo = ''
$script:TalkBusy = $false

$talkTick = New-Object System.Windows.Threading.DispatcherTimer
$talkTick.Interval = [TimeSpan]::FromMilliseconds(500)
$talkTick.Add_Tick({
  if (-not $script:MicOn) { $talkTick.Stop(); return }
  $s = [int]((Get-Date) - $script:MicAt).TotalSeconds
  Set-TalkState (("listening {0}:{1:00} " -f [int][Math]::Floor($s / 60), ($s % 60)) + "$Dot click stop when done") $Orange
  if ($s -ge 90) { Stop-Talk }
})

$talkHide = New-Object System.Windows.Threading.DispatcherTimer
$talkHide.Interval = [TimeSpan]::FromMilliseconds(2500)
$talkHide.Add_Tick({
  $talkHide.Stop()
  if (-not $talkBox.Text.Trim() -and -not $script:MicOn -and -not $script:MicJob) { Hide-Talk }
})

function Set-TalkState([string]$text, [string]$dot) {
  $talkState.Text = $text
  $talkDot.Background = Get-Brush $dot
}

function Set-TalkPlace {
  $talk.Width = [Math]::Max(280, $script:BoxW)
  $talk.Margin = "0,$($script:BoxH + 18),10,0"
  Set-WindowAtLeast ($talk.Width + 30) ($script:BoxH + 18 + 270)
}

function Set-TalkSendable {
  $ok = $talkBox.Text.Trim() -and $script:TalkTo -and -not $script:MicOn -and -not $script:TalkBusy
  $talkSend.Opacity = $(if ($ok) { 1 } else { 0.4 })
}

function Set-MicButton {
  if ($script:MicOn) {
    $micLink.Background = Get-Brush $Orange; $micLink.BorderBrush = Get-Brush $Orange
    $micText.Text = 'Stop'; $micText.Foreground = Get-Brush '#0A0A0A'
    $talkAgainText.Text = 'stop'
  } else {
    $micLink.ClearValue([System.Windows.Controls.Border]::BackgroundProperty); $micLink.ClearValue([System.Windows.Controls.Border]::BorderBrushProperty)
    $micText.Text = 'Mic'; $micText.Foreground = Get-Brush '#EEEEEE'
    $talkAgainText.Text = $(if ($talkBox.Text.Trim()) { 'talk more' } else { 'talk' })
  }
}

# One chip per live chat; the one that gets the message is white.
function Update-TalkChats {
  # Antigravity chats can't take messages (no mod there), so they get no chip.
  $list = @(Get-Agents | Where-Object { [string]$_.kind -notin 'agy', 'codex' })
  $talkChats.Children.Clear()
  if ($list.Count -eq 0) {
    $none = New-Object System.Windows.Controls.TextBlock
    $none.Text = 'no chats running'; $none.Foreground = Get-Brush $Gray; $none.FontSize = 11; $none.Margin = '0,0,0,6'
    [void]$talkChats.Children.Add($none)
    $script:TalkTo = ''
    return
  }
  if (-not ($list | Where-Object { [string]$_.id -eq $script:TalkTo })) {
    $pick = @(@($list | Where-Object { $_.status -eq 'needs' }) + @($list))[0]
    $script:TalkTo = [string]$pick.id
  }
  foreach ($a in $list) {
    $on = ([string]$a.id -eq $script:TalkTo)
    $chip = New-Object System.Windows.Controls.Border
    $chip.Padding = '9,3'; $chip.Margin = '0,0,6,6'; $chip.BorderThickness = 1; $chip.Cursor = 'Hand'
    $chip.BorderBrush = Get-Brush $(if ($on) { '#EEEEEE' } else { '#444444' })
    $chip.Background = $(if ($on) { Get-Brush '#EEEEEE' } else { [System.Windows.Media.Brushes]::Transparent })
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = Get-Cut ([string]$a.label) 18
    $t.FontSize = 11
    $t.Foreground = Get-Brush $(if ($on) { '#121212' } elseif ($a.status -eq 'needs') { $Orange } else { '#EEEEEE' })
    $chip.Child = $t
    $chip.Tag = [string]$a.id
    $chip.ToolTip = "$($a.label) $Dot $($a.status)"
    $chip.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $script:TalkTo = [string]$s.Tag; Update-TalkChats; Set-TalkSendable })
    [void]$talkChats.Children.Add($chip)
  }
}

function Show-Talk {
  if (-not $script:Open) { Open-Deck }
  Hide-Chat
  Set-TalkPlace
  Update-TalkChats
  $talk.Visibility = 'Visible'
  $script:TalkShown = $true
}

function Hide-Talk {
  if ($script:MicOn) { [void](Stop-Mic $false) }
  $talkTick.Stop(); $talkHide.Stop()
  $talk.Visibility = 'Collapsed'
  $script:TalkShown = $false
  Set-MicButton
}

function Start-Talk {
  if ($script:MicJob) { return }
  Show-Talk
  $err = Start-Mic
  if ($err) { Set-TalkState "mic failed: $err" $Orange; Set-MicButton; return }
  Set-TalkState "listening 0:00 $Dot click stop when done" $Orange
  $talkTick.Start()
  Set-MicButton; Set-TalkSendable
}

function Stop-Talk {
  $talkTick.Stop()
  $secs = $(if ($script:MicAt) { ((Get-Date) - $script:MicAt).TotalSeconds } else { 0 })
  $err = Stop-Mic $true
  Set-MicButton
  if ($err) { Set-TalkState "mic failed: $err" $Orange; return }
  if ($secs -lt 0.6) {
    Remove-Item $MicWav -Force -ErrorAction SilentlyContinue
    Set-TalkState 'too short, talk a bit longer' $Gray
    return
  }
  Set-TalkState "writing it down ($($script:Settings.micModel) model)..." $Gray
  $script:TalkBusy = $true
  Set-TalkSendable
  try { Start-Transcribe }
  catch { $script:TalkBusy = $false; Set-TalkState 'whisper would not start (see Troubleshoot)' $Orange; Add-Content -Path $Log -Value "$(Get-Date -Format s) whisper start failed: $_" }
}

function Complete-Talk([string]$text, [string]$err) {
  $script:TalkBusy = $false
  if ($err) { Set-TalkState (Get-Cut $err 80) $Orange }
  elseif (-not $text.Trim()) { Set-TalkState "didn't catch that, try again" $Gray }
  else {
    $talkBox.Text = ($talkBox.Text.Trim() + ' ' + $text.Trim()).Trim()
    Set-TalkState 'check it, pick a chat, send (enter)' '#EEEEEE'
    $talkBox.CaretIndex = $talkBox.Text.Length
  }
  Set-MicButton; Set-TalkSendable
  if ($talk.IsVisible) { [void]$window.Activate(); [void]$talkBox.Focus() }
}

function Send-Talk {
  $text = $talkBox.Text.Trim()
  if (-not $text -or -not $script:TalkTo -or $script:MicOn -or $script:TalkBusy) { return }
  $a = @(Get-Agents) | Where-Object { [string]$_.id -eq $script:TalkTo } | Select-Object -First 1
  if (-not $a) { Set-TalkState 'that chat is gone, pick another' $Orange; Update-TalkChats; return }
  if (Send-Say $script:TalkTo $text) {
    $talkBox.Text = ''
    Set-TalkState "sent to $(Get-Cut ([string]$a.label) 20). it goes in when the chat is free" '#EEEEEE'
    $talkHide.Start()
  } else { Set-TalkState 'could not send (see Troubleshoot)' $Orange }
  Set-MicButton; Set-TalkSendable
}

# From the full window's "talk" button: open the floating deck and listen.
function Start-TalkFromHome {
  if (-not $script:Open) { Open-Deck }
  [void]$window.Activate()
  if (-not $script:MicOn -and -not $script:MicJob) { Start-Talk }
}

$toggleMic = {
  param($s, $e)
  $e.Handled = $true
  try { if ($script:MicOn) { Stop-Talk } else { Start-Talk } }
  catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) mic failed: $_" }
}
$micLink.Add_PreviewMouseLeftButtonDown($toggleMic)
$talkAgain.Add_PreviewMouseLeftButtonDown($toggleMic)
$talkSend.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Send-Talk })
$talkClose.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Hide-Talk })
# Prompts library (user, 2026-12-10): type /name in the talk box, Tab or Enter fills the saved prompt from prompts.json.
function Get-PromptMatches([string]$typed) {
  $f = Join-Path $Here 'prompts.json'
  if (-not (Test-Path -LiteralPath $f)) { return @() }
  try { $p = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json } catch { return @() }
  $q = $typed.TrimStart('/').Trim().ToLower()
  return @($p.PSObject.Properties | Where-Object { $_.Name.ToLower().StartsWith($q) })
}
$talkBox.Add_TextChanged({ Set-TalkSendable; $talkHide.Stop(); try { if ($talkBox.Text.StartsWith('/')) { $m = @(Get-PromptMatches $talkBox.Text); Set-TalkState $(if ($m.Count) { 'Tab/Enter fills: ' + (($m | ForEach-Object { '/' + $_.Name }) -join ' ') } else { 'no saved prompt like that' }) $Gray } } catch {} })
$talkBox.Add_PreviewKeyDown({
  param($s, $e)
  if ($e.Key -eq 'Tab' -and $talkBox.Text.StartsWith('/')) {
    $e.Handled = $true
    $m = @(Get-PromptMatches $talkBox.Text)
    if ($m.Count) { $talkBox.Text = $m[0].Value; $talkBox.CaretIndex = $talkBox.Text.Length }
  }
  elseif ($e.Key -eq 'Return') { if ($talkBox.Text.StartsWith('/') -and @(Get-PromptMatches $talkBox.Text).Count) { $e.Handled = $true; $m = @(Get-PromptMatches $talkBox.Text); $talkBox.Text = $m[0].Value; $talkBox.CaretIndex = $talkBox.Text.Length } else { $e.Handled = $true; Send-Talk } }
  elseif ($e.Key -eq 'Escape') { $e.Handled = $true; Hide-Talk }
})

# ---- Phone page ----------------------------------------------------------------

$script:PhoneProc = $null

function Get-LanIp {
  foreach ($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    if ($ni.OperationalStatus -ne 'Up' -or $ni.NetworkInterfaceType -eq 'Loopback') { continue }
    $props = $ni.GetIPProperties()
    $gw = @($props.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
    if ($gw.Count -eq 0) { continue }
    foreach ($u in $props.UnicastAddresses) {
      if ($u.Address.AddressFamily -eq 'InterNetwork') { return $u.Address.ToString() }
    }
  }
  return $null
}

function Start-Phone {
  Stop-Phone
  $stores = (@($StoreDirs | Where-Object { Test-Path $_ })) -join ';'
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Python
  $psi.Arguments = "`"$(Join-Path $Here 'phone.py')`" --port $([int]$script:Settings.phonePort) --host $([string]$script:Settings.phoneHost) --dir `"$DeckDir`" --stores `"$stores`" --projects `"$((@($ProjRoots) | Where-Object { $_ -and (Test-Path $_) }) -join ';')`" --parent $PID"
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  try { $script:PhoneProc = [System.Diagnostics.Process]::Start($psi) }
  catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) phone page failed to start: $_" }
}

function Stop-Phone {
  if ($script:PhoneProc) {
    try { if (-not $script:PhoneProc.HasExited) { $script:PhoneProc.Kill() } } catch {}
    $script:PhoneProc = $null
  }
  Remove-Item $PhoneState -Force -ErrorAction SilentlyContinue
}

function Get-PhoneInfo {
  $info = @{ on = $false; url = ''; pin = ''; error = '' }
  if (-not $script:Settings.phone) { return $info }
  if (Test-Path $PhoneState) {
    try {
      $j = [IO.File]::ReadAllText($PhoneState) | ConvertFrom-Json
      $info.pin = [string]$j.pin
      if ($j.error) { $info.error = [string]$j.error }
    } catch {}
  }
  if (-not $script:PhoneProc -or $script:PhoneProc.HasExited) {
    if (-not $info.error) { $info.error = 'the phone page stopped (see Troubleshoot)' }
    return $info
  }
  $info.on = $true
  $ip = Get-LanIp
  if ($ip) { $info.url = "http://${ip}:$([int]$script:Settings.phonePort)" } else { $info.error = 'no Wi-Fi or network found' }
  return $info
}

if ($script:Settings.phone) { Start-Phone }

# ---- Alerts: ping or your own sound, plus a spoken line ------------------------

try { Add-Type -AssemblyName System.Speech; $script:Synth = New-Object System.Speech.Synthesis.SpeechSynthesizer } catch { $script:Synth = $null }
$script:AlertPlayers = @{}

# kind is 'needs' or 'done'. force plays even when the switches are off (the Test buttons).
function Invoke-DeckAlert([string]$kind, [string]$label, [bool]$force = $false) {
  try {
    if ($force -or $script:Settings.sound) {
      $file = [string]$script:Settings[$(if ($kind -eq 'needs') { 'soundNeeds' } else { 'soundDone' })]
      if ($file -and (Test-Path -LiteralPath $file)) {
        $mp = New-Object System.Windows.Media.MediaPlayer
        $mp.Open((New-Object System.Uri $file)); $mp.Volume = 1.0; $mp.Play()
        $script:AlertPlayers[$kind] = $mp
      } elseif ($kind -eq 'needs') { [System.Media.SystemSounds]::Exclamation.Play() }
      else { [System.Media.SystemSounds]::Asterisk.Play() }
    }
    if (($force -or $script:Settings.voice) -and $script:Synth) {
      $name = $(if ($label.Length -gt 30) { $label.Substring(0, 30) } else { $label })
      $line = $(if ($kind -eq 'needs') { "$name needs you" } else { "$name is done" })
      $script:Synth.SpeakAsyncCancelAll()
      try { if ([string]$script:Settings.voiceName) { $script:Synth.SelectVoice([string]$script:Settings.voiceName) } } catch {}
      try { $script:Synth.Rate = [int]$script:Settings.voiceRate } catch {}
      [void]$script:Synth.SpeakAsync($line)
    }
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) alert failed: $_" }
}

function Set-AlertPreset([string]$kind, [string]$path) {
  $script:Settings[$(if ($kind -eq 'needs') { 'soundNeeds' } else { 'soundDone' })] = $path
  Save-DeckSettings; Build-General; Invoke-DeckAlert $kind 'Test' $true
}

function Set-AlertSound([string]$kind) {
  $dlg = New-Object Microsoft.Win32.OpenFileDialog
  $dlg.Title = $(if ($kind -eq 'needs') { 'Pick the needs-you sound' } else { 'Pick the done sound' })
  $dlg.Filter = 'Sound files|*.wav;*.mp3;*.m4a;*.wma;*.aac|All files|*.*'
  if ($dlg.ShowDialog()) {
    $script:Settings[$(if ($kind -eq 'needs') { 'soundNeeds' } else { 'soundDone' })] = $dlg.FileName
    Save-DeckSettings; Build-General; Invoke-DeckAlert $kind 'Test' $true
  }
}

function Reset-AlertSound([string]$kind) {
  $script:Settings[$(if ($kind -eq 'needs') { 'soundNeeds' } else { 'soundDone' })] = ''
  Save-DeckSettings; Build-General
}

function Set-VoiceSetting([string]$key, $value) {
  $script:Settings[$key] = $value
  Save-DeckSettings; Build-General; Invoke-DeckAlert 'needs' 'Test chat' $true
}

# One setting row for a custom sound: shows the file name, with Choose, Test, Reset.
function Add-SoundRow($body, [string]$kind, [string]$title) {
  $file = [string]$script:Settings[$(if ($kind -eq 'needs') { 'soundNeeds' } else { 'soundDone' })]
  $btns = New-Object System.Windows.Controls.StackPanel
  $btns.Orientation = 'Horizontal'
  [void]$btns.Children.Add((New-Button 'Choose' $false $kind { param($s, $e) $e.Handled = $true; Set-AlertSound ([string]$s.Tag) }))
  foreach ($n in @(4, 5, 6)) {
    $pf = Join-Path $DeckDir ('sounds\notif_' + $n + '.wav')
    [void]$btns.Children.Add((New-Button ('Sound ' + $n) ($file -eq $pf) ($kind + '|' + $pf) { param($s, $e) $e.Handled = $true; $pp = ([string]$s.Tag).Split('|', 2); Set-AlertPreset $pp[0] $pp[1] }))
  }
  [void]$btns.Children.Add((New-Button 'Test' $false $kind { param($s, $e) $e.Handled = $true; Invoke-DeckAlert ([string]$s.Tag) 'Test chat' $true }))
  if ($file) { [void]$btns.Children.Add((New-Button 'Reset' $false $kind { param($s, $e) $e.Handled = $true; Reset-AlertSound ([string]$s.Tag) })) }
  $desc = $(if ($file) { [IO.Path]::GetFileName($file) } else { 'Default Windows sound. Choose a wav, mp3 or m4a of your own.' })
  Add-SettingRow $body $title $desc $btns ''
}

# ---- General -------------------------------------------------------------------

function New-Switch([bool]$on) {
  $b = New-Object System.Windows.Controls.Border
  $b.Width = 38; $b.Height = 20; $b.BorderThickness = 1
  $b.BorderBrush = Get-Brush $(if ($on) { '#EEEEEE' } else { '#444444' })
  $b.Background = Get-Brush $(if ($on) { '#EEEEEE' } else { '#121212' })
  $k = New-Object System.Windows.Controls.Border
  $k.Width = 12; $k.Height = 12; $k.Margin = '3,0,3,0'
  $k.Background = Get-Brush $(if ($on) { '#121212' } else { '#5D5D5D' })
  $k.HorizontalAlignment = $(if ($on) { 'Right' } else { 'Left' })
  $b.Child = $k
  return $b
}

function New-Button([string]$text, [bool]$primary, [string]$tag, [scriptblock]$click) {
  $b = New-Object System.Windows.Controls.Border
  $b.Padding = '12,5'; $b.Margin = '0,0,8,0'; $b.Cursor = 'Hand'; $b.Tag = $tag; $b.BorderThickness = 1
  $b.Background = Get-Brush $(if ($primary) { '#EEEEEE' } else { '#0B0B0B' })
  $b.BorderBrush = Get-Brush $(if ($primary) { '#EEEEEE' } else { '#444444' })
  $b.Child = New-Text $text 11 $(if ($primary) { '#121212' } else { '#EEEEEE' }) 'SemiBold'
  $b.Add_PreviewMouseLeftButtonDown($click)
  return $b
}

function Add-Section($body, [string]$label) {
  $t = New-Text $label 10 $Ink2 'Bold'
  $t.Margin = '0,26,0,2'
  [void]$body.Children.Add($t)
}

# A row: title and a line under it on the left, a control on the right. A row
# with a tag flips that setting when clicked anywhere.
function Add-SettingRow($body, [string]$title, [string]$desc, $right, [string]$tag) {
  $wrap = New-Object System.Windows.Controls.Border
  $wrap.BorderBrush = Get-Brush $Line; $wrap.BorderThickness = '0,0,0,1'; $wrap.Padding = '0,12,0,12'
  $wrap.Background = [System.Windows.Media.Brushes]::Transparent
  $row = New-Object System.Windows.Controls.DockPanel
  if ($right) {
    [System.Windows.Controls.DockPanel]::SetDock($right, 'Right')
    $right.VerticalAlignment = 'Center'
    [void]$row.Children.Add($right)
  }
  $left = New-Object System.Windows.Controls.StackPanel
  [void]$left.Children.Add((New-Text $title 13 $NameInk 'SemiBold'))
  if ($desc) {
    $d = New-Text $desc 11 $Gray
    $d.TextWrapping = 'Wrap'; $d.Margin = '0,2,20,0'
    [void]$left.Children.Add($d)
  }
  [void]$row.Children.Add($left)
  $wrap.Child = $row
  if ($tag) {
    $wrap.Cursor = 'Hand'; $wrap.Tag = $tag
    $wrap.Add_MouseLeftButtonUp({ param($s, $e) Switch-Setting ([string]$s.Tag) })
  }
  [void]$body.Children.Add($wrap)
}

function Switch-Setting([string]$key) {
  $script:Settings[$key] = -not [bool]$script:Settings[$key]
  Save-DeckSettings
  if ($key -eq 'phone') { if ($script:Settings.phone) { Start-Phone } else { Stop-Phone } }
  if ($key -eq 'phoneNotify' -and $script:Settings.phoneNotify -and -not $script:Settings.notifyTopic) { New-NotifyTopic }
  Build-General
}

function Set-MicModel([string]$m) {
  $script:Settings.micModel = $m
  Save-DeckSettings
  Build-General
}

function Set-DeckSizeSetting([double]$k) {
  $script:Settings.deckSize = $k
  Save-DeckSettings
  Set-DeckScale $k
  Build-General
}

function Build-General {
  $g = $hw.GeneralBody
  $g.Children.Clear()
  $script:PinText = $null; $script:PhoneUrl = $null; $script:PhoneNote = $null
  [void]$g.Children.Add((New-Head 'How the deck ' 'behaves' '.' 28))

  Add-Section $g 'DECK'
  Add-SettingRow $g 'Sound' 'A ping when a chat needs you, a softer one when it finishes.' (New-Switch ([bool]$script:Settings.sound)) 'sound'
  Add-SettingRow $g 'Voice' 'Says it out loud: "<chat> needs you" or "<chat> is done".' (New-Switch ([bool]$script:Settings.voice)) 'voice'
  if ($script:Synth) {
    $vp = New-Object System.Windows.Controls.StackPanel; $vp.Orientation = 'Horizontal'
    foreach ($v in @($script:Synth.GetInstalledVoices() | Where-Object { $_.Enabled })) {
      $full = [string]$v.VoiceInfo.Name; $short = ($full -replace '^Microsoft ', '') -replace ' Desktop$', ''
      [void]$vp.Children.Add((New-Button $short ($full -eq [string]$script:Settings.voiceName) $full { param($s, $e) $e.Handled = $true; Set-VoiceSetting 'voiceName' ([string]$s.Tag) }))
    }
    Add-SettingRow $g 'Voice type' 'Pick who speaks. Click one to hear it.' $vp ''
    $rp = New-Object System.Windows.Controls.StackPanel; $rp.Orientation = 'Horizontal'
    foreach ($r in @(@('Slow', -2), @('Normal', 0), @('Fast', 3))) {
      [void]$rp.Children.Add((New-Button $r[0] ([int]$script:Settings.voiceRate -eq $r[1]) ([string]$r[1]) { param($s, $e) $e.Handled = $true; Set-VoiceSetting 'voiceRate' ([int]$s.Tag) }))
    }
    Add-SettingRow $g 'Voice speed' 'How fast it talks.' $rp ''
  }
  Add-SoundRow $g 'needs' 'Needs-you sound'
  Add-SoundRow $g 'done' 'Done sound'
  Add-SettingRow $g 'Chat bubble' 'Pops out of the critter when a chat finishes. Click it to open this window.' (New-Switch ([bool]$script:Settings.bubble)) 'bubble'
  $sizes = New-Object System.Windows.Controls.StackPanel
  $sizes.Orientation = 'Horizontal'
  foreach ($z in @(@('XS', 0.55), @('S', 0.8), @('M', 1.0), @('L', 1.25), @('XL', 1.5))) {
    $on = [Math]::Abs([double]$script:Settings.deckSize - $z[1]) -lt 0.01
    [void]$sizes.Children.Add((New-Button $z[0] $on ([string]$z[1]) { param($s, $e) $e.Handled = $true; Set-DeckSizeSetting ([double]$s.Tag) }))
  }
  # Taskbar mode (DeckDock.ps1): same as dropping the bubble on the taskbar.
  [void]$sizes.Children.Add((New-Button 'Taskbar' ([bool]$script:Docked) 'dock' { param($s, $e) $e.Handled = $true; if ($script:Docked) { $tb = Get-Taskbar; Undock-Deck ($tb.right - 60) ($tb.top - 80) } else { Dock-Deck ([System.Windows.SystemParameters]::WorkArea.Left + 12) } }))
  Add-SettingRow $g 'Deck size' 'How big the tiles and critters are in the floating deck. Taskbar puts tiny critters right on the taskbar (or drag the bubble onto it).' $sizes ''

  Add-Section $g 'MIC'
  $models = New-Object System.Windows.Controls.StackPanel
  $models.Orientation = 'Horizontal'
  foreach ($m in @('tiny', 'base', 'small')) {
    [void]$models.Children.Add((New-Button $m ($m -eq [string]$script:Settings.micModel) $m { param($s, $e) $e.Handled = $true; Set-MicModel ([string]$s.Tag) }))
  }
  Add-SettingRow $g 'Whisper model' 'Turns what you say into text, on this PC. small gets Taglish best, tiny is the fastest.' $models ''
  $n = [DeckMci]::waveInGetNumDevs()
  $micLine = $(if ($n -gt 0) { "$n found. Click mic in the floating deck (or talk up top), speak, click again." } else { 'No microphone found.' })
  Add-SettingRow $g 'Microphone' $micLine $null ''

  Add-Section $g 'PHONE'
  Add-SettingRow $g 'Phone page' 'Every chat on your phone over your Wi-Fi: see them, answer their questions, send them a message.' (New-Switch ([bool]$script:Settings.phone)) 'phone'
  if ($script:Settings.phone) {
    Add-SettingRow $g 'Phone notifications' 'A push on your phone when a chat finishes or needs you, even away from home. Uses the free ntfy app.' (New-Switch ([bool]$script:Settings.phoneNotify)) 'phoneNotify'
    if ($script:Settings.phoneNotify) {
      Add-SettingRow $g 'Chat names in pushes' 'Off: "A chat is done". On: "K191 is done". ntfy.sh is public, so anyone who knows your topic could read them.' (New-Switch ([bool]$script:Settings.notifyTitles)) 'notifyTitles'
      Add-NotifyPanel $g
    }
    Add-PhonePanel $g
  }
}

# ---- Phone notifications (phone.py sends them; user, 2026-12-09) ----
function New-NotifyTopic {
  # Long and random: on ntfy.sh the topic name is the only lock.
  $script:Settings.notifyTopic = 'claude-deck-' + ([guid]::NewGuid().ToString('N')).Substring(0, 20)
  Save-DeckSettings
}

function Send-TestPush {
  try {
    $u = ([string]$script:Settings.notifyServer).TrimEnd('/') + '/' + [string]$script:Settings.notifyTopic
    [void](Invoke-RestMethod -Method Post -Uri $u -Body 'If you see this, pushes work. Tap a push to open the deck.' -Headers @{ Title = 'Claude Deck test'; Tags = 'tada' } -TimeoutSec 6)
    return 'Sent. It should be on your phone now.'
  } catch { return "Could not send: $($_.Exception.Message)" }
}

function Add-NotifyPanel($g) {
  $topic = [string]$script:Settings.notifyTopic
  $url = ([string]$script:Settings.notifyServer).TrimEnd('/') + '/' + $topic
  $box = New-Object System.Windows.Controls.Border
  $box.Background = Get-Brush '#121212'; $box.BorderBrush = Get-Brush $Line; $box.BorderThickness = 1
  $box.Padding = '18,16'; $box.Margin = '0,14,0,0'
  $sp = New-Object System.Windows.Controls.StackPanel
  [void]$sp.Children.Add((New-Text 'SUBSCRIBE IN THE NTFY APP' 10 $Gray 'Bold'))
  # A read-only box, so the topic can be selected and copied.
  $tb = New-Object System.Windows.Controls.TextBox
  $tb.Text = $topic; $tb.IsReadOnly = $true; $tb.FontFamily = $Mono; $tb.FontSize = 15
  $tb.Foreground = Get-Brush $NameInk; $tb.Background = [System.Windows.Media.Brushes]::Transparent; $tb.BorderThickness = 0; $tb.Margin = '0,6,0,0'
  [void]$sp.Children.Add($tb)
  $qr = New-Object System.Windows.Controls.Image
  $qr.Width = 150; $qr.Height = 150; $qr.HorizontalAlignment = 'Left'; $qr.Margin = '0,10,0,0'
  [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($qr, [System.Windows.Media.BitmapScalingMode]::NearestNeighbor)
  $png = Join-Path $DeckDir 'notify-qr.png'
  if ($topic -match '^[A-Za-z0-9_-]{16,64}$' -and $url -match '^https://') {
    try {
      $psi = New-Object System.Diagnostics.ProcessStartInfo
      $psi.FileName = $Python
      $psi.Arguments = "-I -c `"import segno,sys; segno.make(sys.argv[1], error='m').save(sys.argv[2], scale=6, border=2, dark='#000000', light='#ffffff')`" `"$url`" `"$png`""
      $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
      $p = [System.Diagnostics.Process]::Start($psi)
      if ($p.WaitForExit(8000) -and $p.ExitCode -eq 0 -and (Test-Path $png)) {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.CreateOptions = 'IgnoreImageCache'; $bmp.UriSource = New-Object System.Uri $png; $bmp.EndInit(); $bmp.Freeze()
        $qr.Source = $bmp; [void]$sp.Children.Add($qr)
      }
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) notify qr failed: $_" }
  }
  foreach ($line in @(
      '1. Install ntfy on your phone (Play Store or App Store, free).',
      '2. Scan the code, or in ntfy tap + and type the topic above (server ntfy.sh).',
      '3. Press send a test. Tapping a push opens the deck page (on your home Wi-Fi).',
      'Keep the topic to yourself: it is the only lock. New topic makes the old one go quiet.')) {
    $t = New-Text $line 11 $Gray
    $t.TextWrapping = 'Wrap'; $t.Margin = '0,6,0,0'
    [void]$sp.Children.Add($t)
  }
  $note = New-Text '' 11 $Orange
  $note.TextWrapping = 'Wrap'; $note.Margin = '0,8,0,0'
  $btns = New-Object System.Windows.Controls.StackPanel
  $btns.Orientation = 'Horizontal'; $btns.Margin = '0,14,0,0'
  $test = New-Button 'send a test' $true '' { param($s, $e) $e.Handled = $true; $s.Tag.Text = Send-TestPush }
  $test.Tag = $note
  [void]$btns.Children.Add($test)
  [void]$btns.Children.Add((New-Button 'new topic' $false '' { param($s, $e) $e.Handled = $true; New-NotifyTopic; Build-General }))
  [void]$sp.Children.Add($btns)
  [void]$sp.Children.Add($note)
  $box.Child = $sp
  [void]$g.Children.Add($box)
}

function Add-PhonePanel($g) {
  $box = New-Object System.Windows.Controls.Border
  $box.Background = Get-Brush '#121212'; $box.BorderBrush = Get-Brush $Line; $box.BorderThickness = 1
  $box.Padding = '18,16'; $box.Margin = '0,14,0,0'
  $sp = New-Object System.Windows.Controls.StackPanel
  [void]$sp.Children.Add((New-Text 'OPEN THIS ON YOUR PHONE' 10 $Gray 'Bold'))
  $script:PhoneUrl = New-Text '' 20 $NameInk 'SemiBold'
  $script:PhoneUrl.FontFamily = $Mono; $script:PhoneUrl.Margin = '0,6,0,0'
  [void]$sp.Children.Add($script:PhoneUrl)
  # A QR code of that link (user, 2026-12-03): point the phone camera at it.
  $script:PhoneQr = New-Object System.Windows.Controls.Image
  $script:PhoneQr.Width = 168; $script:PhoneQr.Height = 168
  $script:PhoneQr.HorizontalAlignment = 'Left'; $script:PhoneQr.Margin = '0,10,0,0'
  [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($script:PhoneQr, [System.Windows.Media.BitmapScalingMode]::NearestNeighbor)
  $script:PhoneQr.ToolTip = 'Scan with your phone camera'
  $script:QrFor = ''
  [void]$sp.Children.Add($script:PhoneQr)
  $pl = New-Text 'PIN' 10 $Gray 'Bold'
  $pl.Margin = '0,16,0,0'
  [void]$sp.Children.Add($pl)
  $script:PinText = New-Text '' 30 $Orange 'Bold'
  $script:PinText.FontFamily = $Mono
  [void]$sp.Children.Add($script:PinText)
  $script:PhoneNote = New-Text '' 11 $Orange
  $script:PhoneNote.TextWrapping = 'Wrap'; $script:PhoneNote.Margin = '0,8,0,0'
  [void]$sp.Children.Add($script:PhoneNote)
  foreach ($line in @(
      'Your phone has to be on the same Wi-Fi as this PC. Type the PIN once; after that the phone stays paired.',
      'First time only: Windows may ask to let Python through the firewall. Allow it on Private networks.',
      'Plain http, so use it on your home Wi-Fi, not public Wi-Fi.',
      'To talk from the phone, tap the mic on your phone keyboard in the message box.')) {
    $t = New-Text $line 11 $Gray
    $t.TextWrapping = 'Wrap'; $t.Margin = '0,6,0,0'
    [void]$sp.Children.Add($t)
  }
  $btns = New-Object System.Windows.Controls.StackPanel
  $btns.Orientation = 'Horizontal'; $btns.Margin = '0,14,0,0'
  [void]$btns.Children.Add((New-Button 'forget paired phones' $false '' {
        param($s, $e) $e.Handled = $true
        Remove-Item $PhoneDevices -Force -ErrorAction SilentlyContinue
        $script:PhoneNote.Text = 'Done. Every phone has to pair again with the PIN.'
      }))
  [void]$sp.Children.Add($btns)
  $box.Child = $sp
  [void]$g.Children.Add($box)
  Update-PhonePanel
}

# Draw the link as a QR code (Python's segno package) into phone-qr.png.
function Set-PhoneQr([string]$url) {
  if ($url -notmatch '^http://[0-9.]+:\d+/?$') { return }
  $png = Join-Path $DeckDir 'phone-qr.png'
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Python
    $psi.Arguments = "-I -c `"import segno,sys; segno.make(sys.argv[1], error='m').save(sys.argv[2], scale=6, border=2, dark='#000000', light='#ffffff')`" `"$url`" `"$png`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(8000)) { try { $p.Kill() } catch {}; return }
    if ($p.ExitCode -ne 0 -or -not (Test-Path $png)) { $script:PhoneNote.Text = 'No QR code: install it with  pip install segno'; return }
    $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
    $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.CreateOptions = 'IgnoreImageCache'; $bmp.UriSource = New-Object System.Uri $png; $bmp.EndInit(); $bmp.Freeze()
    $script:PhoneQr.Source = $bmp
    $script:QrFor = $url
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) qr failed: $_" }
}

function Update-PhonePanel {
  if (-not $script:PinText) { return }
  $i = Get-PhoneInfo
  $script:PhoneUrl.Text = $(if ($i.url) { $i.url } else { 'starting...' })
  if ($i.url -and $i.url -ne $script:QrFor) { Set-PhoneQr ([string]$i.url) }
  elseif (-not $i.url) { $script:PhoneQr.Source = $null; $script:QrFor = '' }
  $script:PinText.Text = $(if ($i.pin.Length -eq 6) { $i.pin.Substring(0, 3) + ' ' + $i.pin.Substring(3) } else { '--- ---' })
  if ($i.error) { $script:PhoneNote.Text = $i.error }
  elseif ($script:PhoneNote.Text -notlike 'Done.*') { $script:PhoneNote.Text = '' }
}

# Called every 2 s by the deck's timer.
function Update-Pages {
  if (-not $homeWin.IsVisible) { return }
  if ($script:Page -eq 'general') { Update-PhonePanel }
}

# ---- Troubleshoot --------------------------------------------------------------

function Add-CheckRow($body, [string]$label, [string]$value, [bool]$ok) {
  $wrap = New-Object System.Windows.Controls.Border
  $wrap.BorderBrush = Get-Brush $Line; $wrap.BorderThickness = '0,0,0,1'; $wrap.Padding = '0,9,0,9'
  $row = New-Object System.Windows.Controls.DockPanel
  $l = New-Text $label 12 $Gray
  $l.Width = 170
  [void]$row.Children.Add($l)
  $v = New-Text $value 12 $(if ($ok) { $NameInk } else { $Orange })
  $v.FontFamily = $Mono; $v.TextWrapping = 'Wrap'
  [void]$row.Children.Add($v)
  $wrap.Child = $row
  [void]$body.Children.Add($wrap)
}

# A headless console (user, 2026-12-03: the deck and a terminal showed as two
# apps): on Windows 11 a plain powershell.exe opens a Windows Terminal window
# that -WindowStyle Hidden does not hide, and closing it kills the deck.
function Restart-Deck {
  $deck = Join-Path $Here 'ClaudeDeck.ps1'
  # Let go of the one-deck lock first, so the new deck can take it.
  try { $script:Mutex.ReleaseMutex(); $script:Mutex.Dispose(); $script:Mutex = $null } catch {}
  Start-Process (Join-Path $env:WINDIR 'System32\conhost.exe') -ArgumentList "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File `"$deck`""
  $window.Close()
}

function Build-Trouble {
  $t = $hw.TroubleBody
  $t.Children.Clear()
  [void]$t.Children.Add((New-Head 'When something ' 'breaks' '.' 28))

  Add-Section $t 'CHECKS'
  $files = @(foreach ($d in $StoreDirs) { if (Test-Path $d) { Get-ChildItem $d -Filter 'session-deck*.json' -ErrorAction SilentlyContinue } })
  $list = @(Get-Agents)
  $modOk = Test-Path (Join-Path $env:USERPROFILE '.claude\mods\session-deck\hooks\register.tsx')
  $ans = @(Get-ChildItem $AnswerDir -Filter *.json -ErrorAction SilentlyContinue).Count
  $say = @(Get-ChildItem $SayDir -Filter *.json -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 0 }).Count
  $py = Test-Path $Python
  $mics = [DeckMci]::waveInGetNumDevs()
  $ph = Get-PhoneInfo
  Add-CheckRow $t 'deck' "running, pid $PID" $true
  Add-CheckRow $t 'chats' "$($list.Count) live, from $($files.Count) store file(s)" ($files.Count -gt 0)
  Add-CheckRow $t 'mod' $(if ($modOk) { 'lasting copy found, new chats load it' } else { 'missing: .claude\mods\session-deck' }) $modOk
  Add-CheckRow $t 'answers waiting' "$ans (a waiting chat takes its answer within a second)" $true
  Add-CheckRow $t 'messages waiting' "$say (a chat takes its message when it is free)" $true
  Add-CheckRow $t 'python' $(if ($py) { $Python } else { 'not found: the mic and the phone page need it' }) $py
  Add-CheckRow $t 'microphone' "$mics found" ($mics -gt 0)
  $upd = Get-UpdateInfo
  Add-CheckRow $t 'update' $(if (-not $upd) { 'not checked yet' } elseif ([int]$upd.behind -gt 0) { "$([int]$upd.behind) new change(s) on GitHub: $(@($upd.subjects)[0])" } elseif ($upd.error) { [string]$upd.error } else { 'up to date' }) (-not ($upd -and $upd.error))
  Add-CheckRow $t 'phone page' $(if ($ph.on) { "on, $($ph.url)" } elseif ($ph.error) { $ph.error } else { 'off (turn it on in General)' }) (-not $ph.error)

  Add-Section $t 'FIXES'
  $btns = New-Object System.Windows.Controls.StackPanel
  $btns.Orientation = 'Horizontal'; $btns.Margin = '0,10,0,0'
  [void]$btns.Children.Add((New-Button 'restart deck' $true '' { param($s, $e) $e.Handled = $true; Restart-Deck }))
  if ($upd -and [int]$upd.behind -gt 0) {
    [void]$btns.Children.Add((New-Button 'update deck' $true '' { param($s, $e) $e.Handled = $true; Install-DeckUpdate }))
  } else {
    [void]$btns.Children.Add((New-Button 'check for updates' $false '' { param($s, $e) $e.Handled = $true; Start-UpdateCheck; Show-Chat 'update' 'Checking GitHub. Open Troubleshoot again in a few seconds.' }))
  }
  [void]$btns.Children.Add((New-Button 'open deck folder' $false '' { param($s, $e) $e.Handled = $true; Start-Process explorer.exe $DeckDir }))
  [void]$btns.Children.Add((New-Button 'clear stuck answers' $false '' {
        param($s, $e) $e.Handled = $true
        Get-ChildItem $AnswerDir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        Get-ChildItem $SayDir -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        Build-Trouble
      }))
  [void]$t.Children.Add($btns)

  Add-Section $t 'LOG'
  $box = New-Object System.Windows.Controls.Border
  $box.Background = Get-Brush '#121212'; $box.BorderBrush = Get-Brush $Line; $box.BorderThickness = 1
  $box.Padding = '12,10'; $box.Margin = '0,8,0,0'
  $tb = New-Object System.Windows.Controls.TextBox
  $tb.IsReadOnly = $true; $tb.TextWrapping = 'Wrap'; $tb.BorderThickness = 0
  $tb.Background = [System.Windows.Media.Brushes]::Transparent; $tb.Foreground = Get-Brush $Gray
  $tb.FontFamily = $Mono; $tb.FontSize = 11
  $tail = @()
  if (Test-Path $Log) { $tail = @(Get-Content $Log -Tail 30 -ErrorAction SilentlyContinue) }
  $tb.Text = $(if ($tail.Count) { $tail -join "`r`n" } else { 'Nothing logged. Errors land in ClaudeDeck.log in the deck folder.' })
  $box.Child = $tb
  [void]$t.Children.Add($box)
}
