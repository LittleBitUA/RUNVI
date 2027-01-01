[CmdletBinding()]
param([Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$GameRoot,
      [string]$Output = (Join-Path $env:TEMP ("RUNVI-0.35.1-" + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '.log')))
$ErrorActionPreference = "Stop"
$src = Join-Path $GameRoot 'vise.log'
if (!(Test-Path -LiteralPath $src -PathType Leaf)) { throw "vise.log not found" }
if (Test-Path -LiteralPath $Output) { throw 'Choose a new log file name.' }
$rows = New-Object 'System.Collections.Generic.List[string]'
$current = $false
Get-Content -LiteralPath $src -Encoding UTF8 | ForEach-Object {
    $line = $_
    if ($line -match 'RUNVI ([0-9]+\.[0-9]+\.[0-9]+) loaded') {
        $current = $Matches[1] -eq '0.35.1'
        $rows.Clear()
    }
    if ($current -and $line -match 'RUNVI78\||RUNVI\||RUNVI |runvi_30\.luau|rv78_[0-9a-f]+_') {
        foreach ($private in @($GameRoot, $env:USERPROFILE, $env:LOCALAPPDATA)) {
            if ($private) { $line = $line -ireplace ([regex]::Escape($private)), '[PATH]' }
        }
        $line = $line -ireplace '[a-z]:[\\/]Users[\\/][^\\/\r\n]+', '[USER]'
        $rows.Add($line)
    }
}
if (!$current -or !$rows.Count) { throw 'Latest detected session is not RUNVI 0.35.1.' }
$path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
$bytes = [Text.Encoding]::UTF8.GetBytes(($rows -join [Environment]::NewLine) + [Environment]::NewLine)
$stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
Write-Host "Log ready: $Output ($($rows.Count) lines). Review it before sharing."
