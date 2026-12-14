# Claude Deck, the full window: Home, Agents, About, and the answer cards.
# Dot-sourced by ClaudeDeck.ps1 (same process, same timers and sprites).
# Copied from agents-deck's full app (user's screenshots, 2026-12-03): a
# sidebar, a stat bar, the tile grid and the "Three need you." list. Click a
# chat that needs you to open its card: a permission ("run this command?",
# 1 yes / 2 yes and don't ask again / 3 no) or a question (its options, send).
# An answer goes to that chat's waiting hook as answers\<askId>.json; only a
# click (or 1-3 / Enter on the open card) writes one. Kept ASCII-only.

$AnswerDir = Join-Path $env:USERPROFILE '.claude\claude-deck\answers'
# Agent Bay's black and white theme (user, 2026-12-03), square corners kept.
$Mono = 'Cascadia Mono, Consolas'
$Panel = '#181818'
$Line = '#262626'
$Line2 = '#363636'
$Br = '#444444'
$Ink2 = '#5D5D5D'
$Words = @('Nobody', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve')

# Answers nobody picked up (the chat stopped waiting first) go after 10 minutes.
if (Test-Path $AnswerDir) {
  Get-ChildItem $AnswerDir -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '\.json(\.tmp)?$' -and $_.LastWriteTime -lt (Get-Date).AddMinutes(-10) } |
    Remove-Item -Force -ErrorAction SilentlyContinue
} else { [void](New-Item -ItemType Directory -Path $AnswerDir -Force) }

