# InfoManager: friend location helper.
# Started hidden by InfoManager (Friends tab > Share locations, or /friendshare). Every 20 seconds
# it sends your zone and map square (written by InfoManager to share_out.txt) to the relay server
# you set (server\im_friends.php), and saves your friends' spots from it to share_in.txt for the
# Friends tab. Every minute it also asks the server for the latest Highwind times (if the
# server's Discord bot is set up) and hands them to the Resets tab's Highwind import.
# It stops by itself when the game closes or when you stop it in game.
# It only talks to the server URL you typed in; nothing else.
param([int]$GamePid = 0)

$ErrorActionPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$addonDir = Split-Path -Parent $PSScriptRoot                       # ...\Game\addons\infomanager
$gameDir  = Split-Path -Parent (Split-Path -Parent $addonDir)      # ...\Game
$cfgDir   = Join-Path $gameDir 'config\addons\infomanager'
$outFile  = Join-Path $cfgDir 'share_out.txt'
$inFile   = Join-Path $cfgDir 'share_in.txt'
$hwFile   = Join-Path $cfgDir 'highwind_paste.txt'
$aliveFile = Join-Path $cfgDir 'share_watch.alive'
$stopFile  = Join-Path $cfgDir 'share_watch.stop'
New-Item -ItemType Directory -Force -Path $cfgDir | Out-Null
Remove-Item -Path $stopFile -Force

$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'InfoManagerFriendShare', [ref]$created)
if (-not $created) { exit }

function Read-Out {
    $h = @{}
    foreach ($line in (Get-Content -Path $outFile)) {
        $i = $line.IndexOf('=')
        if ($i -gt 0) { $h[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    }
    return $h
}

$next = Get-Date
$nextHw = Get-Date
$lastHw = ''
$lastName = ''
$lastUrl = ''
$lastKey = ''
while ($true) {
    if (Test-Path $stopFile) { Remove-Item -Path $stopFile -Force; break }
    if ($GamePid -gt 0 -and -not (Get-Process -Id $GamePid)) { break }
    Set-Content -Path $aliveFile -Value ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -Encoding ASCII
    if ((Get-Date) -ge $next) {
        $next = (Get-Date).AddSeconds(20)
        $o = Read-Out
        $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        # Accept the bare server address too: add /im_friends.php when it's missing.
        if ($o['url']) {
            $o['url'] = $o['url'].Trim().TrimEnd('/')
            if ($o['url'] -notmatch '\.php($|\?)') { $o['url'] += '/im_friends.php' }
        }
        if ($o['url'] -and $o['url'] -match '^https?://') {
          if ($o['key']) {
            $body = @{ key = $o['key'] }
            $fresh = ($o['on'] -eq '1') -and ([int64]$o['t'] -gt ($now - 90))
            if ($fresh -and $o['name']) {
                $body.name = $o['name']; $body.zone = $o['zone']; $body.grid = $o['grid']
                $lastName = $o['name']; $lastUrl = $o['url']; $lastKey = $o['key']
            } elseif ($o['on'] -ne '1' -and $lastName) {
                $body.name = $lastName; $body.off = '1'; $lastName = ''
            }
            try {
                $r = Invoke-RestMethod -Uri $o['url'] -Method Post -Body $body -TimeoutSec 10
                Set-Content -Path $inFile -Value ("ok`t$now`n" + [string]$r) -Encoding UTF8
            } catch {
                Set-Content -Path $inFile -Value ("error`t$now`t" + $_.Exception.Message) -Encoding UTF8
            }
          }
            # Highwind times only need the server address (key sent if you have one).
            if ((Get-Date) -ge $nextHw) {
                $nextHw = (Get-Date).AddSeconds(60)
                $hb = @{ what = 'highwind' }
                if ($o['key']) { $hb.key = $o['key'] }
                try {
                    $hw = [string](Invoke-RestMethod -Uri $o['url'] -Method Post -Body $hb -TimeoutSec 10)
                    if ($hw -match 'Last' -and $hw -ne $lastHw) {
                        $lastHw = $hw
                        Set-Content -Path $hwFile -Value $hw -Encoding UTF8
                    }
                } catch {}
            }
        }
    }
    Start-Sleep -Milliseconds 1000
}
# Leaving: take yourself off the list so friends don't see an old spot.
if ($lastName -and $lastUrl -and $lastKey) {
    try { Invoke-RestMethod -Uri $lastUrl -Method Post -Body @{ key = $lastKey; name = $lastName; off = '1' } -TimeoutSec 5 | Out-Null } catch {}
}
Remove-Item -Path $aliveFile -Force
$mutex.ReleaseMutex()
