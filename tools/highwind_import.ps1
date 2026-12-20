# InfoManager: Highwind helper.
# Leave this running while you play. Whenever you copy the Highwind TOD Bot's /tod reply in
# Discord (#highwind-todos: select the reply, Ctrl+C), it saves the copied text to
# config\addons\infomanager\highwind_paste.txt, and InfoManager imports each airship's "Last:"
# time on its own within a few seconds (Resets tab > Highwind). It only reads your clipboard;
# it never signs in to or talks to Discord.
#
# Start it with highwind_import.bat (in this folder), or:
#   powershell -ExecutionPolicy Bypass -File highwind_import.ps1
# Stop it with Ctrl+C or by closing its window.

$ErrorActionPreference = 'SilentlyContinue'
$addonDir = Split-Path -Parent $PSScriptRoot                       # ...\Game\addons\infomanager
$gameDir  = Split-Path -Parent (Split-Path -Parent $addonDir)      # ...\Game
$outDir   = Join-Path $gameDir 'config\addons\infomanager'
$outFile  = Join-Path $outDir 'highwind_paste.txt'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

Write-Host "Highwind helper running. Copy the Highwind TOD Bot's /tod reply in Discord and it goes to InfoManager."
Write-Host "Saving to: $outFile"
$last = ''
while ($true) {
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
