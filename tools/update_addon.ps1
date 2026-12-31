# InfoManager: checks GitHub (jcofer555/infomanager, main) for newer versions of the addon and installs one.
# Started hidden by im_update.lua (Check now and Update at the top of the window, or /info update).
#   -Mode check    lists the versions newer than the one in the addon folder
#   -Mode update   backs up the files it replaces, then installs version -To
#   -Config        the addon's config folder; backups go to update_backups\ in it
#   -Run           name of this run; the answer is written to update_addon_<Run>.result in -Config
# The versions come from the commits on main: a commit whose title starts with "v1.2.3:" made version 1.2.3.
# Commits after it without a version (the weekly wiki data) belong to it too.
# GitHub's list of files has a fingerprint (git blob hash) of each one, so only the files that differ are
# downloaded, and every download is checked against it.
# A copy that is a git clone is updated with git (fetch, then a fast-forward), never by overwriting files.
param([int]$GamePid = 0, [ValidateSet('check', 'update')][string]$Mode = 'check', [string]$Config = '', [string]$Run = '0', [string]$Addon = '', [string]$To = '')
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

# ----- versions -----
function Get-InstalledVersion {
    $p = Join-Path $Addon 'infomanager.lua'
    if ((Test-Path -LiteralPath $p) -and ([IO.File]::ReadAllText($p) -match "addon\.version\s*=\s*'(\d+(\.\d+){1,3})'")) { return [version]$Matches[1] }
    return [version]'0.0'
}
# $commits: newest first, each with sha, date and subject. Puts the newer versions in the answer (newest first)
# and returns the one to install (-To), or nothing when only looking or when there is none.
function Select-Version($commits) {
    $have = Get-InstalledVersion
    $found = @{}; $last = $null
    foreach ($c in $commits) {
        if ($null -eq $last) { $last = $c }
        if ($c.subject -match '^v(\d+(\.\d+){1,3}):\s*(.*)$') {
            $name = $Matches[1]; $what = $Matches[3]
            if ([version]$name -gt $have -and -not $found.ContainsKey($name)) {
                $found[$name] = @{ name = $name; sha = $last.sha; date = $c.date; subject = $what }
            }
            $last = $null
        }
    }
    $list = @($found.Values | Sort-Object { [version]$_.name } -Descending)
    $n = 0
    foreach ($v in $list) { $n++; $answer["version$n"] = "$($v.name)|$($v.date)|$($v.subject)" }
    if ($n -eq 0) { $answer.status = 'current'; return }
    if ($Mode -eq 'check') { $answer.status = 'available'; return }
    $pick = $list | Where-Object { $_.name -eq $To } | Select-Object -First 1
    if (-not $pick) { throw "Version $To was not found among the newer versions on GitHub." }
    $answer.installed = $pick.name
    return $pick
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

# The tracked files that differ from the last commit: path -> hash ('' when the file is missing). By contents:
# git status goes by size and time, and can miss a file that was copied back from a backup.
function Get-EditedFiles {
    $want = @{}
    foreach ($l in (Get-Lines (Invoke-Git 'ls-tree -r HEAD'))) { if ($l -match '^100\d+ blob ([0-9a-f]+)\t(.+)$') { $want[$Matches[2]] = $Matches[1] } }
    $edited = @{}
    foreach ($f in $want.Keys) {
        $full = Join-Path $Addon $f
        if (Test-SameFile $full $want[$f]) { continue }
        if (Test-Path -LiteralPath $full -PathType Leaf) { $edited[$f] = (Invoke-Git "hash-object -- `"$f`"") } else { $edited[$f] = '' }
    }
    return $edited
}

function Update-Clone {
    $answer.clone = 'yes'
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $script:git = $cmd.Source }
    else { $script:git = "$env:ProgramFiles\Git\cmd\git.exe", "${env:ProgramW6432}\Git\cmd\git.exe", "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe" | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1 }
    if (-not $script:git) { throw 'This copy is a git clone, but git was not found.' }
    $branch = Invoke-Git 'rev-parse --abbrev-ref HEAD'
    if ($branch -ne 'main') { throw "This copy is a git clone on '$branch', not main, so it was left alone." }
    $null = Invoke-Git 'fetch --quiet origin main'
    $commits = foreach ($l in (Get-Lines (Invoke-Git 'log --first-parent -n 200 --format=%H|%cs|%s FETCH_HEAD'))) {
        $part = $l -split '\|', 3
        @{ sha = $part[0]; date = $part[1]; subject = $part[2] }
    }
    $pick = Select-Version @($commits)
    if (-not $pick) { return }
    $new = $pick.sha
    if ([int](Invoke-Git 'rev-list --count FETCH_HEAD..HEAD') -gt 0) { throw 'This git clone has commits that are not on GitHub, so it was left alone.' }
    $changed = Get-Lines (Invoke-Git "diff --name-only HEAD $new")

    # Files that aren't as git has them. What may be replaced: an older version of the file (put back by hand), wiki
    # data the update changes too, a file that already is the new one, and a missing file. Anything else is someone's own work.
    $edited = Get-EditedFiles
    $extra = Get-Lines (Invoke-Git 'ls-files --others --exclude-standard')
    # Went back to an older version by hand: git has a newer version than the files. Own work then can't be told from old files.
    $wentBack = (Invoke-Git 'show HEAD:infomanager.lua') -match "addon\.version\s*=\s*'(\d+(\.\d+){1,3})'" -and [version]$Matches[1] -ne (Get-InstalledVersion)
    $replace = @(); $own = @()
    foreach ($f in $edited.Keys) {
        $hash = $edited[$f]
        $inUpdate = $changed -ccontains $f
        if ($hash -eq '') { $replace += @{ path = $f; tracked = $true; missing = $true }; continue }
        $old = (Invoke-Git "log -n 300 --raw --no-abbrev --format= HEAD -- `"$f`"") -match "\b$hash\b"
        $same = $inUpdate -and $hash -eq (Invoke-Git "rev-parse --verify --quiet `"${new}:$f`"" -MayFail)
        if ($old -or $same -or ($inUpdate -and $wikiFiles -ccontains $f)) { $replace += @{ path = $f; tracked = $true } }
        elseif ($inUpdate -or ($wentBack -and $wikiFiles -cnotcontains $f)) { $own += $f }
    }
    foreach ($f in $extra) {
        if ($changed -cnotcontains $f) { continue }
        if ((Invoke-Git "hash-object -- `"$f`"") -eq (Invoke-Git "rev-parse --verify --quiet `"${new}:$f`"" -MayFail)) { $replace += @{ path = $f; tracked = $false } } else { $own += $f }
    }
    if ($own.Count -gt 0) { throw ('This git clone has your own unsaved changes in: ' + ($own -join ', ') + '. Nothing was changed.') }
    $answer.files = @($changed + @($replace | ForEach-Object { $_.path }) | Sort-Object -Unique).Count
    foreach ($r in $replace) { if (-not $r.missing) { Backup-File $r.path } }
    try {
        foreach ($r in $replace) {
            # Removed first: git can take a file with the same size and time for unchanged, and would leave it.
            if (-not $r.missing) { Remove-Item -LiteralPath (Join-Path $Addon $r.path) }
            if ($r.tracked) { $null = Invoke-Git "checkout --quiet HEAD -- `"$($r.path)`"" }
        }
        # Forward as a rule; back when git has a newer version than the one picked. Neither touches other edited files.
        if ($null -ne (Invoke-Git "merge-base --is-ancestor HEAD $new" -MayFail)) { $null = Invoke-Git "merge --quiet --ff-only $new" }
        else { $null = Invoke-Git "reset --quiet --keep $new" }
    } catch {
        foreach ($r in $replace) { if (-not $r.missing) { [IO.File]::Copy((Join-Path $script:backup $r.path), (Join-Path $Addon $r.path), $true) } }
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
    $page = (New-Web).DownloadString("https://api.github.com/repos/$repo/commits?sha=main&per_page=100") | ConvertFrom-Json
    $commits = foreach ($c in $page) {
        @{ sha = [string]$c.sha; date = ([datetime]$c.commit.committer.date).ToString('yyyy-MM-dd'); subject = ([string]$c.commit.message -split "`n")[0] }
    }
    $pick = Select-Version @($commits)
    if (-not $pick) { return }
    $new = $pick.sha
    if ($new -notmatch '^[0-9a-f]{40}$') { throw 'The answer from GitHub could not be read.' }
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
