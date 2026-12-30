# InfoManager: checks GitHub (jcofer555/infomanager, main) for a newer version of the addon and installs it.
# Started hidden by im_update.lua (/info update, or the button in Settings > General).
#   -Mode check    only looks
#   -Mode update   looks, backs up the files it replaces, then installs
#   -Config        the addon's config folder; backups go to update_backups\ in it
#   -Run           name of this run; the answer is written to update_addon_<Run>.result in -Config
# There is no version number to compare: GitHub's list of files has a fingerprint (git blob hash) of each
# one, so only the files that differ are downloaded, and every download is checked against it.
# A copy that is a git clone is updated with git (fetch, then a fast-forward), never by overwriting files.
param([int]$GamePid = 0, [ValidateSet('check', 'update')][string]$Mode = 'check', [string]$Config = '', [string]$Run = '0', [string]$Addon = '')
$ErrorActionPreference = 'Stop'
$repo = 'jcofer555/infomanager'
$skip = '^(\.github|docs)/'     # not used by the addon itself
$keepBackups = 5
# Rebuilt from the wiki; the Guides tab's button replaces these, so in a clone they can differ without being anyone's own work.
$wikiFiles = 'guides_data.lua', 'log_guides.lua', 'battles_data.lua', 'sc_data.lua', 'aggro_mobs.lua', 'synth_data.lua'
if ($Addon -eq '') { $Addon = Split-Path -Parent $PSScriptRoot }
$Addon = [IO.Path]::GetFullPath($Addon).TrimEnd('\')
if ($Config -eq '') { $Config = Join-Path $Addon '..\..\config\addons\infomanager' }
$Config = [IO.Path]::GetFullPath($Config).TrimEnd('\')
$Run = $Run -replace '[^A-Za-z0-9_]', ''
$answer = [ordered]@{ status = 'error'; clone = 'no' }
$staging = $null

function Write-Answer {
    $lines = foreach ($k in $answer.Keys) { "$k=" + (([string]$answer[$k]) -replace '\s+', ' ') }
    $p = Join-Path $Config "update_addon_$Run.result"
    [IO.File]::WriteAllLines("$p.tmp", [string[]]$lines, (New-Object Text.UTF8Encoding $false))
    Move-Item -Force -LiteralPath "$p.tmp" -Destination $p
}

# ----- backups -----
$script:backup = $null
function Backup-File([string]$rel) {
    if ($null -eq $script:backup) {
        $script:backup = Join-Path $Config ('update_backups\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        $null = New-Item -ItemType Directory -Force $script:backup
        $answer.backup = $script:backup
    }
    $to = Join-Path $script:backup $rel
    $null = New-Item -ItemType Directory -Force (Split-Path -Parent $to)
    [IO.File]::Copy((Join-Path $Addon $rel), $to, $true)
}
function Remove-OldBackups {
    $root = Join-Path $Config 'update_backups'
    if (-not (Test-Path -LiteralPath $root)) { return }
    Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -match '^\d{8}-\d{6}$' } |
        Sort-Object Name -Descending | Select-Object -Skip $keepBackups |
        ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Recurse -Force } catch { } }
}

