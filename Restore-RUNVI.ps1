[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$GameRoot,[Parameter(Mandatory=$true)][string]$BackupPath)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $GameRoot).ProviderPath.TrimEnd([char[]]'\/')
$backup=(Resolve-Path -LiteralPath $BackupPath).ProviderPath
if(Get-Process -Name 'tequila*' -ErrorAction SilentlyContinue){throw 'Close Tequila before rollback.'}
$receipt=Get-Content -LiteralPath (Join-Path $backup 'install-receipt.json') -Raw | ConvertFrom-Json
if($receipt.Version -ne '0.0.1' -or $receipt.GameRoot -ine $root){throw 'This receipt belongs to a different RUNVI installation.'}
$manifest=@{}
foreach($line in Get-Content -LiteralPath (Join-Path $PSScriptRoot 'SHA256SUMS.txt')){
 if($line -notmatch '^([0-9a-fA-F]{64})  \./(.+)$'){throw 'Invalid release manifest'}
 $manifest[$Matches[2]]=$Matches[1]
}
$seen=@{};$jobs=@()
foreach($j in @($receipt.Jobs)){
 $rel=[string]$j.Rel;$loc=[string]$j.LocalRel
 if(!$manifest.ContainsKey($rel) -or $rel -match '(^|/)\.\.(/|$)' -or $j.After -ine $manifest[$rel] -or $loc -notin @($rel,"native/$rel") -or $seen.ContainsKey($loc)){throw 'Invalid receipt.'}
 $seen[$loc]=$true
 $target=Join-Path $root $loc;$saved=Join-Path $backup $loc
 # Refuse redirected paths, even when the receipt was genuine.
 $cur=$target;while($cur -and $cur.Length -ge $root.Length){
  $obj=Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
  if($obj -and ($obj.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw "Redirected path: $cur"}
  if($cur -ieq $root){break};$cur=Split-Path -Parent $cur
 }
 if(!(Test-Path -LiteralPath $target -PathType Leaf) -or (Get-FileHash -LiteralPath $target).Hash -ine $j.After){throw "File changed after installation: $loc. Nothing restored."}
 if($j.Existed -and (!(Test-Path -LiteralPath $saved -PathType Leaf) -or (Get-FileHash -LiteralPath $saved).Hash -ine $j.Before)){throw "Missing or invalid backup: $loc."}
 $jobs += [pscustomobject]@{Target=$target;Saved=$saved;Existed=$j.Existed;Before=$j.Before;Rel=$rel}
}
if(Get-Process -Name 'tequila*' -ErrorAction SilentlyContinue){throw 'Game opened during preflight.'}
$done=@()
try{
 foreach($j in $jobs){
  $done+=$j
  if($j.Existed){Copy-Item -LiteralPath $j.Saved -Destination $j.Target -Force;if((Get-FileHash -LiteralPath $j.Target).Hash -ine $j.Before){throw 'Restore checksum failed.'}}
  else{Remove-Item -LiteralPath $j.Target -Force}
 }
}catch{
 foreach($j in $done){Copy-Item -LiteralPath (Join-Path $PSScriptRoot $j.Rel) -Destination $j.Target -Force}
 throw
}
Write-Host "Rolled back $($jobs.Count) RUNVI files. Config and other mods untouched." -ForegroundColor Green
