[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$GameRoot,
    [string]$LauncherExe,
    [string[]]$LauncherArgs,
    [string]$ReleaseJsonPath
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $GameRoot).ProviderPath.TrimEnd([char[]]'\/')
$prefix = $root + [IO.Path]::DirectorySeparatorChar
$running = Get-Process | Where-Object {
    try { $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) } catch { $false }
}
if ($running) { throw 'Close the game and launcher before checking for updates.' }
$layouts = @($root, (Join-Path $root 'native')) | Where-Object {
    Test-Path -LiteralPath (Join-Path $_ 'scripts/runvi_30.luau') -PathType Leaf
}
if (!$layouts.Count) { throw 'RUNVI not found: select the existing Tequila root.' }
if ($LauncherExe) {
    if (![IO.Path]::IsPathRooted($LauncherExe)) { $LauncherExe = Join-Path $root $LauncherExe }
    $LauncherExe = (Resolve-Path -LiteralPath $LauncherExe).ProviderPath
    if (!(Test-Path -LiteralPath $LauncherExe -PathType Leaf) -or [IO.Path]::GetExtension($LauncherExe) -ine '.exe') {
        throw 'Specify the existing game launcher executable.'
    }
}
function Parse-RUNVIVersion([string]$tag) {
    if ($tag -cmatch '^v?(\d{1,5})\.(\d{1,5})\.(\d{1,5})(?:-preview\.(\d{1,5}))?$') {
        $pre = $Matches[4]
        if ($pre -ne '' -and $null -ne $pre -and [int]$pre -lt 1) { return }
        $stable = if ([string]::IsNullOrEmpty($pre)) { 1 } else { 0 }
        $pv = if ($stable) { 0 } else { [int]$pre }
        return [pscustomobject]@{
            Version = $tag.TrimStart('v')
            SortKey = ('{0:D5}.{1:D5}.{2:D5}.{3}.{4:D5}' -f [int]$Matches[1],[int]$Matches[2],[int]$Matches[3],$stable,$pv)
        }
    }
}
try {
    if ($ReleaseJsonPath) {
        $releases = Get-Content -LiteralPath $ReleaseJsonPath -Raw | ConvertFrom-Json
    } else {
        $releases = Invoke-RestMethod -Uri 'https://api.github.com/repos/LittleBitUA/RUNVI/releases?per_page=30' -Headers @{
            'User-Agent'='RUNVI-version-check'
            'Accept'='application/vnd.github+json'
        } -TimeoutSec 7 -UseBasicParsing
    }
    $base = @($releases | Where-Object { $_.draft -eq $false -and $_.prerelease -eq $false -and $_.tag_name -ceq 'v0.0.1' }) | Select-Object -First 1
    if (!$base) { throw 'Public RUNVI v0.0.1 is not published yet.' }
    $since = [DateTimeOffset]::Parse([string]$base.published_at)
    $versions = @($releases | Where-Object {
        $_.draft -eq $false -and $_.prerelease -eq $false -and $_.tag_name -is [string] -and $_.published_at -and
        [DateTimeOffset]::Parse([string]$_.published_at) -ge $since
    } | ForEach-Object { Parse-RUNVIVersion $_.tag_name })
    $latest = $versions | Sort-Object SortKey -Descending | Select-Object -First 1
    if (!$latest) { throw 'No recognized public RUNVI releases.' }
    $checked = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    # Generated data only; never save or execute GitHub release body.
    $data = "return {repo='LittleBitUA/RUNVI',channel='public-v1',latest='$($latest.Version)',checkedAt=$checked}" + [Environment]::NewLine
    foreach ($layout in $layouts) {
        $lib = Join-Path $layout 'scripts/lib'
        [IO.Directory]::CreateDirectory($lib) | Out-Null
        $dest = Join-Path $lib 'runvi_release_status.luau'
        $temp = "$dest.new.$([guid]::NewGuid().ToString('N'))"
        $backup = "$temp.old"
        try {
            [IO.File]::WriteAllText($temp,$data,[Text.UTF8Encoding]::new($false))
            if (Test-Path -LiteralPath $dest -PathType Leaf) { [IO.File]::Replace($temp,$dest,$backup) }
            else { [IO.File]::Move($temp,$dest) }
        } finally {
            if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
            if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Force }
        }
    }
    Write-Host "Published RUNVI version: $($latest.Version)"
} catch {
    Write-Warning ("Version check unavailable: " + $_.Exception.Message + ". Starting the game is still safe; no update is installed.")
}
if ($LauncherExe) {
    if ($LauncherArgs.Count) { Start-Process -FilePath $LauncherExe -WorkingDirectory (Split-Path $LauncherExe -Parent) -ArgumentList $LauncherArgs }
    else { Start-Process -FilePath $LauncherExe -WorkingDirectory (Split-Path $LauncherExe -Parent) }
}