# ----- git clone -----
function Invoke-Git([string]$arguments, [switch]$MayFail) {
    $si = New-Object Diagnostics.ProcessStartInfo
    $si.FileName = $script:git
    $si.Arguments = "-c core.quotepath=off -c safe.directory=`"$($Addon.Replace('\', '/'))`" -C `"$Addon`" $arguments"
    $si.UseShellExecute = $false; $si.CreateNoWindow = $true
    $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
    $si.StandardOutputEncoding = [Text.Encoding]::UTF8
    $si.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    $si.EnvironmentVariables['GCM_INTERACTIVE'] = 'never'
    $p = [Diagnostics.Process]::Start($si)
    $out = $p.StandardOutput.ReadToEndAsync(); $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(120000)) { $p.Kill(); throw 'git did not finish in time.' }
    if ($p.ExitCode -ne 0) {
        if ($MayFail) { return $null }
        throw ('git: ' + $err.Result.Trim())
    }
    return $out.Result.Trim()
}
function Get-Lines([string]$text) { return @($text -split "`r?`n" | Where-Object { $_ -ne '' }) }

function Update-Clone {
    $answer.clone = 'yes'
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $script:git = $cmd.Source }
    else { $script:git = "$env:ProgramFiles\Git\cmd\git.exe", "${env:ProgramW6432}\Git\cmd\git.exe", "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe" | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1 }
    if (-not $script:git) { throw 'This copy is a git clone, but git was not found.' }
    $branch = Invoke-Git 'rev-parse --abbrev-ref HEAD'
    if ($branch -ne 'main') { throw "This copy is a git clone on '$branch', not main, so it was left alone." }
    $null = Invoke-Git 'fetch --quiet origin main'
    $new = Invoke-Git 'rev-parse FETCH_HEAD'
    $answer.newest = $new
    $answer.date = (Invoke-Git "log -1 --format=%cs $new")
    $answer.subject = (Invoke-Git "log -1 --format=%s $new")
    $behind = [int](Invoke-Git "rev-list --count HEAD..$new")
    if ($behind -eq 0) { $answer.status = 'current'; return }
    $changed = Get-Lines (Invoke-Git "diff --name-only HEAD...$new")
    $answer.files = $changed.Count
    if ($Mode -eq 'check') { $answer.status = 'available'; return }
    if ([int](Invoke-Git "rev-list --count $new..HEAD") -gt 0) { throw 'This git clone has commits that are not on GitHub, so it was left alone.' }

    # Files changed here that the update changes too: only wiki data, or a file that already is the new one, may be replaced.
    $edited = Get-Lines (Invoke-Git 'diff --name-only HEAD')
    $extra = Get-Lines (Invoke-Git 'ls-files --others --exclude-standard')
    $replace = @(); $own = @()
    foreach ($f in $changed) {
        $isEdited = $edited -ccontains $f
        if (-not $isEdited -and $extra -cnotcontains $f) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $Addon $f))) { $own += $f; continue }
        $same = (Invoke-Git "hash-object -- `"$f`"") -eq (Invoke-Git "rev-parse --verify --quiet `"${new}:$f`"" -MayFail)
        if ($same -or $wikiFiles -ccontains $f) { $replace += @{ path = $f; tracked = $isEdited } } else { $own += $f }
    }
    if ($own.Count -gt 0) { throw ('This git clone has your own unsaved changes in: ' + ($own -join ', ') + '. Nothing was changed.') }
    foreach ($r in $replace) { Backup-File $r.path }
    try {
        foreach ($r in $replace) {
            if ($r.tracked) { $null = Invoke-Git "checkout --quiet HEAD -- `"$($r.path)`"" }
            else { Remove-Item -LiteralPath (Join-Path $Addon $r.path) }
        }
        $null = Invoke-Git "merge --quiet --ff-only $new"
    } catch {
        foreach ($r in $replace) { [IO.File]::Copy((Join-Path $script:backup $r.path), (Join-Path $Addon $r.path), $true) }
        throw
    }
    $answer.status = 'updated'
}

# ----- plain copy -----
function Get-BlobHash([byte[]]$bytes) {
    $head = [Text.Encoding]::ASCII.GetBytes("blob $($bytes.Length)`0")
    $sha = [Security.Cryptography.SHA1]::Create()
    $null = $sha.TransformBlock($head, 0, $head.Length, $null, 0)
    $null = $sha.TransformFinalBlock($bytes, 0, $bytes.Length)
    return [BitConverter]::ToString($sha.Hash).Replace('-', '').ToLowerInvariant()
}
# The same file, also when only its line endings differ (copied from a Windows git clone).
function Test-SameFile([string]$path, [string]$hash) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ((Get-BlobHash $bytes) -eq $hash) { return $true }
    if ($path -match '\.(dll|png)$') { return $false }
    $latin = [Text.Encoding]::GetEncoding(28591)
    return (Get-BlobHash $latin.GetBytes($latin.GetString($bytes).Replace("`r`n", "`n"))) -eq $hash
}
function New-Web {
    $w = New-Object Net.WebClient
    $w.Encoding = [Text.Encoding]::UTF8
    $w.Headers['User-Agent'] = 'infomanager-updater'
    return $w
}
function Update-Copy {
    $commit = (New-Web).DownloadString("https://api.github.com/repos/$repo/commits/main") | ConvertFrom-Json
    $new = [string]$commit.sha
    if ($new -notmatch '^[0-9a-f]{40}$') { throw 'The answer from GitHub could not be read.' }
    $answer.newest = $new
    $answer.date = ([datetime]$commit.commit.committer.date).ToString('yyyy-MM-dd')
    $answer.subject = ([string]$commit.commit.message -split "`n")[0]
    $tree = (New-Web).DownloadString("https://api.github.com/repos/$repo/git/trees/${new}?recursive=1") | ConvertFrom-Json
    $files = @($tree.tree | Where-Object { $_.type -eq 'blob' -and $_.mode -ne '120000' -and $_.path -notmatch $skip })
    if ($tree.truncated -or -not ($files | Where-Object { $_.path -ceq 'infomanager.lua' })) { throw 'The list of files from GitHub is not complete.' }
    $todo = @()
    foreach ($f in $files) {
        $full = [IO.Path]::GetFullPath((Join-Path $Addon $f.path))
        if ($f.path -match '[\\:*?"<>|]' -or -not $full.StartsWith($Addon + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'The list of files from GitHub has a bad name in it.' }
        if (-not (Test-SameFile $full $f.sha)) { $todo += @{ path = $f.path.Replace('/', '\'); url = $f.path; sha = $f.sha } }
    }
    $answer.files = $todo.Count
    if ($todo.Count -eq 0) { $answer.status = 'current'; return }
    if ($Mode -eq 'check') { $answer.status = 'available'; return }

    # Everything is downloaded and checked before any file of the addon is touched.
    $script:staging = Join-Path $Config "update_download_$Run"
    foreach ($t in $todo) {
        $url = "https://raw.githubusercontent.com/$repo/$new/" + (($t.url -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')
        $bytes = (New-Web).DownloadData($url)
        if ((Get-BlobHash $bytes) -ne $t.sha) { throw "$($t.url) did not download correctly. Nothing was changed." }
        $to = Join-Path $script:staging $t.path
        $null = New-Item -ItemType Directory -Force (Split-Path -Parent $to)
        [IO.File]::WriteAllBytes($to, $bytes)
    }
    foreach ($t in $todo) {
        $t.had = Test-Path -LiteralPath (Join-Path $Addon $t.path) -PathType Leaf
        if ($t.had) { Backup-File $t.path }
    }
    $done = @()
    try {
        foreach ($t in $todo) {
            $to = Join-Path $Addon $t.path
            $null = New-Item -ItemType Directory -Force (Split-Path -Parent $to)
            $done += $t
            [IO.File]::Copy((Join-Path $script:staging $t.path), $to, $true)
        }
    } catch {
        $why = $_.Exception.GetBaseException().Message
        $left = @()
        foreach ($t in $done) {
            $to = Join-Path $Addon $t.path
            try {
                if ($t.had) { [IO.File]::Copy((Join-Path $script:backup $t.path), $to, $true) }
                elseif (Test-Path -LiteralPath $to) { Remove-Item -LiteralPath $to }
            } catch { $left += $t.path }
        }
        # A file that could not be written could not be put back either, but it still has its old contents.
        $left = @($left | Where-Object { (Get-FileHash -LiteralPath (Join-Path $Addon $_)).Hash -ne (Get-FileHash -LiteralPath (Join-Path $script:backup $_)).Hash })
        if ($left.Count -gt 0) { throw "$why Not put back: $($left -join ', ') (your old files are in the backup folder)." }
        throw "$why Your old files were put back."
    }
    $answer.status = 'updated'
}

$mutex = New-Object Threading.Mutex $false, 'InfoManagerUpdate'
$mine = $false
try {
    $null = New-Item -ItemType Directory -Force $Config
    # Two game windows can both ask; one at a time.
    try { $mine = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $mine = $true }
    if (-not $mine) { throw 'Another update check is already running. Try again in a moment.' }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if (Test-Path -LiteralPath (Join-Path $Addon '.git')) { Update-Clone } else { Update-Copy }
    if ($answer.status -eq 'updated') { Remove-OldBackups }
} catch {
    $e = $_.Exception
    while ($e.InnerException) { $e = $e.InnerException }
    $answer.status = 'error'
    $answer.error = $e.Message
    if ($e -is [Net.WebException]) {
        $code = if ($e.Response) { [int]$e.Response.StatusCode } else { 0 }
        $answer.error = if ($code -in 403, 429) { 'GitHub is asking to slow down. Try again in an hour.' } elseif ($code -gt 0) { "GitHub answered with error $code." } else { 'GitHub could not be reached.' }
    }
} finally {
    if ($staging -and (Test-Path -LiteralPath $staging)) { try { Remove-Item -LiteralPath $staging -Recurse -Force } catch { } }
    if ($mine) { $mutex.ReleaseMutex() }
    Write-Answer
}
