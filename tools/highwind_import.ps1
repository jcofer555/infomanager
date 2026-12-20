# InfoManager: Highwind helper.
# Leave this running while you play. Whenever you copy the Highwind TOD Bot's /tod reply in
# Discord (#highwind-todos: select the reply, Ctrl+C), it saves the copied text to
# config\addons\infomanager\highwind_paste.txt, and InfoManager imports each airship's "Last:"
# time on its own within a few seconds (Resets tab > Highwind). It only reads your clipboard;
# it never signs in to or talks to Discord.
#
# Start it in game with /hwwatch (it runs hidden and stops by itself when the game closes or
# when you type /hwwatch again), or with highwind_import.bat (in this folder), or:
#   powershell -ExecutionPolicy Bypass -File highwind_import.ps1
# Stop that one with Ctrl+C or by closing its window.
param([int]$GamePid = 0)

$ErrorActionPreference = 'SilentlyContinue'
$addonDir = Split-Path -Parent $PSScriptRoot                       # ...\Game\addons\infomanager
$gameDir  = Split-Path -Parent (Split-Path -Parent $addonDir)      # ...\Game
$outDir   = Join-Path $gameDir 'config\addons\infomanager'
$outFile  = Join-Path $outDir 'highwind_paste.txt'
$aliveFile = Join-Path $outDir 'highwind_watch.alive'
$stopFile  = Join-Path $outDir 'highwind_watch.stop'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
Remove-Item -Path $stopFile -Force

# Only one copy at a time.
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'InfoManagerHighwindWatch', [ref]$created)
if (-not $created) { Write-Host 'The Highwind helper is already running.'; exit }

Write-Host "Highwind helper running. Copy the Highwind TOD Bot's /tod reply in Discord and it goes to InfoManager."
Write-Host "Saving to: $outFile"
$last = ''
while ($true) {
    # Stop when InfoManager asks (/hwwatch) or the game it was started from has closed.
    if (Test-Path $stopFile) { Remove-Item -Path $stopFile -Force; break }
    if ($GamePid -gt 0 -and -not (Get-Process -Id $GamePid)) { break }
    Set-Content -Path $aliveFile -Value ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -Encoding ASCII
    $clip = Get-Clipboard -Raw
    if ($clip -and $clip -ne $last) {
        $last = $clip
        $ships = 0
        foreach ($s in @('Bastok', 'Kazham', "San d'Oria", 'Windurst')) { if ($clip -match [regex]::Escape($s)) { $ships++ } }
        if ($ships -ge 2 -and $clip -match 'Last') {
            Set-Content -Path $outFile -Value $clip -Encoding UTF8
            Write-Host ("{0}  Sent {1} airship(s) to InfoManager." -f (Get-Date -Format 'HH:mm:ss'), $ships)
        }
    }
    Start-Sleep -Milliseconds 1000
}
Remove-Item -Path $aliveFile -Force
$mutex.ReleaseMutex()
