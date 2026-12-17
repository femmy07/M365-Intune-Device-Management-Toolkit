#requires -Version 7.2
<#
.SYNOPSIS
Offline Intune portfolio lab or a read-only report for an authorised tenant.
.EXAMPLE
./IntuneHealth.ps1 -OpenReport
.EXAMPLE
./IntuneHealth.ps1 -Mode Recovery -OpenReport
.EXAMPLE
./IntuneHealth.ps1 -Mode Live -TenantId $tenant -OutputRoot $privateFolder
#>
[CmdletBinding()]
param(
 [ValidateSet('Demo','Recovery','Live')][string]$Mode='Demo',
 [guid]$TenantId,
 [ValidateRange(1,3650)][int]$StaleDays=30,
 [string]$OutputRoot,
 [switch]$OpenReport
)
$ErrorActionPreference='Stop'
$live=$Mode -eq 'Live'
if (!$live -and $PSBoundParameters.ContainsKey('TenantId')) {throw 'Use -Mode Live with a tenant ID.'}
if ($live -and (!$TenantId -or $TenantId -eq [guid]::Empty -or [string]::IsNullOrWhiteSpace($OutputRoot))) {
 throw 'Live mode requires -TenantId and a private -OutputRoot outside the project.'
}
if (!$OutputRoot) {$OutputRoot=Join-Path $PSScriptRoot 'reports'}
$routes=[ordered]@{
 Devices='managedDevices?$select=id,deviceName,operatingSystem,osVersion,managedDeviceOwnerType,complianceState,lastSyncDateTime,isEncrypted,deviceHealthAttestationState'
 Profiles='deviceConfigurations?$select=id,displayName,lastModifiedDateTime'
 Policies='deviceCompliancePolicies?$select=id,displayName,lastModifiedDateTime'
}
function Read-Collection([string]$route) {
 $base='https://graph.microsoft.com/v1.0/deviceManagement/'
 $uri=$base+$route
 $seen=[Collections.Generic.HashSet[string]]::new()
 $records=@{}
 while ($uri) {
  if (!$uri.StartsWith($base,[StringComparison]::Ordinal) -or !$seen.Add($uri)) {throw 'Unexpected or repeated paging URL'}
  $page=Invoke-MgGraphRequest -Uri $uri -Method GET -OutputType PSObject -ErrorAction Stop
  if ($null -eq $page.value -or $page.value -isnot [array]) {throw 'Expected a collection'}
  foreach ($item in $page.value) {
   if (!$item.id -or $records.ContainsKey($item.id)) {throw 'Missing or duplicate record ID'}
   $records[$item.id]=$true
   $item
  }
  $uri=$page.'@odata.nextLink'
 }
}
function New-Fixture([bool]$recovery) {
 $clock=[datetimeoffset]::UtcNow
 $spec=@(
  'FIN-01,Windows,11,company,compliant,1,Yes,On'
  'OPS-02,Windows,11,company,noncompliant,4,No,Off'
  'ENG-03,Windows,11,company,compliant,48,Yes,On'
  'LAB-04,Windows,10,company,unknown,?,Unknown,Unknown'
  'TAB-05,iOS,18,company,compliant,2,Yes,NA'
  'MOB-06,Android,15,personal,inGracePeriod,7,Yes,NA'
  'DES-07,macOS,15,company,compliant,3,Yes,NA'
  'MOB-08,Android,14,personal,noncompliant,72,No,NA'
 )
 $i=0
 foreach ($line in $spec) {
  $i++
  $name,$os,$ver,$owner,$state,$days,$enc,$bit=$line.Split(',')
  if ($recovery) {
   $state='compliant';$days='1';$enc='Yes'
   if ($os -eq 'Windows') {$bit='On'}
  }
  $sync=if ($days -ne '?') {$clock.AddDays(-[int]$days).ToString('o')}
  $flag=if ($enc -ne 'Unknown') {$enc -eq 'Yes'}
  [pscustomobject]@{id="lab-$i";deviceName=$name;operatingSystem=$os;osVersion=$ver;managedDeviceOwnerType=$owner;complianceState=$state;lastSyncDateTime=$sync;isEncrypted=$flag;deviceHealthAttestationState=@{bitLockerStatus=$bit}}
 }
}
$data=@{}; $failed=@()
if ($live) {
 Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
 if (Get-MgContext) {throw 'Start a fresh PowerShell process without an existing Graph context.'}
 try {
  Connect-MgGraph -TenantId $TenantId.ToString() -Scopes 'DeviceManagementManagedDevices.Read.All','DeviceManagementConfiguration.Read.All' -ContextScope Process -NoWelcome -ErrorAction Stop
  if ((Get-MgContext).TenantId -ne $TenantId.ToString()) {throw 'Unexpected tenant context'}
  foreach ($key in $routes.Keys) {
   try {$data[$key]=@(Read-Collection $routes[$key])}
   catch {
    if ($key -eq 'Devices') {throw}
    $failed+=$key
    $data[$key]=@()
    Write-Warning "$key unavailable. Verify Intune role, consent and connectivity."
   }
  }
 } finally {if (Get-MgContext) {Disconnect-MgGraph | Out-Null}}
} else {
 $data.Devices=@(New-Fixture ($Mode -eq 'Recovery'))
 $data.Profiles=@(
  @{id='p1';displayName='Windows device restrictions';lastModifiedDateTime='2026-01-12T09:00:00Z'}
  @{id='p2';displayName='Mobile Wi-Fi';lastModifiedDateTime='2026-02-18T12:00:00Z'}
 )
 $data.Policies=@(
  @{id='c1';displayName='Corporate Windows baseline';lastModifiedDateTime='2026-01-18T07:00:00Z'}
  @{id='c2';displayName='Mobile access baseline';lastModifiedDateTime='2026-02-01T08:00:00Z'}
 )
}
$asof=[datetimeoffset]::UtcNow
function Format-Reading($x) {
 if ([string]::IsNullOrWhiteSpace([string]$x)) {return 'Unknown'}
 [string]$x
}
function Read-Sync($raw) {
 if ($null -eq $raw) {return $null}
 if ($raw -is [datetimeoffset]) {$t=$raw}
 elseif ($raw -is [datetime]) {$t=[datetimeoffset]$raw}
 else {
  $t=[datetimeoffset]::MinValue
  if (![datetimeoffset]::TryParse([string]$raw,[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal,[ref]$t)) {return $null}
 }
 if ($t.Year -lt 2000 -or $t -gt $asof) {return $null}
 $t.ToUniversalTime()
}
$devices=@(foreach ($d in $data.Devices) {
 $notes=@()
 $state=Format-Reading $d.complianceState
 $os=Format-Reading $d.operatingSystem
 $owner=Format-Reading $d.managedDeviceOwnerType
 $encrypted=if ($d.isEncrypted -isnot [bool]) {'Unknown'} elseif ($d.isEncrypted) {'Yes'} else {'No'}
 $bit=if ($os -like 'Windows*') {
  $raw=$d.deviceHealthAttestationState.bitLockerStatus
  if ($raw -in 'On','Off') {[string]$raw} else {'Unknown'}
 } elseif ($os -eq 'Unknown') {'Unknown'} else {'N/A'}
 $t=Read-Sync $d.lastSyncDateTime
 $age=if ($null -eq $t) {'Unknown'} else {[math]::Floor(($asof-$t).TotalDays)}
 $sync=if ($null -eq $t) {'Unknown'} elseif ($age -ge $StaleDays) {'Stale'} else {'Recent'}
 if ($state -ne 'compliant') {$notes+='Review compliance details'}
 if ($sync -eq 'Stale') {$notes+='Confirm device use and check-in'}
 if ($sync -eq 'Unknown') {$notes+='Verify last sync'}
 if ($encrypted -ne 'Yes') {$notes+='Check encryption evidence'}
 if ($bit -in 'Off','Unknown') {$notes+='Verify BitLocker on endpoint'}
 if ($owner -notin 'personal','company') {$notes+='Verify ownership'}
 $priority=if ($state -eq 'noncompliant' -or $encrypted -eq 'No' -or $bit -eq 'Off') {'High'} elseif ($notes.Count) {'Review'} else {'Clear'}
 [pscustomobject]@{Device=Format-Reading $d.deviceName;OS=$os;Version=Format-Reading $d.osVersion;Owner=$owner;Compliance=$state;Encrypted=$encrypted;BitLocker=$bit;Sync=$sync;Days=$age;Priority=$priority;Action=$notes -join ' / ';LastSyncUTC=if ($t) {$t.ToString('u')} else {'Unknown'};Id=$d.id}
})
$devices=@($devices | Sort-Object @{Expression={switch ($_.Priority) {'High' {0} 'Review' {1} default {2}}}},Device)
function Get-Inventory($items) {
 foreach ($item in $items) {
  [pscustomobject]@{Name=Format-Reading $item.displayName;Modified=Format-Reading $item.lastModifiedDateTime;Id=$item.id}
 }
}
$coverage=@(foreach ($key in $routes.Keys) {
 $bad=$key -in $failed
 [pscustomobject]@{Collection=$key;Status=if ($bad) {'Unavailable'} else {'Loaded'};Rows=if ($bad) {'Unknown'} else {$data[$key].Count}}
})
$summary=@(foreach ($field in 'OS','Owner','Compliance','Encrypted','BitLocker','Sync','Priority') {
 foreach ($group in ($devices | Group-Object -Property $field)) {
  [pscustomobject]@{Category=$field;Value=$group.Name;Devices=$group.Count}
 }
})
$total=$devices.Count
$compliant=@($devices | Where-Object Compliance -eq compliant).Count
$high=@($devices | Where-Object Priority -eq High).Count
$review=@($devices | Where-Object Priority -eq Review).Count
$stale=@($devices | Where-Object Sync -eq Stale).Count
$rate=if ($total) {"$([math]::Round(100*$compliant/$total,1))%"} else {'N/A'}
$status=if (!$total) {'NO DEVICE DATA'} elseif ($failed.Count) {'PARTIAL'} elseif ($high+$review) {'REVIEW'} else {'NO FLAGS'}
$label=if ($live) {"LIVE / $TenantId"} else {"OFFLINE / $Mode / SYNTHETIC DATA"}
$dir=Join-Path $OutputRoot ($Mode+'-'+$asof.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$dir=(Resolve-Path -LiteralPath $dir).Path
function Encode-Text($v) {[Net.WebUtility]::HtmlEncode([string]$v)}
function Write-Table($title,$rows,$columns,$show) {
 $path=Join-Path $dir "$title.csv"
 if ($rows.Count) {
  $rows | ForEach-Object {
   $line=[ordered]@{}
   foreach ($col in $columns) {
    $v=[string]$_.$col
    if ($v -match '^[\s\p{C}]*[=+@-]') {$v="'$v"}
    $line[$col]=$v
   }
   [pscustomobject]$line
  } | Export-Csv -LiteralPath $path -Encoding utf8BOM
 } else {($columns -join ',') | Set-Content -LiteralPath $path -Encoding utf8BOM}
 "<h2>$title</h2>"
 if ($title -in $failed) {'<p>Unavailable. Check permissions and connectivity.</p>'; return}
 if (!$rows.Count) {'<p>No records returned.</p>';return}
 if (!$show) {$show=$columns}
 '<div class="scroll"><table><thead><tr>'
 foreach ($c in $show) {"<th>$c</th>"}
 '</tr></thead><tbody>'
 foreach ($row in $rows) {
  '<tr>'
  foreach ($c in $show) {
   $css=if ($c -eq 'Priority') {$row.Priority} else {''}
   "<td class='$css'>$(Encode-Text $row.$c)</td>"
  }
  '</tr>'
 }
 '</tbody></table></div>'
}
$report=Join-Path $dir 'Dashboard.html'
& {
@"
<!doctype html><html lang="en-GB"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Intune | Device compliance</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#eef3f8;color:#16324a;font:15px/1.5 system-ui,sans-serif}
main{max-width:1450px;margin:auto;padding:3%}header{background:#102d49;border-radius:14px;padding:26px 30px;color:white;border-top:5px solid #22d1b6}
header b{color:#8df7e4;letter-spacing:1.4px;font-size:12px}h1{margin:6px 0;font-size:clamp(21px,3vw,36px)}header p{margin:0;color:#d3e4ef}
section{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin:20px 0}
article{background:white;padding:16px;border-radius:9px;border-bottom:3px solid currentColor}strong{display:block;font-size:30px;line-height:1.4}
.High{color:#ac1d38;font-weight:700}.Review{color:#984d07;font-weight:700}.Clear{color:#006754;font-weight:700}
.scroll{overflow:auto;border-radius:10px}table{width:100%;border-collapse:collapse;background:white;font-size:14px}th{background:#14566a;color:white;text-align:left}
td,th{padding:11px;vertical-align:top;border-bottom:1px solid #dce6ee;white-space:nowrap}td:last-child{white-space:normal;min-width:90px;overflow-wrap:anywhere}
tr:nth-child(even){background:#f7fafc}h2{margin:26px 0 10px;font-size:20px}footer{margin-top:22px;color:#39556c}
@media print{@page{size:landscape}main{padding:0}header,header b,header p,th{background:white;color:black}table{font-size:9px}td,th{padding:4px;white-space:normal}tr{break-inside:avoid}.scroll{overflow:visible}article{padding:3px}section{display:flex;justify-content:space-between}}
</style></head><body><main>
<header><b>$label &nbsp; / &nbsp; $status</b><h1>Microsoft Intune device compliance</h1><p>$($asof.ToString('u')) &middot; Stale threshold: $StaleDays full days since successful sync</p></header>
<section><article>Managed records<strong>$total</strong></article><article class="Clear">Compliant<strong>$rate</strong>$compliant of $total</article><article class="High">High priority<strong>$high</strong></article><article class="Review">Other review<strong>$review</strong></article><article>Stale<strong>$stale</strong></article></section>
<p>Compliance uses all returned device records. Stale records can overlap either priority. Encryption and Windows BitLocker attestation are separate signals.</p>
"@
 if (!$live) {'<p><b>Simulation only.</b> No tenant or local device was inspected.</p>'}
 if ($failed.Count) {'<p><b>Incomplete inventory.</b> See coverage for unavailable collections.</p>'}
 Write-Table Devices $devices @('Device','OS','Version','Owner','Compliance','Encrypted','BitLocker','Sync','Days','Priority','Action','LastSyncUTC','Id') @('Device','OS','Version','Owner','Compliance','Encrypted','BitLocker','Sync','Days','Priority','Action')
 Write-Table Coverage $coverage @('Collection','Status','Rows')
 '<p>Profiles cover the deviceConfigurations collection. Policies cover deviceCompliancePolicies. These lists do not establish assignments or effective settings.</p>'
 Write-Table Profiles @(Get-Inventory $data.Profiles) @('Name','Modified','Id')
 Write-Table Policies @(Get-Inventory $data.Policies) @('Name','Modified','Id')
 Write-Table Summary $summary @('Category','Value','Devices')
 '<footer>Read-only review. Unknown means insufficient evidence. Verify device ownership, sync history and policy details before taking action.</footer></main></body></html>'
} | Set-Content -LiteralPath $report -Encoding utf8
[pscustomobject]@{Mode=$Mode;Status=$status;Devices=$total;Compliant=$compliant;Rate=$rate;High=$high;Review=$review;Stale=$stale;Unavailable=$failed -join ', ';Report=$report;Folder=$dir}
if ($OpenReport) {Invoke-Item -LiteralPath $report}
