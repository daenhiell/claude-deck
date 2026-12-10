# Caption template library page (user, 2026-12-10). Dot-sourced by ClaudeDeck.ps1 after DeckResume.ps1. ASCII only.
# Templates live in the vault: Reference\templates\*.json (+ previews\<id>.png). The pipeline reads them with
# `python build.py all VIDEO SHOTLIST.csv --style <id>`. This page lists them and runs that command for you.

$script:TplDir = 'D:\second brain\Second Brain\Reference\templates'
$script:TplBuild = 'D:\second brain\Second Brain\Reference\pipeline\build.py'

function Invoke-TemplateRun([string]$id) {
  Add-Type -AssemblyName PresentationFramework
  $v = New-Object Microsoft.Win32.OpenFileDialog
  $v.Title = 'Pick the video to caption'; $v.Filter = 'Video (*.mp4;*.mov;*.mkv)|*.mp4;*.mov;*.mkv'
  if (-not $v.ShowDialog()) { return }
  $c = New-Object Microsoft.Win32.OpenFileDialog
  $c.Title = 'Pick its shot list (CSV with a Dialogue column)'; $c.Filter = 'Shot list (*.csv)|*.csv'
  $c.InitialDirectory = Split-Path -Parent $v.FileName
  if (-not $c.ShowDialog()) { return }
  # A visible console that stays open, so the progress and any error can be read. Writes a new versioned file, never overwrites.
  $arg = '/k ""' + $Python + '" "' + $script:TplBuild + '" all "' + $v.FileName + '" "' + $c.FileName + '" --style ' + $id + '"'
  Start-Process cmd.exe -ArgumentList $arg
}

function Build-Templates {
  $body = $hw.TemplatesBody
  $body.Children.Clear()
  $body.Children.Add((New-Text 'Caption templates' 22 $NameInk 'SemiBold')) | Out-Null
  $sub = New-Text 'Pick a look, or tell Claude the name. Claude uses: python build.py all VIDEO CSV --style <name>' 11 $Gray
  $sub.Margin = '0,4,0,16'; $sub.TextWrapping = 'Wrap'
  [void]$body.Children.Add($sub)
  $wrap = New-Object System.Windows.Controls.WrapPanel
  $files = @()
  if (Test-Path -LiteralPath $script:TplDir) { $files = @(Get-ChildItem -LiteralPath $script:TplDir -Filter '*.json' -File | Sort-Object Name) }
  foreach ($f in $files) {
    try {
      $t = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
      $id = $f.BaseName
      $card = New-Object System.Windows.Controls.Border
      $card.Width = 230; $card.Margin = '0,0,14,14'; $card.Padding = '10'; $card.Background = Get-Brush '#141414'; $card.CornerRadius = '6'
      $sp = New-Object System.Windows.Controls.StackPanel
      $png = Join-Path $script:TplDir ('previews\' + $id + '.png')
      if (Test-Path -LiteralPath $png) {
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.UriSource = New-Object System.Uri($png); $bi.EndInit()
        $img = New-Object System.Windows.Controls.Image
        $img.Source = $bi; $img.Height = 300; $img.Stretch = 'Uniform'; $img.Margin = '0,0,0,8'
        [void]$sp.Children.Add($img)
      }
      [void]$sp.Children.Add((New-Text ([string]$t.name) 13 $NameInk 'SemiBold'))
      $d = New-Text ([string]$t.desc) 10 $Gray; $d.TextWrapping = 'Wrap'; $d.Margin = '0,3,0,4'
      [void]$sp.Children.Add($d)
      $idt = New-Text $id 10 '#5D5D5D'; $idt.Margin = '0,0,0,8'
      [void]$sp.Children.Add($idt)
      $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'
      $b1 = New-Button 'Caption a video' $true $id { param($s, $e) try { Invoke-TemplateRun ([string]$s.Tag) } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) template run failed: $_" } }
      $b2 = New-Button 'Copy name' $false $id { param($s, $e) try { [System.Windows.Clipboard]::SetText([string]$s.Tag) } catch {} }
      $b2.Margin = '8,0,0,0'
      [void]$row.Children.Add($b1); [void]$row.Children.Add($b2)
      [void]$sp.Children.Add($row)
      $card.Child = $sp
      [void]$wrap.Children.Add($card)
    } catch { Add-Content -Path $Log -Value "$(Get-Date -Format s) template card failed ($($f.Name)): $_" }
  }
  [void]$body.Children.Add($wrap)
  $open = New-Button 'Open templates folder' $false 'tplfolder' { param($s, $e) try { Start-Process explorer.exe $script:TplDir } catch {} }
  [void]$body.Children.Add($open)
}

$hw.NavTemplates.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; Show-Home 'templates' })