# One answer for one waiting prompt. Written to a temp name and renamed, so the
# waiter never reads half a file.
function Send-Answer([string]$askId, [hashtable]$payload) {
  if ($askId -notmatch '^[a-z0-9-]{8,64}$') { return $false }
  try {
    $payload.askId = $askId
    $file = Join-Path $AnswerDir "$askId.json"
    $tmp = "$file.tmp"
    [System.IO.File]::WriteAllText($tmp, ($payload | ConvertTo-Json -Depth 6 -Compress), (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $file -Force
    return $true
  } catch {
    Add-Content -Path $Log -Value "$(Get-Date -Format s) answer failed: $_"
    return $false
  }
}

function New-Text([string]$text, [double]$size, $ink, [string]$weight = 'Normal') {
  $t = New-Object System.Windows.Controls.TextBlock
  $t.Text = $text
  $t.FontSize = $size
  $t.FontWeight = $weight
  $t.Foreground = $(if ($ink -is [string]) { Get-Brush $ink } else { $ink })
  return $t
}

# A heading with one word in gray, Agent Bay style: "Three need you."
function New-Head([string]$plain, [string]$accent, [string]$tail, [double]$size) {
  $t = New-Object System.Windows.Controls.TextBlock
  $t.FontWeight = 'SemiBold'
  $t.FontSize = $size
  $t.TextWrapping = 'Wrap'
  $t.Foreground = Get-Brush $NameInk
  Set-HeadText $t $plain $accent $tail
  return $t
}

function Set-HeadText($t, [string]$plain, [string]$accent, [string]$tail) {
  $t.Inlines.Clear()
  if ($plain) { [void]$t.Inlines.Add((New-Object System.Windows.Documents.Run $plain)) }
  $r = New-Object System.Windows.Documents.Run $accent
  $r.Foreground = Get-Brush $Gray
  [void]$t.Inlines.Add($r)
  if ($tail) { [void]$t.Inlines.Add((New-Object System.Windows.Documents.Run $tail)) }
}

function Get-Age([double]$ms) {
  if ($ms -le 0) { return '' }
  $s = ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - $ms) / 1000
  if ($s -lt 60) { return "$([int][Math]::Max(0, [Math]::Floor($s)))s" }
  if ($s -lt 3600) { return "$([int][Math]::Floor($s / 60))m" }
  if ($s -lt 86400) { return "$([int][Math]::Floor($s / 3600))h" }
  return "$([int][Math]::Floor($s / 86400))d"
}

# When the chat started waiting, or finished.
function Get-Since($a) {
  if ($a.ask -and $a.ask.askedAt) { return [double]$a.ask.askedAt }
  if ($a.since) { return [double]$a.since }
  return [double]$a.updatedAt
}

function Get-Leaf([string]$path) {
  $parts = @($path -split '[\\/]' | Where-Object { $_ })
  if ($parts.Count) { return $parts[-1] }
  return $path
}

function Get-ToolShort([string]$tool) {
  if ($tool -match '^mcp__.+__(.+)$') { return $Matches[1] }
  return $tool
}

# "run this command?", the last word in orange italics like the reference.
function Get-PermHead([string]$tool) {
  switch -Regex ($tool) {
    '^(Bash|PowerShell)$' { return @('run this ', 'command') }
    '^(Edit|MultiEdit)$' { return @('edit this ', 'file') }
    '^Write$' { return @('write this ', 'file') }
    '^NotebookEdit$' { return @('edit this ', 'notebook') }
    '^Read$' { return @('read this ', 'file') }
    '^(Glob|Grep)$' { return @('search these ', 'files') }
    '^WebFetch$' { return @('open this ', 'page') }
    '^WebSearch$' { return @('search the ', 'web') }
  }
  return @('use ', (Get-ToolShort $tool))
}

# The chat's own character for the lists (scale 0.5) and the card (scale 1).
function New-Sprite($a, [double]$scale) {
  return New-Character $a ([Math]::Max(2, [Math]::Round(6 * $scale))) $false
}

function Add-Columns($grid, [object[]]$widths) {
  foreach ($w in $widths) {
    $c = New-Object System.Windows.Controls.ColumnDefinition
    $c.Width = [string]$w
    [void]$grid.ColumnDefinitions.Add($c)
  }
}

[xml]$homeXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Claude Deck" Width="1240" Height="760" MinWidth="1000" MinHeight="560"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        Background="#0B0B0B" Foreground="#EEEEEE" FontFamily="Segoe UI"
        TextOptions.TextFormattingMode="Display" ShowInTaskbar="True">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="0" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Border BorderBrush="#262626" BorderThickness="1" Background="#0B0B0B">
    <DockPanel>
      <Border x:Name="SideBar" DockPanel.Dock="Left" Width="208" Background="#121212" BorderBrush="#262626" BorderThickness="0,0,1,0" ClipToBounds="True">
        <DockPanel Margin="14,18,14,16">
          <StackPanel DockPanel.Dock="Top" Margin="0,0,0,16">
            <StackPanel x:Name="SideHead" Orientation="Horizontal" Margin="5,0,0,10" Cursor="Hand" Background="Transparent" ToolTip="Open the floating deck">
              <Canvas x:Name="Logo" Width="36" Height="20" VerticalAlignment="Center"/>
              <TextBlock x:Name="SideTitle" Text="claude deck" Margin="10,0,0,0" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center" TextWrapping="NoWrap"/>
            </StackPanel>
            <Border x:Name="SideToggle" Width="26" Height="26" HorizontalAlignment="Right" Cursor="Hand" Background="#1A1A1A" BorderBrush="#262626" BorderThickness="1">
              <TextBlock x:Name="SideToggleGlyph" Text="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="#8D8D8D" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </StackPanel>
          <TextBlock DockPanel.Dock="Bottom" x:Name="Version" Margin="8,0,0,0" Foreground="#5D5D5D" FontSize="10" TextWrapping="NoWrap"/>
          <StackPanel>
            <TextBlock x:Name="LblDeck" Text="DECK" Foreground="#5D5D5D" FontSize="10" Margin="10,0,0,8"/>
            <Border x:Name="NavHome" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <Border x:Name="NavBadge" DockPanel.Dock="Right" MinWidth="18" Height="18" Padding="4,0" Background="#FF5A0A" Visibility="Collapsed">
                  <TextBlock x:Name="NavBadgeText" Foreground="#0B0B0B" FontWeight="Bold" FontSize="10" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <TextBlock x:Name="IcHome" Text="&#xE80F;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavHomeText" Text="Home" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavAgents" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcAgents" Text="&#xE716;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavAgentsText" Text="Agents" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavClients" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcClients" Text="&#xE77B;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavClientsText" Text="Clients" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavLibrary" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcLibrary" Text="&#xE8F1;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavLibraryText" Text="Library" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavTemplates" Visibility="Collapsed" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcTemplates" Text="&#xE8A5;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavTemplatesText" Text="Templates" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavStats" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcStats" Text="&#xE9D9;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavStatsText" Text="Stats" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap" Foreground="#8D8D8D"/>
              </DockPanel>
            </Border>
            <TextBlock x:Name="LblApp" Text="APP" Foreground="#5D5D5D" FontSize="10" Margin="10,24,0,8"/>
            <Border x:Name="NavGeneral" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcGeneral" Text="&#xE713;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavGeneralText" Text="General" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavTrouble" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcTrouble" Text="&#xE897;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavTroubleText" Text="Troubleshoot" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
            <Border x:Name="NavAbout" Padding="10,8" Cursor="Hand" Background="Transparent">
              <DockPanel>
                <TextBlock x:Name="IcAbout" Text="&#xE946;" FontFamily="Segoe MDL2 Assets" FontSize="14" Width="20" Foreground="#8D8D8D" VerticalAlignment="Center"/>
                <TextBlock x:Name="NavAboutText" Text="About" Margin="10,0,0,0" FontSize="12" VerticalAlignment="Center" TextWrapping="NoWrap"/>
              </DockPanel>
            </Border>
          </StackPanel>
        </DockPanel>
      </Border>
      <Grid DockPanel.Dock="Top" x:Name="TopBar" Height="50" Background="#0B0B0B">
        <Border BorderBrush="#262626" BorderThickness="0,0,0,1"/>
        <StackPanel Orientation="Horizontal" Margin="28,0,0,0" VerticalAlignment="Center">
          <TextBlock x:Name="StatNeeds" FontWeight="Bold" FontSize="11"/>
          <TextBlock x:Name="StatWorking" Margin="30,0,0,0" Foreground="#8D8D8D" FontSize="11"/>
          <TextBlock x:Name="StatDone" Margin="30,0,0,0" Foreground="#8D8D8D" FontSize="11"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,6,0">
          <TextBlock x:Name="StatRun" Foreground="#5D5D5D" FontSize="11" VerticalAlignment="Center" Margin="0,0,14,0"/>
          <Border x:Name="LinkButton" Background="#0B0B0B" BorderBrush="#444444" BorderThickness="1" Padding="11,3" Cursor="Hand" VerticalAlignment="Center" Margin="0,0,10,0"
                  ToolTip="Put another Claude chat on the deck">
            <TextBlock Text="link chats" Foreground="#EEEEEE" FontSize="11" FontWeight="SemiBold"/>
          </Border>
          <Border x:Name="TalkButton" Background="#EEEEEE" Padding="11,4" Cursor="Hand" VerticalAlignment="Center" Margin="0,0,12,0"
                  ToolTip="Talk to a chat: type it, pick the chat, send">
            <TextBlock Text="talk" Foreground="#121212" FontSize="11" FontWeight="SemiBold"/>
          </Border>
          <TextBlock x:Name="MinButton" Text="&#x2013;" Width="34" TextAlignment="Center" Foreground="#8D8D8D" FontSize="14"
                     Cursor="Hand" ToolTip="Minimize" VerticalAlignment="Center"/>
          <TextBlock x:Name="HideButton" Text="&#x00D7;" Width="34" TextAlignment="Center" Foreground="#8D8D8D" FontSize="15"
                     Cursor="Hand" ToolTip="Close this window (the floating deck stays)" VerticalAlignment="Center"/>
        </StackPanel>
      </Grid>
      <Grid>
        <Grid x:Name="PageHome">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="370"/>
          </Grid.ColumnDefinitions>
          <ScrollViewer x:Name="TileScroll" VerticalScrollBarVisibility="Auto" Padding="24,20,24,20">
            <WrapPanel x:Name="HomeTiles"/>
          </ScrollViewer>
          <Border Grid.Column="1" BorderBrush="#262626" BorderThickness="1,0,0,0">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <StackPanel Margin="24,22,24,24">
                <TextBlock x:Name="LimitChip" Foreground="#8D8D8D" FontSize="11" Margin="0,0,0,10" ToolTip="Tokens in your current 5-hour Claude window (from local transcripts)"/>
                <TextBlock x:Name="NeedHead" FontWeight="SemiBold" FontSize="28" TextWrapping="Wrap" Margin="0,0,0,20"/>
                <TextBlock x:Name="NeedLabel" Text="NEEDS YOU" Foreground="#FF5A0A" FontSize="10" FontWeight="Bold" Margin="0,0,0,8"/>
                <StackPanel x:Name="NeedList"/>
                <TextBlock x:Name="ReadyLabel" Text="READY FOR YOU" Foreground="#8D8D8D" FontSize="10" FontWeight="Bold" Margin="0,18,0,8"/>
                <StackPanel x:Name="ReadyList"/>
                <TextBlock x:Name="ProjLabel" Text="PROJECTS (click to resume)" Foreground="#8D8D8D" FontSize="10" FontWeight="Bold" Margin="0,18,0,8" Visibility="Collapsed"/>
                <StackPanel x:Name="ProjList"/>
              </StackPanel>
            </ScrollViewer>
          </Border>
        </Grid>
        <ScrollViewer x:Name="PageAgents" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="AgentRows" Margin="28,22,28,24"/>
        </ScrollViewer>
        <ScrollViewer x:Name="PageAbout" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="AboutBody" Margin="40,30,40,30" MaxWidth="720" HorizontalAlignment="Left"/>
        </ScrollViewer>
        <ScrollViewer x:Name="PageGeneral" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="GeneralBody" Margin="40,30,40,30" Width="640" HorizontalAlignment="Left"/>
        </ScrollViewer>
        <ScrollViewer x:Name="PageTrouble" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="TroubleBody" Margin="40,30,40,30" Width="720" HorizontalAlignment="Left"/>
        </ScrollViewer>
        <ScrollViewer x:Name="PageTemplates" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="TemplatesBody" Margin="28,22,28,24"/>
        </ScrollViewer>
        <Grid x:Name="PageLibrary" Visibility="Collapsed" Background="#0B0B0B"/>
        <Grid x:Name="PageClients" Visibility="Collapsed" Background="#0B0B0B"/>
        <ScrollViewer x:Name="PageCard" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="CardBody" Margin="44,26,44,30" Width="700" HorizontalAlignment="Left"/>
        </ScrollViewer>
      </Grid>
    </DockPanel>
  </Border>
</Window>
"@

$homeWin = [System.Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $homeXaml))
try { $homeWin.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri (Join-Path $Art 'logo.ico'))) } catch {}
$hw = @{}
foreach ($name in @('SideBar', 'SideHead', 'SideTitle', 'SideToggle', 'SideToggleGlyph', 'LblDeck', 'LblApp', 'IcHome', 'IcAgents', 'IcClients', 'IcLibrary', 'IcTemplates', 'IcGeneral', 'IcTrouble', 'IcAbout', 'NavStats', 'NavStatsText', 'IcStats', 'Logo', 'Version', 'NavHome', 'NavAgents', 'NavAbout', 'NavHomeText', 'NavAgentsText', 'NavAboutText',
    'NavBadge', 'NavBadgeText', 'TopBar', 'StatNeeds', 'StatWorking', 'StatDone', 'StatRun', 'MinButton', 'HideButton',
    'LimitChip', 'PageHome', 'PageAgents', 'PageAbout', 'PageCard', 'TileScroll', 'HomeTiles', 'NeedHead', 'NeedLabel', 'NeedList',
    'ReadyLabel', 'ReadyList', 'ProjLabel', 'ProjList', 'AgentRows', 'AboutBody', 'CardBody',
    'NavClients', 'NavClientsText', 'PageClients', 'NavLibrary', 'NavLibraryText', 'PageLibrary', 'NavTemplates', 'NavTemplatesText', 'PageTemplates', 'TemplatesBody', 'NavGeneral', 'NavGeneralText', 'NavTrouble', 'NavTroubleText', 'PageGeneral', 'PageTrouble', 'GeneralBody', 'TroubleBody', 'TalkButton', 'LinkButton')) {
  $hw[$name] = $homeWin.FindName($name)
}
[System.Windows.Media.RenderOptions]::SetEdgeMode($hw.Logo, [System.Windows.Media.EdgeMode]::Aliased)
Add-Pixels $hw.Logo $Critter 0 0 2 4 @{ O = $orangeBrush }
# 2026-12-03: the user's own logo (transparent pixel pig) replaces the drawn critter.
try {
  $logoBmp = New-Object System.Windows.Media.Imaging.BitmapImage
  $logoBmp.BeginInit(); $logoBmp.CacheOption = 'OnLoad'; $logoBmp.UriSource = New-Object System.Uri (Join-Path $Art 'logo.png'); $logoBmp.EndInit()
  $logoImg = New-Object System.Windows.Controls.Image
  $logoImg.Source = $logoBmp; $logoImg.Width = 26; $logoImg.Height = 26
  [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($logoImg, [System.Windows.Media.BitmapScalingMode]::NearestNeighbor)
  [void]$hw.Logo.Children.Clear(); $hw.Logo.Width = 30; $hw.Logo.Height = 26
  [void]$hw.Logo.Children.Add($logoImg)
} catch {}
$hw.Version.Text = "v0.3 $Dot windows"

$script:Page = 'home'
$script:Quitting = $false
$script:LastList = @()
$script:AgeLabels = New-Object System.Collections.ArrayList
$script:CardId = ''
$script:CardAsk = ''
$script:CardOpen = $false
$script:CardKind = ''
$script:CardState = $null
$script:CardSprite = $null
$script:CardAge = $null
$script:CardKeys = @{}
$script:SendLabel = $null
$script:SendBox = $null

# Window chrome: drag by the top bar; the x hides it (the floating deck runs on).
$hw.TopBar.Add_MouseLeftButtonDown({ try { $homeWin.DragMove() } catch {} })
$hw.MinButton.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $homeWin.WindowState = 'Minimized' })
$hw.HideButton.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $homeWin.Hide() })
$homeWin.Add_Closing({ param($s, $e) if (-not $script:Quitting) { $e.Cancel = $true; $homeWin.Hide() } })
$hw.NavHome.Add_MouseLeftButtonUp({ Set-Page 'home' })
$hw.NavAgents.Add_MouseLeftButtonUp({ Set-Page 'agents' })
$hw.NavAbout.Add_MouseLeftButtonUp({ Set-Page 'about' })
# Clients: a small choice opens next to the button (browser tab, or the Deck's own app window).
$hw.NavClients.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
$hw.NavClients.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { if ($script:ClientPop -and $script:ClientPop.IsOpen) { $script:ClientPop.IsOpen = $false } else { Show-ClientChoice } } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) clients menu failed: $_" } })
$hw.NavGeneral.Add_MouseLeftButtonUp({ Set-Page 'general' })
$hw.NavTrouble.Add_MouseLeftButtonUp({ Set-Page 'trouble' })
$hw.TalkButton.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; Start-TalkFromHome })
$hw.TileScroll.Add_SizeChanged({ Set-HomeEmpties })

