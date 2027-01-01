[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root = Split-Path -Parent $PSScriptRoot
$lab = Join-Path ([IO.Path]::GetTempPath()) ("RUNVI-test-"+[guid]::NewGuid().ToString("N"))
$old = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = Join-Path $lab 'app'
    $game = Join-Path $lab 'Game test'
    $src = Join-Path $lab 'Unpacked'
    New-Item -ItemType Directory -Path "$game/scripts","$game/plugins","$game/native" -Force | Out-Null
    foreach ($name in @('tequila.exe','native/tequila.exe','vise_core.dll','plugins/vise-luau.asi','plugins/vise-vfs.asi','plugins/vise-menu.asi','scripts/runvi_30.luau','scripts/runvi_extra.luau','scripts/runvi_27.luau')) {
        Set-Content -LiteralPath "$game/$name" -Value 'old'
    }
    Expand-Archive -LiteralPath "$root/dist/RUNVI_0.35.1_Windows.zip" -DestinationPath $src
    $target="$game/scripts/runvi_30.luau"
    $installer="$src/Install-RUNVI.ps1"
    $null = & $installer -GameRoot $game 6>$null
    if ((Get-Content -LiteralPath "$game/scripts/runvi_extra.luau") -ne 'old') { throw 'Unexpected change to unrelated script' }
    if (Test-Path -LiteralPath "$game/scripts/runvi_27.luau") { throw 'Old version still running' }
    if (!(Select-String -SimpleMatch 'RUNVI 0.35.1' $target)) { throw 'Wrong script' }
    if ((Get-ChildItem "$game/mods/stream/addon" -Filter '*.zcd').Count -ne 108) { throw 'Missing assets' }
    $backup=(Get-ChildItem -LiteralPath "$env:LOCALAPPDATA/RUNVI/Backups" -Directory | Select-Object -First 1).FullName
    foreach ($script in @('runvi_30.luau','runvi_27.luau')) {
        if ((Get-Content "$backup/scripts/$script") -ne 'old') { throw 'Backup failed' }
    }
    $oldhash=(Get-FileHash $target).Hash
    $broken=Get-ChildItem "$src/mods/stream/addon" -Filter '*.zcd' | Select-Object -First 1
    Set-Content -LiteralPath $broken.FullName -Value 'bad'
    $rejected=$false
    try { & $installer -GameRoot $game } catch {
        if ($_.Exception.Message -match 'Source checksum mismatch') { $rejected=$true } else { throw }
    }
    if (!$rejected -or (Get-FileHash $target).Hash -ne $oldhash) { throw 'Corrupt payload was accepted' }
    Set-Content "$game/vise.log" @('RUNVI 0.35.0 loaded','RUNVI 0.35.1 loaded','RUNVI|E|PLANT',"RUNVI $game/file",'RUNVI C:\Users\ExampleName\Documents\x','not relevant')
    & "$src/Collect-RUNVI-Log.ps1" -GameRoot $game -Output "$lab/sample.log"
    $lines=@(Get-Content "$lab/sample.log")
    if ($lines.Count -ne 4 -or ($lines -match 'ExampleName|Game test|0\.35\.0')) { throw 'Log selection/redaction failed' }
    $refused = $false
    try { & "$src/Collect-RUNVI-Log.ps1" -GameRoot $game -Output "$lab/sample.log" } catch {
        if ($_.Exception.Message -match 'Choose a new log') { $refused = $true } else { throw }
    }
    if (!$refused) { throw 'Existing log overwritten' }
    Write-Host 'PASS installation, backup, previous version, file isolation, rejection of corrupt media and log filtering'
} finally {
    $env:LOCALAPPDATA=$old
    if (Test-Path -LiteralPath $lab) { Remove-Item -LiteralPath $lab -Recurse -Force }
}
