# InfoManager: friend location helper.
# Started hidden by InfoManager (Friends tab > Share locations, or /friendshare). Every 20 seconds
# it sends your zone and map square (written by InfoManager to share_out.txt) to the relay server
# you set (server\im_friends.php), and saves your friends' spots from it to share_in.txt for the
# Friends tab.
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
$aliveFile = Join-Path $cfgDir 'share_watch.alive'
$stopFile  = Join-Path $cfgDir 'share_watch.stop'
New-Item -ItemType Directory -Force -Path $cfgDir | Out-Null
Remove-Item -Path $stopFile -Force

$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'InfoManagerFriendShare', [ref]$created)
if (-not $created) { exit }

# Keys come from InfoManager encrypted with Windows DPAPI ("d:<base64>", your Windows account
# only). Only a SHA-256 hash of each key is ever sent to the server, never the key itself.
Add-Type -AssemblyName System.Security
function Get-PlainKey([string]$tok) {
    if ($tok.StartsWith('d:')) {
        try {
            $b = [Convert]::FromBase64String($tok.Substring(2))
            $p = [Security.Cryptography.ProtectedData]::Unprotect($b, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
            return [Text.Encoding]::UTF8.GetString($p)
        } catch { return $null }
    }
    if ($tok.StartsWith('p:')) { return $tok.Substring(2) }
    return $tok
}
$sha = [Security.Cryptography.SHA256]::Create()
function Get-KeyHash([string]$k) {
    return (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes('infomanager:' + $k)) | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Read-Out {
    $h = @{}
    foreach ($line in (Get-Content -Path $outFile)) {
        $i = $line.IndexOf('=')
        if ($i -gt 0) { $h[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    }
    return $h
}

$next = Get-Date
$lastName = ''
$lastUrl = ''
$posted = @{}   # group keys we've put our name on (to take it off again)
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
          # One key per friend: tab-separated on the keys= line (encrypted), sent as hashes.
          $keys = @()
          if ($o['keys']) {
              foreach ($tok in $o['keys'].Split("`t")) {
                  $plain = Get-PlainKey $tok
                  if ($plain -and $plain.Length -ge 8) { $keys += (Get-KeyHash $plain) }
              }
          }
          $fresh = ($o['on'] -eq '1') -and ([int64]$o['t'] -gt ($now - 90)) -and $o['name']
          # Take our name off groups that were removed, or all of them when sharing is off.
          foreach ($k in @($posted.Keys)) {
              if ($o['on'] -ne '1' -or -not ($keys -contains $k)) {
                  try { Invoke-RestMethod -Uri $o['url'] -Method Post -Body @{ key = $k; name = $lastName; off = '1' } -TimeoutSec 10 | Out-Null } catch {}
                  $posted.Remove($k)
              }
          }
          if ($keys.Count -gt 0) {
            $seen = @{}; $okCount = 0; $err = ''
            foreach ($k in $keys) {
                $body = @{ key = $k }
                if ($fresh) {
                    $body.name = $o['name']; $body.zone = $o['zone']; $body.grid = $o['grid']
                    $lastName = $o['name']; $lastUrl = $o['url']; $posted[$k] = $true
                }
                try {
                    $r = [string](Invoke-RestMethod -Uri $o['url'] -Method Post -Body $body -TimeoutSec 10)
                    $okCount++
                    foreach ($line in ($r -split "`r?`n")) {
                        $f = $line.Split("`t")
                        if ($f.Count -ge 4) {
                            $id = $f[0].ToLower()
                            if (-not $seen.ContainsKey($id) -or [int64]$f[3] -gt [int64]($seen[$id].Split("`t")[3])) { $seen[$id] = $line }
                        }
                    }
                } catch { if (-not $err) { $err = $_.Exception.Message } }
            }
            if ($okCount -gt 0) {
                Set-Content -Path $inFile -Value ("ok`t$now`n" + (($seen.Values) -join "`n")) -Encoding UTF8
            } else {
                Set-Content -Path $inFile -Value ("error`t$now`t" + $err) -Encoding UTF8
            }
          }
        }
    }
    Start-Sleep -Milliseconds 1000
}
# Leaving: take yourself off every group so friends don't see an old spot.
if ($lastName -and $lastUrl) {
    foreach ($k in @($posted.Keys)) {
        try { Invoke-RestMethod -Uri $lastUrl -Method Post -Body @{ key = $k; name = $lastName; off = '1' } -TimeoutSec 5 | Out-Null } catch {}
    }
}
Remove-Item -Path $aliveFile -Force
$mutex.ReleaseMutex()
