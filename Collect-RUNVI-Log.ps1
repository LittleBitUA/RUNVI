[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$GameRoot,
  [string]$Output = (Join-Path ([Environment]::GetFolderPath('Desktop')) ('RUNVI_' + (Get-Date -Format 'yyyyMMdd_HHmmss_fff') + '.log'))
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $GameRoot).ProviderPath
$src=@((Join-Path $root 'vise.log'),(Join-Path $root 'native/vise.log')) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Get-Item | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (!$src) { throw 'vise.log not found.' }
if (Test-Path -LiteralPath $Output) { throw 'Choose a new output filename.' }
$rows=New-Object 'System.Collections.Generic.List[string]'
Get-Content -LiteralPath $src.FullName -Encoding UTF8 -Tail 150000 | ForEach-Object {
    $line=$_
    if ($line -match 'RUNVI \d+\.\d+\.\d+(?:-preview\.\d+)? loaded;') { $rows.Clear() }
    if ($line -match 'RUNVI78\||RUNVI\||RUNVI |runvi_30\.luau|rv78_[0-9a-f]+_') {
        foreach ($private in @($root,$env:USERPROFILE,$env:LOCALAPPDATA)) {
            if ($private) { $line=$line -ireplace ([regex]::Escape($private)),'[PATH]' }
        }
        $line=$line -ireplace '[a-z]:[\\/]Users[\\/][^\\/\r\n]+','[USER]'
        $rows.Add($line)
    }
}
if (!$rows.Count) { throw 'No RUNVI records found.' }
$dest=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$bytes=[Text.Encoding]::UTF8.GetBytes(($rows -join [Environment]::NewLine)+[Environment]::NewLine)
$stream=[IO.File]::Open($dest,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
try { $stream.Write($bytes,0,$bytes.Length) } finally { $stream.Dispose() }
Write-Host "Log ready: $Output ($($rows.Count) lines). Review before sharing."
