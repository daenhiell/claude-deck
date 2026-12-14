# Waits for Claude Deck to answer one prompt, for the session-deck mod.
# The deck writes %USERPROFILE%\.claude\claude-deck\answers\<id>.json when the
# person clicks an answer; this prints that file, deletes it and exits 0.
# Exit 1: no answer in time. Exit 2: the deck is not running (nothing to wait
# for). Exit 3: a malformed id. Only the file named for this prompt's id is read.
param([string]$Id, [int]$Seconds = 90)

if ($Id -notmatch '^[a-z0-9-]{8,64}$') { exit 3 }
$deck = $null
if (-not [System.Threading.Mutex]::TryOpenExisting('Local\ClaudeDeckFloating', [ref]$deck)) { exit 2 }
$deck.Dispose()

$file = Join-Path $env:USERPROFILE ".claude\claude-deck\answers\$Id.json"
$end = (Get-Date).AddSeconds($Seconds)
while ((Get-Date) -lt $end) {
  if (Test-Path -LiteralPath $file) {
    Start-Sleep -Milliseconds 50
    $text = [System.IO.File]::ReadAllText($file)
    Remove-Item -LiteralPath $file -Force
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    [Console]::Out.Write($text)
    exit 0
  }
  Start-Sleep -Milliseconds 250
}
exit 1