# Client Finder (user, 2026-12-10): clients\server.py is a tiny local website (Python stdlib only, about 100 KB). Started hidden
# with pythonw; if it already runs, the script just opens the page. Data stays in clients\leads.json.
function Test-ClientPort {
  try { $c = New-Object System.Net.Sockets.TcpClient; $r = $c.BeginConnect('127.0.0.1', 8800, $null, $null); $ok = $r.AsyncWaitHandle.WaitOne(300) -and $c.Connected; $c.Close(); return $ok } catch { return $false }
}

function Find-AppBrowser {
  foreach ($p in @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe")) {
    if (Test-Path -LiteralPath $p) { return $p }
  }
  return $null
}

# The Client Finder as a page inside the Deck's full window (user, 2026-12-10: "sa project mismo, hindi sa bagong floating window").
# A WebView2 control sits in PageClients. WebView2's runtime ships with Windows 11 and Edge; its small .NET wrapper (about 750 KB)
# is copied once from the copy Microsoft Office carries into %LOCALAPPDATA%\ClaudeDeck\webview2, never into this repo.
# Returns $false when it cannot (no Office copy), and the caller then falls back to an Edge app window.
function Import-WebView2 {
  try {
    $dir = Join-Path $env:LOCALAPPDATA 'ClaudeDeck\webview2'
    $need = @('Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll', 'WebView2Loader.dll')
    if (@($need | Where-Object { -not (Test-Path -LiteralPath (Join-Path $dir $_)) }).Count) {
      $from = Get-ChildItem "$env:ProgramFiles\Microsoft Office\root" -Recurse -Filter 'Microsoft.Web.WebView2.WinForms.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
      if (-not $from) { return $false }
      New-Item -ItemType Directory -Force $dir | Out-Null
      foreach ($f in $need) { Copy-Item -LiteralPath (Join-Path $from.DirectoryName $f) $dir -Force }
    }
    Add-Type -AssemblyName System.Windows.Forms, WindowsFormsIntegration
    Add-Type -Path (Join-Path $dir 'Microsoft.Web.WebView2.Core.dll')
    Add-Type -Path (Join-Path $dir 'Microsoft.Web.WebView2.WinForms.dll')
    if ($env:PATH -notlike "*$dir*") { $env:PATH = $dir + ';' + $env:PATH }
    return $true
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) webview2 load failed: $_"; return $false }
}

function Initialize-ClientsView {
  if ($script:ClientWeb) { return $true }
  try {
    if (-not (Import-WebView2)) { return $false }
    $hostCtl = New-Object System.Windows.Forms.Integration.WindowsFormsHost
    $wv = New-Object Microsoft.Web.WebView2.WinForms.WebView2
    $props = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
    $props.UserDataFolder = Join-Path $env:LOCALAPPDATA 'ClaudeDeck\clients-webview'
    $wv.CreationProperties = $props
    $hostCtl.Child = $wv
    [void]$hw.PageClients.Children.Add($hostCtl)
    $script:ClientWeb = $wv
    $wv.Source = [Uri]'http://127.0.0.1:8800'
    return $true
  } catch {
    Add-Content -Path $Log -Value "$(Get-Date -Format s) clients view failed: $_"
    $script:ClientWeb = $null
    return $false
  }
}

# Starts the local server if it is down (hidden, pythonw). Returns $true when the port answers.
function Start-ClientServer {
  if (Test-ClientPort) { return $true }
  $py = $Python
  $pyw = $py -replace 'python\.exe$', 'pythonw.exe'
  if (Test-Path -LiteralPath $pyw) { $py = $pyw }
  $srv = Join-Path $Here 'clients\server.py'
  if (-not (Test-Path -LiteralPath $srv)) { return $false }
  Start-Process $py -ArgumentList ('"' + $srv + '" --no-open') -WindowStyle Hidden
  for ($i = 0; $i -lt 25 -and -not (Test-ClientPort); $i++) { Start-Sleep -Milliseconds 200 }
  return (Test-ClientPort)
}

