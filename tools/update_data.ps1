# InfoManager: downloads the newest wiki-based data files (built weekly on GitHub by
# tools/update_*.php) into the addon folder. Started hidden by the Guides tab's
# "Get the newest wiki data" button. Writes tools\update_data.result ("ok ..." or "error ...").
param([int]$GamePid = 0, [string]$Files = 'guides_data.lua,log_guides.lua,battles_data.lua,sc_data.lua,aggro_mobs.lua,synth_data.lua')
$ErrorActionPreference = 'Stop'
$addon = Split-Path -Parent $PSScriptRoot
$result = Join-Path $PSScriptRoot 'update_data.result'
$base = 'https://raw.githubusercontent.com/jcofer555/infomanager/main/'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $done = @()
    foreach ($f in $Files.Split(',')) {
        $f = $f.Trim()
        if ($f -notmatch '^[A-Za-z0-9_]+\.lua$') { continue }
        $tmp = Join-Path $addon ($f + '.download')
        Invoke-WebRequest -UseBasicParsing -Uri ($base + $f) -OutFile $tmp
        $text = Get-Content -Raw -Encoding UTF8 $tmp
        if ($text -notmatch 'return \{') { Remove-Item $tmp; throw "$f did not look right" }
        Move-Item -Force $tmp (Join-Path $addon $f)
        $done += $f
    }
    Set-Content -Encoding ASCII $result ('ok ' + ($done -join ', '))
} catch {
    Set-Content -Encoding ASCII $result ('error ' + $_.Exception.Message)
}
