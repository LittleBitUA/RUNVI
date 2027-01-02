[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateNotNullOrEmpty()][string]$GameRoot,
 [ValidateSet('Auto','Root','Native','Both')][string]$Layout='Auto'
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $GameRoot).ProviderPath.TrimEnd([char[]]'\/')
if($root -ieq $PSScriptRoot.TrimEnd([char[]]'\/')){throw 'Extract RUNVI to a separate folder.'}
function Assert-Closed { if(Get-Process -Name 'tequila*' -ErrorAction SilentlyContinue){throw 'Close Tequila and its launcher before making changes.'} }
Assert-Closed
$native=Join-Path $root 'native'
function Has-Runner([string]$p) {
 foreach($r in @('tequila.exe','vise_core.dll','plugins/vise-luau.asi','plugins/vise-vfs.asi')){
  if(!(Test-Path -LiteralPath (Join-Path $p $r) -PathType Leaf)){return $false}
 }
 return $true
}
if(!(Has-Runner $root) -and !(Has-Runner $native)){throw 'Select the Tequila folder containing the game and VISE Luau/VFS (not the extracted RUNVI folder).'}
$nativeEvidence=(Has-Runner $native) -or (Test-Path -LiteralPath (Join-Path $native 'scripts/runvi_30.luau') -PathType Leaf) -or ((Test-Path -LiteralPath (Join-Path $native 'scripts') -PathType Container) -and (Test-Path -LiteralPath (Join-Path $native 'mods') -PathType Container))
$layouts=switch($Layout){
 'Root' {@('')}
 'Native' {@('native')}
 'Both' {@('','native')}
 default {if(Has-Runner $root){@('');if($nativeEvidence){'native'}}else{@('native')}}
}
$layouts=@($layouts)
if(!$layouts.Count){throw 'No installation layout selected.'}
if('native' -in $layouts -and !(Test-Path -LiteralPath $native -PathType Container)){throw 'native folder is not present.'}
if(!(Test-Path -LiteralPath (Join-Path $root 'plugins/vise-menu.asi') -PathType Leaf) -and !(Test-Path -LiteralPath (Join-Path $native 'plugins/vise-menu.asi') -PathType Leaf)){Write-Warning 'VISE Menu not detected. Install VISE Menu for the full interface.'}
$payloadPath=Join-Path $PSScriptRoot 'SHA256SUMS.txt'
$historyPath=Join-Path $PSScriptRoot 'KNOWN-RUNVI-HASHES.txt'
if((Get-FileHash -LiteralPath $payloadPath).Hash -ine 'F1F26CCCE75D08AC77DCD59E654C815419FF7260A57ECDBA54E542075FA17ACE' -or (Get-FileHash -LiteralPath $historyPath).Hash -ine 'A69383A084539CD48E96420F5046FBD402D2010FE2B0A39BC4353316FE23E2CD'){throw 'RUNVI manifests do not match this release.'}
$manifest=@{};$known=@{}
foreach($line in Get-Content -LiteralPath $payloadPath){
 if($line -notmatch '^([a-fA-F0-9]{64})  \./((scripts|mods)/[A-Za-z0-9_./-]+)$'){throw 'Invalid payload manifest.'}
 $hash=$Matches[1];$rel=$Matches[2]
 if($rel -match '(^|/)\.\.(/|$)' -or $manifest.ContainsKey($rel)){throw "Invalid or duplicate payload path: $rel"}
 $manifest[$rel]=$hash
}
if($manifest.Count -ne 208){throw 'Incomplete RUNVI payload.'}
foreach($line in Get-Content -LiteralPath $historyPath){
 if($line -notmatch '^([a-fA-F0-9]{64})  \./(.+)$'){throw 'Invalid migration manifest.'}
 $hash=$Matches[1];$rel=$Matches[2]
 if(!$manifest.ContainsKey($rel)){throw 'Migration manifest includes an unknown file.'}
 if(!$known.ContainsKey($rel)){$known[$rel]=@{}}
 $known[$rel][$hash]=$true
}
function Assert-NormalPath([string]$p){
 $cur=$p
 while($cur -and $cur.Length -ge $root.Length){
  $item=Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
  if($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw "Refusing redirected path: $cur"}
  if($cur -ieq $root){break}
  $cur=Split-Path -Parent $cur
 }
}
foreach($rel in $manifest.Keys){
 $src=Join-Path $PSScriptRoot $rel
 if(!(Test-Path -LiteralPath $src -PathType Leaf) -or (Get-FileHash -LiteralPath $src).Hash -ine $manifest[$rel]){throw "Source missing or checksum mismatch: $rel"}
}
$jobs=@()
foreach($l in $layouts){
 $base=if($l){Join-Path $root $l}else{$root}
 Assert-NormalPath $base
 $sd=Join-Path $base 'scripts'
 if(Test-Path -LiteralPath (Join-Path $sd 'parkour.luau') -PathType Leaf){throw 'Conflicting Parkour mod detected. Disable parkour.luau yourself before installing RUNVI. No files changed.'}
 $legacy=@(Get-ChildItem -LiteralPath $sd -File -Filter '*.luau' -ErrorAction SilentlyContinue | Where-Object {$_.Name -ne 'runvi_30.luau' -and $_.Name -match '^(lb_freerunning_|runvi_)([0-9]+([_.-].*)?|calibration|probe)\.luau$'})
 if($legacy.Count){throw ('Other RUNVI scripts are active: '+($legacy.Name -join ', ')+'. Move them out of scripts before installing. No files changed.')}
 foreach($rel in ($manifest.Keys|Sort-Object)){
  $target=Join-Path $base $rel
  Assert-NormalPath $target
  if(Test-Path -LiteralPath $target -PathType Container){throw "Directory blocks file: $target"}
  $exists=Test-Path -LiteralPath $target -PathType Leaf
  $old=if($exists){(Get-FileHash -LiteralPath $target).Hash}else{$null}
  if($exists -and $old -ieq $manifest[$rel]){continue}
  if($exists -and (!$known.ContainsKey($rel) -or !$known[$rel].ContainsKey($old))){throw "Unrecognized existing RUNVI file: $target. Back it up or move it out manually. No files changed."}
  $localRel=if($l){"native/$rel"}else{$rel}
  $jobs += [pscustomobject]@{Rel=$rel;LocalRel=$localRel;Target=$target;Existed=$exists;Before=$old;After=$manifest[$rel]}
 }
}
if(!$jobs.Count){Write-Host 'RUNVI 0.0.1 already installed. All payload files verified.' -ForegroundColor Green;return}
if(!$env:LOCALAPPDATA){throw 'LOCALAPPDATA is unavailable; cannot create a safe backup.'}
$backup=Join-Path $env:LOCALAPPDATA ('RUNVI/Backups/'+(Get-Date -Format 'yyyyMMdd_HHmmss')+'_'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($backup)|Out-Null
foreach($j in $jobs){
 if($j.Existed){
  $dest=Join-Path $backup $j.LocalRel
  [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))|Out-Null
  Copy-Item -LiteralPath $j.Target -Destination $dest
  if((Get-FileHash -LiteralPath $dest).Hash -ine $j.Before){throw "Backup verification failed: $($j.LocalRel)"}
 }
}
[pscustomobject]@{Version='0.0.1';GameRoot=$root;Jobs=$jobs}|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $backup 'install-receipt.json') -Encoding UTF8
Assert-Closed
# Recheck live source/target immediately before writes, no unknown files overwritten.
foreach($j in $jobs){
 Assert-NormalPath $j.Target
 if($j.Existed){if(!(Test-Path -LiteralPath $j.Target -PathType Leaf) -or (Get-FileHash -LiteralPath $j.Target).Hash -ine $j.Before){throw 'Existing file changed during preflight. Nothing installed.'}}
 elseif(Test-Path -LiteralPath $j.Target){throw 'A new file appeared during preflight. Nothing installed.'}
}
$written=@()
try{
 foreach($j in $jobs){
  $written+=$j
  [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($j.Target))|Out-Null
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot $j.Rel) -Destination $j.Target -Force
  if((Get-FileHash -LiteralPath $j.Target).Hash -ine $j.After){throw "Install verification failed: $($j.LocalRel)"}
 }
}catch{
 foreach($j in $written){
  if($j.Existed){Copy-Item -LiteralPath (Join-Path $backup $j.LocalRel) -Destination $j.Target -Force}
  elseif(Test-Path -LiteralPath $j.Target -PathType Leaf){Remove-Item -LiteralPath $j.Target -Force}
 }
 throw
}
Write-Host "RUNVI 0.0.1 installed: $($written.Count) files copied; $($manifest.Count*$layouts.Count) payload files verified." -ForegroundColor Green
Write-Host "Backup and receipt: $backup"
Write-Host 'Home: enable RUNVI. Num8: open menu. Num5: mode. Left Ctrl: running slide. Config, save files and unrelated mods untouched.'