# The sidebar's Clients: shows the page inside the Deck. Fallbacks, in order: an Edge app window, then the default browser.
function Open-ClientsPage {
  try {
    if (-not (Start-ClientServer)) { return }
    if (Initialize-ClientsView) { Show-Home 'clients'; return }
    $url = 'http://127.0.0.1:8800'
    $exe = Find-AppBrowser
    if ($exe) {
      $prof = Join-Path $env:LOCALAPPDATA 'ClaudeDeck\clients-window'
      Start-Process $exe -ArgumentList @("--app=$url", "--user-data-dir=`"$prof`"", '--window-size=1200,860', '--no-first-run', '--no-default-browser-check')
    } else { Start-Process $url }
  } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) client finder failed: $_" }
}

# Clients asks where to open: the browser, or the page inside the Deck (user, 2026-12-10).
function Show-ClientChoice {
  $pop = New-Object System.Windows.Controls.Primitives.Popup
  $pop.PlacementTarget = $hw.NavClients; $pop.Placement = 'Right'; $pop.StaysOpen = $false
  $box = New-Object System.Windows.Controls.Border
  $box.Width = 230; $box.Background = Get-Brush '#121212'; $box.BorderBrush = Get-Brush '#363636'; $box.BorderThickness = 1; $box.Padding = '6'
  $sp = New-Object System.Windows.Controls.StackPanel
  $head = New-Text 'OPEN CLIENT FINDER' 10 $Gray 'Bold'; $head.Margin = '8,4,8,6'
  [void]$sp.Children.Add($head)
  foreach ($opt in @(@('Open in browser', 'browser'), @('Open here in Claude Deck', 'window'))) {
    $row = New-Object System.Windows.Controls.Border
    $row.Padding = '8,8'; $row.Cursor = 'Hand'; $row.Background = [System.Windows.Media.Brushes]::Transparent; $row.Tag = $opt[1]
    $row.Child = New-Text $opt[0] 12 $NameInk 'Normal'
    $row.Add_MouseEnter({ param($s, $e) $s.Background = Get-Brush '#262626' })
    $row.Add_MouseLeave({ param($s, $e) $s.Background = [System.Windows.Media.Brushes]::Transparent })
    $row.Add_PreviewMouseLeftButtonDown({
      param($s, $e)
      $e.Handled = $true; $script:ClientPop.IsOpen = $false
      try {
        if ([string]$s.Tag -eq 'window') { Open-ClientsPage }
        elseif (Start-ClientServer) { Start-Process 'http://127.0.0.1:8800' }
      } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) client choice failed: $_" }
    })
    [void]$sp.Children.Add($row)
  }
  $box.Child = $sp; $pop.Child = $box
  $script:ClientPop = $pop
  $pop.IsOpen = $true
}

# Library (user, 2026-12-10): aitmpl.com (Claude Code Templates: agents, commands, skills, MCPs) as a page inside the Deck.
# Same WebView2 as Clients; falls back to the default browser when WebView2 is not available.
function Open-LibraryPage {
  try {
    if (-not $script:LibraryWeb) {
      if (-not (Import-WebView2)) { Start-Process 'https://www.aitmpl.com/'; return }
      $hostCtl = New-Object System.Windows.Forms.Integration.WindowsFormsHost
      $wv = New-Object Microsoft.Web.WebView2.WinForms.WebView2
      $props = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
      $props.UserDataFolder = Join-Path $env:LOCALAPPDATA 'ClaudeDeck\library-webview'
      $wv.CreationProperties = $props
      $hostCtl.Child = $wv
      [void]$hw.PageLibrary.Children.Add($hostCtl)
      $script:LibraryWeb = $wv
      $wv.Source = [Uri]'https://www.aitmpl.com/'
    }
    Show-Home 'library'
  } catch {
    Add-Content -Path $Log -Value "$(Get-Date -Format s) library page failed: $_"
    try { Start-Process 'https://www.aitmpl.com/' } catch {}
  }
}
$hw.NavLibrary.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Open-LibraryPage })

function Set-Page([string]$name) {
  $script:Page = $name
  $hw.PageHome.Visibility = $(if ($name -eq 'home') { 'Visible' } else { 'Collapsed' })
  $hw.PageAgents.Visibility = $(if ($name -eq 'agents') { 'Visible' } else { 'Collapsed' })
  $hw.PageAbout.Visibility = $(if ($name -eq 'about') { 'Visible' } else { 'Collapsed' })
  $hw.PageCard.Visibility = $(if ($name -eq 'card') { 'Visible' } else { 'Collapsed' })
  $hw.PageGeneral.Visibility = $(if ($name -eq 'general') { 'Visible' } else { 'Collapsed' })
  $hw.PageTrouble.Visibility = $(if ($name -eq 'trouble') { 'Visible' } else { 'Collapsed' })
  $hw.PageClients.Visibility = $(if ($name -eq 'clients') { 'Visible' } else { 'Collapsed' })
  $hw.PageLibrary.Visibility = $(if ($name -eq 'library') { 'Visible' } else { 'Collapsed' })
  $hw.PageTemplates.Visibility = $(if ($name -eq 'templates') { 'Visible' } else { 'Collapsed' })
  # Built from DeckTalk.ps1 each time they open, so they show what is true now.
  if ($name -eq 'templates') { try { Build-Templates } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) templates page failed: $_" } }
  if ($name -eq 'general') { Build-General } elseif ($name -eq 'trouble') { Build-Trouble }
  foreach ($nav in @(@('home', 'NavHome', 'NavHomeText'), @('agents', 'NavAgents', 'NavAgentsText'), @('about', 'NavAbout', 'NavAboutText'),
      @('general', 'NavGeneral', 'NavGeneralText'), @('trouble', 'NavTrouble', 'NavTroubleText'), @('clients', 'NavClients', 'NavClientsText'), @('library', 'NavLibrary', 'NavLibraryText'), @('templates', 'NavTemplates', 'NavTemplatesText'))) {
    $on = ($nav[0] -eq $name) -or ($name -eq 'card' -and $nav[0] -eq 'home')
    $hw[$nav[1]].Background = $(if ($on) { Get-Brush $Line } else { [System.Windows.Media.Brushes]::Transparent })
    $hw[$nav[2]].Foreground = $(if ($on) { Get-Brush $NameInk } else { Get-Brush $Gray })
    if ($hw[$nav[2]].Tag) { $hw[$nav[2]].Tag.Foreground = $hw[$nav[2]].Foreground }
  }
}

function Show-Home([string]$page = 'home') {
  Set-Page $page
  if (-not $homeWin.IsVisible) { $homeWin.Show() }
  if ($homeWin.WindowState -eq 'Minimized') { $homeWin.WindowState = 'Normal' }
  [void]$homeWin.Activate()
}

# An open question opens its card; any other chat opens in Claude (a done one
# is marked checked too), like the floating deck's tiles.
function Open-Chat($a) {
  if ($a.status -eq 'needs' -and $a.ask -and $a.ask.kind -eq 'question' -and $a.ask.open) { Show-Card ([string]$a.id) }
  else { Open-ChatTile $a }
}

# ---- Home -------------------------------------------------------------------

# Empty tiles fill the last row and add one more, like the reference.
function Set-HomeEmpties {
  $p = $hw.HomeTiles
  for ($i = $p.Children.Count - 1; $i -ge 0; $i--) { if ($p.Children[$i].Uid -eq 'empty') { $p.Children.RemoveAt($i) } }
  $n = $p.Children.Count
  $w = $hw.TileScroll.ActualWidth - 48
  $cols = $(if ($w -gt 0) { [Math]::Max(1, [Math]::Floor($w / ($TW + 8))) } else { 4 })
  # No blank tiles (user, 2026-12-03); this only clears any left over.
  $slots = $n
  for ($i = $n; $i -lt $slots; $i++) {
    $e = New-EmptyTile
    $e.Uid = 'empty'
    [void]$p.Children.Add($e)
  }
}

function Set-NeedHead([int]$n) {
  $word = $(if ($n -lt $Words.Count) { $Words[$n] } else { "$n" })
  $verb = $(if ($n -le 1) { 'needs' } else { 'need' })
  Set-HeadText $hw.NeedHead "$word $verb " 'you' '.'
}

# One row in the right column: critter, name, what it wants, how long ago.
function New-ChatRow($a) {
  $needs = $a.status -eq 'needs'
  $row = New-Object System.Windows.Controls.Border
  $row.Background = Get-Brush $Panel
  $row.BorderBrush = Get-Brush $Line
  $row.BorderThickness = '1'
  $row.Padding = '4,6,12,6'
  $row.Margin = '0,0,0,6'
  $row.Cursor = 'Hand'
  $row.ToolTip = $(if ($needs) { 'Answer it' } else { 'Click once you looked at this chat' })
  $row.Tag = $a
  $g = New-Object System.Windows.Controls.Grid
  Add-Columns $g @('Auto', '*', 'Auto')
  $img = New-Sprite $a 0.5
  $img.Margin = '0,0,8,0'
  $img.VerticalAlignment = 'Center'
  [void]$g.Children.Add($img)
  $sp = New-Object System.Windows.Controls.StackPanel
  $sp.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($sp, 1)
  $nm = New-Text (Get-Cut ([string]$a.label) 30) 13 $NameInk 'SemiBold'
  $nm.TextTrimming = 'CharacterEllipsis'
  [void]$sp.Children.Add($nm)
  $ln = New-Text (Get-StatusLine $a) 10 $(if ($needs) { $orangeBrush } else { Get-Brush $Gray })
  $ln.Margin = '0,2,0,0'
  $ln.TextTrimming = 'CharacterEllipsis'
  [void]$sp.Children.Add($ln)
  [void]$g.Children.Add($sp)
  $age = New-Text '' 10 $Gray
  $age.VerticalAlignment = 'Center'
  $age.Margin = '8,0,0,0'
  [System.Windows.Controls.Grid]::SetColumn($age, 2)
  [void]$g.Children.Add($age)
  $tail = $(if ($needs) { " $([char]0x203A)" } else { " ago $([char]0x203A)" })
  [void]$script:AgeLabels.Add(@{ tb = $age; ms = (Get-Since $a); tail = $tail })
  $row.Child = $g
  $row.Add_MouseEnter({ param($s, $e) $s.BorderBrush = Get-Brush $Br })
  $row.Add_MouseLeave({ param($s, $e) $s.BorderBrush = Get-Brush $Line })
  $row.Add_MouseLeftButtonUp({ param($s, $e) Open-Chat $s.Tag })
  return $row
}

# ---- Agents -----------------------------------------------------------------

$AgentCols = @(20, 200, 100, 220, 130, 56, 70, '*', 56)

function New-TableRow([object[]]$cells) {
  $g = New-Object System.Windows.Controls.Grid
  Add-Columns $g $AgentCols
  for ($i = 0; $i -lt $cells.Count; $i++) {
    $cell = $cells[$i]
    if ($null -eq $cell) { continue }
    $cell.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($cell, $i)
    [void]$g.Children.Add($cell)
  }
  return $g
}

function Build-AgentRows($list) {
  $p = $hw.AgentRows
  $p.Children.Clear()
  $title = New-Head 'Every ' 'agent' '.' 26
  $title.Margin = '0,0,0,6'
  [void]$p.Children.Add($title)
  $sub = New-Text 'every chat running the session-deck mod, most urgent first. click one that needs you to answer it.' 11 $Gray
  $sub.Margin = '0,0,0,20'
  $sub.TextWrapping = 'Wrap'
  [void]$p.Children.Add($sub)
  $heads = @($null) + @('NAME', 'STATUS', 'DOING', 'MODEL', 'CTX', 'COST', 'FOLDER', 'SINCE' | ForEach-Object { New-Text $_ 10 $Ink2 'SemiBold' })
  $hr = New-TableRow $heads
  $hr.Margin = '10,0,10,8'
  [void]$p.Children.Add($hr)
  if (@($list).Count -eq 0) {
    $none = New-Text 'no chats yet. start one with the session-deck mod on.' 11 $Gray
    $none.Margin = '10,12,0,0'
    [void]$p.Children.Add($none)
    return
  }
  foreach ($a in $list) {
    $st = [string]$a.status
    $sq = New-Object System.Windows.Shapes.Rectangle
    $sq.Width = 8; $sq.Height = 8
    $sq.HorizontalAlignment = 'Left'
    $sq.Fill = $(if ($null -ne $a.hue) { Get-Brush (Get-HslHex ([double]$a.hue) 45 62) } else { Get-Brush '#C98A76' })
    $name = New-Text (Get-Cut ([string]$a.label) 24) 13 $NameInk 'SemiBold'
    $stText = @{ needs = 'NEEDS YOU'; working = 'WORKING'; done = 'DONE'; idle = 'IDLE' }[$st]; if ($a._sleeping) { $stText = 'SLEEPING' }
    $stInk = $(if ($st -eq 'needs') { $orangeBrush } elseif ($st -eq 'working' -or $st -eq 'done') { Get-Brush $NameInk } else { Get-Brush $Gray })
    $status = New-Text ([string]$stText) 10 $stInk 'SemiBold'
    $doing = New-Text (Get-StatusLine $a) 11 $Gray
    $doing.TextTrimming = 'CharacterEllipsis'
    $model = New-Text (Get-Cut ([string]$a.model) 16) 11 $Gray
    $ctx = New-Text "$([int]$a.contextPct)%" 11 $Gray
    $cost = New-Text ('$' + ('{0:N2}' -f [double]$a.costUsd)) 11 $Gray
    $folder = New-Text (Get-Cut (Get-Leaf ([string]$a.folder)) 30) 11 $Gray
    $folder.TextTrimming = 'CharacterEllipsis'
    $since = New-Text '' 11 $Gray
    [void]$script:AgeLabels.Add(@{ tb = $since; ms = (Get-Since $a); tail = '' })
    $row = New-Object System.Windows.Controls.Border
    $row.Padding = '10,10'
    $row.BorderBrush = Get-Brush $Line
    $row.BorderThickness = '0,0,0,1'
    $row.Background = [System.Windows.Media.Brushes]::Transparent
    $row.Child = New-TableRow @($sq, $name, $status, $doing, $model, $ctx, $cost, $folder, $since)
    if ($st -eq 'needs' -or $st -eq 'done') {
      $row.Tag = $a
      $row.Cursor = 'Hand'
      $row.Add_MouseEnter({ param($s, $e) $s.Background = Get-Brush '#1E1E1E' })
      $row.Add_MouseLeave({ param($s, $e) $s.Background = [System.Windows.Media.Brushes]::Transparent })
      $row.Add_MouseLeftButtonUp({ param($s, $e) Open-Chat $s.Tag })
    }
    [void]$p.Children.Add($row)
  }
}

# ---- About ------------------------------------------------------------------

$ab = $hw.AboutBody
[void]$ab.Children.Add((New-Head 'Claude ' 'Deck' '.' 28))
foreach ($para in @(
    'Every Claude chat on this PC at a glance. A Windows copy of agents-deck (github.com/brushknight/agents-deck) for the Claude desktop app.',
    'Each chat running the session-deck mod writes its own card. This window and the floating deck read them every 2 seconds.',
    'Answering: when a chat asks for a permission or asks you a question, click it here. Your click writes answers\<id>.json for that one prompt; the waiting chat reads it and deletes it. Nothing else writes answers. If you do not answer within 90 seconds, the card says so and you answer in the chat as usual.',
    'Each chat gets its own pixel character (crab, cat, ghost, robot, frog, bunny, octopus, chick), drawn for this deck. Green tile: done, click it to jump to that chat in Claude.',
    "Deck: $Here",
    'Mod: ~\.claude\mods\session-deck')) {
  $t = New-Text $para 12 $(if ($para -match '^(Deck|Mod): ') { $Ink2 } else { $Gray })
  $t.TextWrapping = 'Wrap'
  $t.Margin = '0,14,0,0'
  [void]$ab.Children.Add($t)
}

# ---- Cards ------------------------------------------------------------------

function Get-CardAgent {
  foreach ($a in @($script:LastList)) { if ([string]$a.id -eq $script:CardId) { return $a } }
  return $null
}

function Show-Card([string]$id) {
  $script:CardId = $id
  if (Build-Card) { Show-Home 'card' } else { Show-Home 'home' }
}

# One numbered answer row: "1  yes", or a question's option with its description.
function New-ChoiceRow([int]$num, [string]$label, [string]$desc, [bool]$selected, [bool]$live) {
  $row = New-Object System.Windows.Controls.Border
  $row.Background = Get-Brush $(if ($selected) { '#262626' } else { $Panel })
  $row.BorderBrush = $(if ($selected) { Get-Brush $NameInk } else { Get-Brush $Line })
  $row.BorderThickness = '1'
  $row.Padding = '12,10,14,10'
  $row.Margin = '0,0,0,8'
  if (-not $live -and -not $selected) { $row.Opacity = 0.45 }
  $g = New-Object System.Windows.Controls.Grid
  Add-Columns $g @('Auto', '*')
  $nb = New-Object System.Windows.Controls.Border
  $nb.Width = 24; $nb.Height = 24
  $nb.Margin = '0,0,12,0'
  $nb.VerticalAlignment = 'Top'
  $nb.BorderBrush = Get-Brush $Line2
  $nb.BorderThickness = '1'
  $nb.Background = $(if ($selected) { Get-Brush $NameInk } else { [System.Windows.Media.Brushes]::Transparent })
  $nt = New-Text "$num" 11 $(if ($selected) { $blackBrush } else { Get-Brush $Gray }) 'SemiBold'
  $nt.HorizontalAlignment = 'Center'
  $nt.VerticalAlignment = 'Center'
  $nb.Child = $nt
  [void]$g.Children.Add($nb)
  $sp = New-Object System.Windows.Controls.StackPanel
  $sp.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($sp, 1)
  $lt = New-Text $label 13 $NameInk $(if ($desc) { 'SemiBold' } else { 'Normal' })
  $lt.TextWrapping = 'Wrap'
  [void]$sp.Children.Add($lt)
  if ($desc) {
    $dt = New-Text $desc 11 $Gray
    $dt.TextWrapping = 'Wrap'
    $dt.Margin = '0,3,0,0'
    [void]$sp.Children.Add($dt)
  }
  [void]$g.Children.Add($sp)
  $row.Child = $g
  if ($live) {
    $row.Cursor = 'Hand'
    if (-not $selected) {
      $row.Add_MouseEnter({ param($s, $e) $s.BorderBrush = Get-Brush $Br })
      $row.Add_MouseLeave({ param($s, $e) $s.BorderBrush = Get-Brush $Line })
    }
    $row.Add_MouseLeftButtonUp({ param($s, $e) Invoke-CardKey $s.Tag })
  }
  return $row
}

function Invoke-CardKey($tag) {
  if (-not $tag) { return }
  if ($tag.kind -eq 'choice') { Send-Choice $tag.v }
  elseif ($tag.kind -eq 'option') { Select-Option $tag.v }
}

function Send-Choice([string]$key) {
  $st = $script:CardState
  if (-not $st -or $st.sent -or -not $script:CardOpen) { return }
  if (Send-Answer $script:CardAsk @{ choice = $key }) { $st.sent = $key; [void](Build-Card) }
}

function Get-Picks([int]$qi) {
  $st = $script:CardState
  if (-not $st.picks.ContainsKey($qi)) { $st.picks[$qi] = New-Object System.Collections.ArrayList }
  return , $st.picks[$qi]
}

function Select-Option([int]$i) {
  $st = $script:CardState
  if (-not $st -or $st.sent -or -not $script:CardOpen) { return }
  $a = Get-CardAgent
  if (-not $a -or -not $a.ask) { return }
  $qi = [int]$st.q
  $q = @($a.ask.questions)[$qi]
  if ($i -ge @($q.options).Count) { return }
  $p = Get-Picks $qi
  if ($q.multiSelect) { if ($p.Contains($i)) { $p.Remove($i) } else { [void]$p.Add($i) } }
  else { $p.Clear(); [void]$p.Add($i) }
  [void](Build-Card)
}

# The answer text for one question: the picked labels, or what was typed.
function Get-QuestionValue($q, [int]$qi) {
  $st = $script:CardState
  $labels = New-Object System.Collections.ArrayList
  $pk = Get-Picks $qi
  foreach ($i in ($pk | Sort-Object)) { [void]$labels.Add([string]@($q.options)[$i].label) }
  $other = ([string]$st.other[$qi]).Trim()
  if ($other) {
    if (-not $q.multiSelect) { $labels.Clear() }
    [void]$labels.Add($other)
  }
  return ($labels -join ', ')
}

function Set-SendLabel {
  if (-not $script:SendLabel) { return }
  $a = Get-CardAgent
  if (-not $a -or -not $a.ask) { return }
  $st = $script:CardState
  $qs = @($a.ask.questions)
  $qi = [int]$st.q
  $q = $qs[$qi]
  $val = Get-QuestionValue $q $qi
  $picks = Get-Picks $qi
  $other = ([string]$st.other[$qi]).Trim()
  if ($st.sent) { $txt = 'sent' }
  elseif ($qi -lt $qs.Count - 1) { $txt = 'next' }
  elseif (-not $q.multiSelect -and -not $other -and $picks.Count -eq 1) { $txt = "send $($picks[0] + 1)" }
  else { $txt = 'send' }
  $script:SendLabel.Text = $txt
  $script:SendBox.Opacity = $(if ($val -and $script:CardOpen -and -not $st.sent) { 1 } else { 0.4 })
}

function Send-Question {
  $st = $script:CardState
  if (-not $st -or $st.sent -or -not $script:CardOpen) { return }
  $a = Get-CardAgent
  if (-not $a -or -not $a.ask) { return }
  $qs = @($a.ask.questions)
  $qi = [int]$st.q
  $q = $qs[$qi]
  $val = Get-QuestionValue $q $qi
  if (-not $val) { return }
  $st.answers[[string]$q.question] = $val
  if ($qi -lt $qs.Count - 1) { $st.q = $qi + 1; [void](Build-Card); return }
  $answers = @{}
  foreach ($k in $st.answers.Keys) { $answers[$k] = $st.answers[$k] }
  if (Send-Answer $script:CardAsk @{ answers = $answers }) { $st.sent = 'answers'; [void](Build-Card) }
}

function Add-Line($body, [string]$text, [double]$size, $ink, [string]$margin) {
  $t = New-Text $text $size $ink
  $t.TextWrapping = 'Wrap'
  $t.Margin = $margin
  [void]$body.Children.Add($t)
  return $t
}

function Add-PermissionBody($body, $ask, $st, [bool]$live) {
  $hp = Get-PermHead ([string]$ask.tool)
  [void]$body.Children.Add((New-Head $hp[0] $hp[1] '?' 26))
  if ($ask.description) { [void](Add-Line $body ([string]$ask.description) 12 $Gray '0,8,0,0') }
  $box = New-Object System.Windows.Controls.Border
  $box.Background = Get-Brush '#121212'
  $box.BorderBrush = Get-Brush $Line
  $box.BorderThickness = '1'
  $box.Padding = '16,14'
  $box.Margin = '0,18,0,0'
  $cmd = New-Object System.Windows.Controls.TextBlock
  $cmd.TextWrapping = 'Wrap'
  $cmd.FontSize = 12.5
  $cmd.FontFamily = $Mono
  $cmd.Foreground = Get-Brush $NameInk
  if ([string]$ask.tool -match '^(Bash|PowerShell)$') {
    $pr = New-Object System.Windows.Documents.Run $(if ($ask.tool -eq 'PowerShell') { 'PS> ' } else { '$ ' })
    $pr.Foreground = Get-Brush $Gray
    [void]$cmd.Inlines.Add($pr)
  }
  [void]$cmd.Inlines.Add((New-Object System.Windows.Documents.Run ([string]$ask.detail)))
  $box.Child = $cmd
  [void]$body.Children.Add($box)
  [void](Add-Line $body "$([string]$ask.tool) $Dot $([string]$ask.cwd)" 11 $Gray '0,10,0,22')

  # Your organization's security plugin keeps permission answers in the app
  # (found 2026-12-03): the deck shows the prompt and sends you to the chat.
  if ($ask.chatOnly) {
    $note = New-Object System.Windows.Controls.Border
    $note.BorderBrush = $orangeBrush
    $note.BorderThickness = '1'
    $note.Padding = '14,12'
    $nt = New-Text 'answer this one in the chat. your org''s security plugin keeps permission answers in the Claude app, so the deck only shows them.' 12 $NameInk
    $nt.TextWrapping = 'Wrap'
    $note.Child = $nt
    [void]$body.Children.Add($note)
    [void](Add-Line $body 'questions can still be answered right here. esc goes back.' 10 $Ink2 '0,14,0,0')
    return
  }

  $list = @(@{ k = 'yes'; t = 'yes' })
  if ($ask.canAlways) {
    $what = $(if ($ask.always) { [string]$ask.always } else { 'this' })
    $list += @{ k = 'always'; t = "yes, and don't ask again for $what" }
  }
  $list += @{ k = 'no'; t = 'no' }
  for ($i = 0; $i -lt $list.Count; $i++) {
    $c = $list[$i]
    $row = New-ChoiceRow ($i + 1) $c.t '' ($st.sent -eq $c.k) $live
    $row.Tag = @{ kind = 'choice'; v = $c.k }
    if ($live) { $script:CardKeys["$($i + 1)"] = $row.Tag }
    [void]$body.Children.Add($row)
  }
  if ($st.sent) { [void](Add-Line $body "sent: $($st.sent). waiting for the chat to take it..." 11 $Gray '0,8,0,0') }
  [void](Add-Line $body "press 1-$($list.Count) to answer, esc to go back. the chat's own dialog still works too." 10 $Ink2 '0,14,0,0')
}

function Add-QuestionBody($body, $ask, $st, [bool]$live) {
  $qs = @($ask.questions)
  if ($qs.Count -eq 0) { return }
  $qi = [Math]::Min([int]$st.q, $qs.Count - 1)
  $q = $qs[$qi]
  if ($q.header) {
    $lab = New-Text (([string]$q.header).ToUpper()) 10 $Gray 'SemiBold'
    $lab.Margin = '0,0,0,8'
    [void]$body.Children.Add($lab)
  }
  $head = New-Text ([string]$q.question) 24 $NameInk 'SemiBold'
  $head.TextWrapping = 'Wrap'
  [void]$body.Children.Add($head)
  [void](Add-Line $body $(if ($q.multiSelect) { 'pick any, then send' } else { 'pick one, then send' }) 11 $Gray '0,8,0,18')

  $picks = Get-Picks $qi
  $opts = @($q.options)
  for ($i = 0; $i -lt $opts.Count; $i++) {
    $o = $opts[$i]
    $row = New-ChoiceRow ($i + 1) ([string]$o.label) ([string]$o.description) ($picks -contains $i) $live
    $row.Tag = @{ kind = 'option'; v = $i }
    if ($live) { $script:CardKeys["$($i + 1)"] = $row.Tag }
    [void]$body.Children.Add($row)
  }

  [void](Add-Line $body 'or type your own answer' 10 $Ink2 '0,10,0,6')
  $tb = New-Object System.Windows.Controls.TextBox
  $tb.Text = [string]$st.other[$qi]
  $tb.Background = Get-Brush '#121212'
  $tb.Foreground = Get-Brush $NameInk
  $tb.CaretBrush = Get-Brush $NameInk
  $tb.BorderBrush = Get-Brush $Line
  $tb.BorderThickness = '1'
  $tb.Padding = '10,8'
  $tb.FontSize = 12
  $tb.IsEnabled = $live
  $tb.Tag = $qi
  $tb.Add_TextChanged({ param($s, $e) $script:CardState.other[[int]$s.Tag] = $s.Text; Set-SendLabel })
  [void]$body.Children.Add($tb)

  $bar = New-Object System.Windows.Controls.StackPanel
  $bar.Orientation = 'Horizontal'
  $bar.Margin = '0,18,0,0'
  $send = New-Object System.Windows.Controls.Border
  $send.Background = Get-Brush $NameInk
  $send.Padding = '18,9'
  $script:SendLabel = New-Text '' 12 '#121212' 'SemiBold'
  $send.Child = $script:SendLabel
  $script:SendBox = $send
  if ($live) {
    $send.Cursor = 'Hand'
    $send.Add_MouseLeftButtonUp({ Send-Question })
  }
  [void]$bar.Children.Add($send)
  $chat = New-Object System.Windows.Controls.Border
  $chat.BorderBrush = Get-Brush $Line2
  $chat.BorderThickness = '1'
  $chat.Padding = '18,9'
  $chat.Margin = '12,0,0,0'
  $chat.Cursor = 'Hand'
  $chat.Child = New-Text 'answer in the chat' 12 $NameInk
  $chat.Add_MouseLeftButtonUp({ Set-Page 'home' })
  [void]$bar.Children.Add($chat)
  [void]$body.Children.Add($bar)
  Set-SendLabel
  if ($st.sent) { [void](Add-Line $body 'sent. waiting for the chat to take it...' 11 $Gray '0,12,0,0') }
  [void](Add-Line $body "press 1-$($opts.Count) to pick, enter to send, esc to go back." 10 $Ink2 '0,14,0,0')
}

# The card for the chat in $script:CardId. Picks and typed text survive a
# rebuild for as long as it is the same prompt.
function Build-Card {
  $a = Get-CardAgent
  $body = $hw.CardBody
  $body.Children.Clear()
  $script:CardKeys = @{}
  $script:SendLabel = $null
  $script:SendBox = $null
  $script:CardAge = $null
  if ($script:CardSprite) { $script:Sprites.Remove($script:CardSprite); $script:CardSprite = $null }
  if (-not $a -or $a.status -ne 'needs' -or -not $a.ask) { $script:CardAsk = ''; return $false }
  $ask = $a.ask
  $script:CardAsk = [string]$ask.id
  $script:CardOpen = [bool]$ask.open
  $script:CardKind = [string]$ask.kind
  if (-not $script:CardState -or $script:CardState.askId -ne $script:CardAsk) {
    $script:CardState = @{ askId = $script:CardAsk; q = 0; picks = @{}; other = @{}; answers = @{}; sent = '' }
  }
  $st = $script:CardState
  $live = $script:CardOpen -and -not $st.sent

  $back = New-Text "$([char]0x2039) home" 11 $Gray
  $back.Cursor = 'Hand'
  $back.HorizontalAlignment = 'Left'
  $back.Margin = '0,0,0,18'
  $back.Add_MouseLeftButtonUp({ Set-Page 'home' })
  [void]$body.Children.Add($back)

  # Critter, name, where it runs, and how long it has waited.
  $hd = New-Object System.Windows.Controls.Grid
  Add-Columns $hd @('Auto', '*', 'Auto')
  $img = New-Sprite $a 1
  $img.Margin = '-14,0,6,0'
  $script:CardSprite = $img
  [void]$hd.Children.Add($img)
  $who = New-Object System.Windows.Controls.StackPanel
  $who.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($who, 1)
  [void]$who.Children.Add((New-Text (Get-Cut ([string]$a.label) 40) 22 $NameInk 'SemiBold'))
  $where = New-Text "$(Get-Leaf ([string]$ask.cwd)) $Dot $([string]$a.model)" 11 $Gray
  $where.Margin = '0,4,0,0'
  [void]$who.Children.Add($where)
  [void]$hd.Children.Add($who)
  $chip = New-Object System.Windows.Controls.Border
  $chip.Background = $orangeBrush
  $chip.Padding = '10,4'
  $chip.VerticalAlignment = 'Center'
  [System.Windows.Controls.Grid]::SetColumn($chip, 2)
  $chipText = New-Text '' 10 $blackBrush 'SemiBold'
  $chip.Child = $chipText
  [void]$hd.Children.Add($chip)
  [void]$body.Children.Add($hd)
  $n = @($ask.questions).Count
  $headTxt = $(if ($ask.kind -eq 'question') { $(if ($n -gt 1) { "question $([int]$st.q + 1) of $n $Dot " } else { "question $Dot " }) } else { "needs you $Dot " })
  $script:CardAge = @{ tb = $chipText; ms = [double]$ask.askedAt; head = $headTxt }

  $rule = New-Object System.Windows.Controls.Border
  $rule.Height = 1
  $rule.Background = Get-Brush $Line
  $rule.Margin = '0,18,0,24'
  [void]$body.Children.Add($rule)

  if (-not $script:CardOpen -and -not $st.sent -and -not $ask.chatOnly) {
    $note = New-Object System.Windows.Controls.Border
    $note.BorderBrush = $orangeBrush
    $note.BorderThickness = '1'
    $note.Padding = '12,10'
    $note.Margin = '0,0,0,20'
    $nt = New-Text 'the deck stopped waiting for this one. answer it in the chat.' 12 $orangeBrush
    $nt.TextWrapping = 'Wrap'
    $note.Child = $nt
    [void]$body.Children.Add($note)
  }

  if ($ask.kind -eq 'question') { Add-QuestionBody $body $ask $st $live }
  else { Add-PermissionBody $body $ask $st $live }
  Update-Ages
  return $true
}

# Number keys answer, Enter sends a question, Esc goes back.
$homeWin.Add_PreviewKeyDown({
  param($s, $e)
  if ($script:Page -ne 'card') { return }
  $k = [string]$e.Key
  if ($k -eq 'Escape') { $e.Handled = $true; Set-Page 'home'; return }
  if ($e.OriginalSource -is [System.Windows.Controls.TextBox]) {
    if ($k -eq 'Return') { $e.Handled = $true; Send-Question }
    return
  }
  if ($k -match '^(D|NumPad)(\d)$' -and $script:CardKeys.ContainsKey($Matches[2])) {
    $e.Handled = $true
    Invoke-CardKey $script:CardKeys[$Matches[2]]
  } elseif ($k -eq 'Return' -and $script:CardKind -eq 'question') {
    $e.Handled = $true
    Send-Question
  }
})

function Update-Ages {
  foreach ($l in $script:AgeLabels) { $l.tb.Text = (Get-Age $l.ms) + $l.tail }
  if ($script:CardAge) { $script:CardAge.tb.Text = $script:CardAge.head + (Get-Age $script:CardAge.ms) }
}

# Rebuilt by Update-Deck whenever a card changes (after it cleared the sprites).
# link chats: a small list of the chats the deck is not showing; click one to add it.
function Show-LinkPicker {
  $pop = New-Object System.Windows.Controls.Primitives.Popup
  $pop.PlacementTarget = $hw.LinkButton; $pop.Placement = 'Bottom'; $pop.StaysOpen = $false
  $box = New-Object System.Windows.Controls.Border
  $box.Width = 340; $box.Background = Get-Brush '#121212'; $box.BorderBrush = Get-Brush '#363636'; $box.BorderThickness = 1; $box.Padding = '6'
  $sv = New-Object System.Windows.Controls.ScrollViewer
  $sv.MaxHeight = 360; $sv.VerticalScrollBarVisibility = 'Auto'
  $sp = New-Object System.Windows.Controls.StackPanel
  $head = New-Text 'CLICK A CHAT TO LINK IT' 10 $Gray 'Bold'; $head.Margin = '8,4,8,6'
  [void]$sp.Children.Add($head)
  $onDeck = @(Get-Agents | ForEach-Object { [string]$_.id })
  $cands = @(Get-AppChats | Where-Object { $onDeck -notcontains $_.cli } | Sort-Object activity -Descending | Select-Object -First 30)
  if (-not $cands.Count) { $none = New-Text 'every chat is already on the deck' 11 $Gray; $none.Margin = '8,4,8,8'; [void]$sp.Children.Add($none) }
  foreach ($ch in $cands) {
    $ttl = $(if ($ch.title) { $ch.title } else { $ch.cli.Substring(0, 8) })
    $row = New-Object System.Windows.Controls.Border
    $row.Padding = '8,7'; $row.Cursor = 'Hand'; $row.Background = [System.Windows.Media.Brushes]::Transparent; $row.Tag = ($ch.cli + '|' + $ttl)
    $row.Child = New-Text (Get-Cut $ttl 42) 12 $NameInk 'Normal'
    $row.Add_MouseEnter({ param($s, $e) $s.Background = Get-Brush '#262626' })
    $row.Add_MouseLeave({ param($s, $e) $s.Background = [System.Windows.Media.Brushes]::Transparent })
    $row.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; $pp = ([string]$s.Tag).Split('|', 2); $script:LinkPop.IsOpen = $false; try { Add-ChatToDeck $pp[0] $pp[1] } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) add chat failed: $_" } })
    [void]$sp.Children.Add($row)
  }
  $sv.Content = $sp; $box.Child = $sv; $pop.Child = $box
  $script:LinkPop = $pop
  $pop.IsOpen = $true
}
# Opened on mouse-up: a Popup opened on mouse-down closes again when the button is released.
$hw.LinkButton.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true })
$hw.LinkButton.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; try { if ($script:LinkPop -and $script:LinkPop.IsOpen) { $script:LinkPop.IsOpen = $false } else { Show-LinkPicker } } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) link chats failed: $_" } })

function Update-Home($list) {
  $list = @($list)
  $script:LastList = $list
  $script:AgeLabels.Clear()
  $needs = @($list | Where-Object { $_.status -eq 'needs' })
  $dones = @($list | Where-Object { $_.status -eq 'done' })
  $workN = @($list | Where-Object { $_.status -eq 'working' }).Count

  $hw.StatNeeds.Text = "$($needs.Count) $(if ($needs.Count -eq 1) { 'AGENT NEEDS' } else { 'AGENTS NEED' }) YOU"
  $hw.StatNeeds.Foreground = $(if ($needs.Count) { $orangeBrush } else { Get-Brush $Gray })
  $hw.StatWorking.Text = "$workN WORKING"
  $hw.StatDone.Text = "$($dones.Count) DONE"
  $hw.StatRun.Text = "`$ deck status $Dot $($list.Count) $(if ($list.Count -eq 1) { 'chat' } else { 'chats' })"
  $hw.NavBadgeText.Text = "$($needs.Count)"
  $hw.NavBadge.Visibility = $(if ($needs.Count) { 'Visible' } else { 'Collapsed' })

  $hw.HomeTiles.Children.Clear()
  foreach ($a in $list) { [void]$hw.HomeTiles.Children.Add((New-Tile $a)) }
  Set-HomeEmpties

  Set-NeedHead $needs.Count
  $hw.NeedList.Children.Clear()
  foreach ($a in $needs) { [void]$hw.NeedList.Children.Add((New-ChatRow $a)) }
  $hw.NeedLabel.Visibility = $(if ($needs.Count) { 'Visible' } else { 'Collapsed' })
  $hw.ReadyList.Children.Clear()
  foreach ($a in $dones) { [void]$hw.ReadyList.Children.Add((New-ChatRow $a)) }
  $hw.ReadyLabel.Visibility = $(if ($dones.Count) { 'Visible' } else { 'Collapsed' })
  if (-not $needs.Count -and -not $dones.Count) {
    [void](Add-Line $hw.NeedList 'all quiet. the critters are on it.' 11 $Gray '0,0,0,0')
  }

  Build-AgentRows $list

  # The open card: gone once the chat took an answer (here or in the chat),
  # rebuilt when the prompt changed, else kept as it is (picks, typing).
  if ($script:CardId) {
    $a = Get-CardAgent
    if (-not $a -or $a.status -ne 'needs' -or -not $a.ask) {
      $script:CardId = ''
      $script:CardSprite = $null
      $script:CardAge = $null
      $hw.CardBody.Children.Clear()
      if ($script:Page -eq 'card') { Set-Page 'home' }
    } elseif ([string]$a.ask.id -ne $script:CardAsk -or [bool]$a.ask.open -ne $script:CardOpen) {
      [void](Build-Card)
    } elseif ($script:CardSprite) {
      [void]$script:Sprites.Add($script:CardSprite)
    }
  }
  Update-Ages
}
