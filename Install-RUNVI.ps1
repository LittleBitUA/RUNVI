[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$GameRoot)
$ErrorActionPreference = "Stop"
$GameRoot = (Resolve-Path -LiteralPath $GameRoot).ProviderPath
if ($GameRoot.TrimEnd([char[]]"\/") -ieq $PSScriptRoot.TrimEnd([char[]]"\/")) { throw "Extract RUNVI to a separate folder first." }
if (!(Test-Path -LiteralPath (Join-Path $GameRoot 'plugins/vise-menu.asi') -PathType Leaf)) {
    Write-Warning 'VISE Menu not detected. The custom menu may be unavailable.'
}
if (Get-Process -Name tequila -ErrorAction SilentlyContinue) { throw "Close Tequila before installing RUNVI." }
foreach ($rel in @("tequila.exe","vise_core.dll","plugins\vise-luau.asi","plugins\vise-vfs.asi")) {
    if (!(Test-Path -LiteralPath (Join-Path $GameRoot $rel) -PathType Leaf)) { throw "Wrong active runner or missing VISE: $rel" }
}
$files = @("scripts\runvi_30.luau","scripts\runvi\logo.png","scripts\runvi\flow-bold-italic.ttf","scripts\runvi\font-license.txt")
foreach ($i in @(1,2,3,5,6)) { $files += "scripts\runvi\scene$i.png" }
foreach ($model in @("fbf1dae41545b75d","6b13b6b43f959856")) {
    foreach ($clip in @("front","back","gainer","superman","blansh","droptuck","flash","pike","sideright","back720","sideleft","layout","backfull","wallback","wallflash","wallpike","frog","gainerfull","cork","inward","inside","doubleback","fullback","wallfront","wallside","wallfull","wall720","doublewall","monkey","dash","speed","accuracy","bomb","handstand","palmdrop","flick","turn","flyroll","monkeygainer","reverse","overbah","front540","tsuka","wallleg","wallgainer","rayden","palm","palmblansh","steep","palmside","wallroll","roundat","backroll","roll")) {
        $files += "mods\stream\addon\rv78_${model}_${clip}.zcd"
    }
}
if ($files.Count -ne 117) { throw "Incomplete installation manifest." }
$manifest = Join-Path $PSScriptRoot "SHA256SUMS.txt"
if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) { throw "Missing SHA256SUMS.txt." }
$expected = @{}
foreach ($line in (Get-Content -LiteralPath $manifest)) {
    if ($line -match '^([0-9a-fA-F]{64})  \./(.+)$') {
        $expected[$Matches[2].Replace('/','\')] = $Matches[1]
    }
}
foreach ($rel in $files) {
    $src = Join-Path $PSScriptRoot $rel
    if (!(Test-Path -LiteralPath $src -PathType Leaf)) { throw "Missing source: $rel" }
    if (!$expected.ContainsKey($rel) -or (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ine $expected[$rel]) {
        throw "Source checksum mismatch: $rel"
    }
}
$dir = Join-Path $GameRoot "scripts"
if (Test-Path -LiteralPath (Join-Path $dir "parkour.luau") -PathType Leaf) {
    throw "Conflicting Parkour mod detected. Temporarily rename parkour.luau to parkour.luau.disabled before installing. It will not be modified by RUNVI."
}
$previous = @(Get-ChildItem -LiteralPath $dir -File -Filter "*.luau" -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match "^(lb_freerunning_|runvi_)([0-9]+([_.-].*)?|calibration|probe)\.luau$" })
$backup = Join-Path $env:LOCALAPPDATA ("RUNVI\Backups\" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + [guid]::NewGuid().ToString("N"))
[IO.Directory]::CreateDirectory($backup) | Out-Null
Write-Host "Backup: $backup"
# Backup everything before changing the installation.
foreach ($f in $previous) {
    $saved = Join-Path $backup ("scripts\" + $f.Name)
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($saved)) | Out-Null
    Copy-Item -LiteralPath $f.FullName -Destination $saved -Force
}
foreach ($rel in $files) {
    $target = Join-Path $GameRoot $rel
    if (Test-Path -LiteralPath $target -PathType Container) { throw "A directory blocks a file: $target" }
    if (Test-Path -LiteralPath $target -PathType Leaf) {
        $saved = Join-Path $backup $rel
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($saved)) | Out-Null
        Copy-Item -LiteralPath $target -Destination $saved -Force
    }
}
if (Get-Process -Name tequila -ErrorAction SilentlyContinue) { throw "Tequila opened during preflight; no game files changed." }
try {
    foreach ($f in $previous) { Remove-Item -LiteralPath $f.FullName -Force }
    foreach ($rel in $files) {
        $src = Join-Path $PSScriptRoot $rel
        $target = Join-Path $GameRoot $rel
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target)) | Out-Null
        Copy-Item -LiteralPath $src -Destination $target -Force
        if ($expected[$rel] -ine (Get-FileHash -Algorithm SHA256 -LiteralPath $target).Hash) { throw "Hash mismatch: $rel" }
        Write-Host "PASS: $rel" -ForegroundColor Green
    }
} catch {
    foreach ($rel in $files) {
        $target = Join-Path $GameRoot $rel
        $saved = Join-Path $backup $rel
        if (Test-Path -LiteralPath $saved -PathType Leaf) {
            Copy-Item -LiteralPath $saved -Destination $target -Force
        } elseif (Test-Path -LiteralPath $target -PathType Leaf) {
            Remove-Item -LiteralPath $target -Force
        }
    }
    foreach ($f in $previous) {
        $saved = Join-Path $backup ("scripts\" + $f.Name)
        Copy-Item -LiteralPath $saved -Destination $f.FullName -Force
    }
    throw
}
Write-Host "RUNVI 0.35.1 MENU UPDATE INSTALLED" -ForegroundColor Green
Write-Host "Home: enable. Num8: toggle menu. Tab: tabs. Space: edit controls. Esc: back."
Write-Host "DualSense: modifier + L3 + R3 together. D-pad: select. L1/R1: tabs. Circle: back."
Write-Host "117 files verified. Test in Tequila with VISE Menu active."
