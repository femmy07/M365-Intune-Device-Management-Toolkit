#requires -Version 7.2
$mock=@{}
$ErrorActionPreference='Stop'
$tool=Join-Path (Split-Path $PSScriptRoot) 'IntuneHealth.ps1'
$temp=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
function Check($ok,$description) {if (!$ok) {throw "FAILED $description"}; "PASS $description"}
function Fails([scriptblock]$query,$pattern) {
 try { & $query | Out-Null } catch {if ($_.Exception.Message -like $pattern) {return $true};throw}
 return $false
}
$mock.connected=$false
$mock.connects=0
$mock.scenario='normal'
$tenant=[guid]::NewGuid()
# All Graph-facing commands are replaced locally. Never request a real token.
function Import-Module {param($Name) if ($Name -ne 'Microsoft.Graph.Authentication') {throw 'Unexpected module'}}
function Get-MgContext {
 if ($mock.connected) {
  $id=if ($mock.scenario -eq 'wrong') {[guid]::NewGuid()} else {$tenant}
  [pscustomobject]@{TenantId=$id.ToString()}
 }
}
function Connect-MgGraph {
 param($Scopes,$ContextScope)
 if (($Scopes -join ',') -ne 'DeviceManagementManagedDevices.Read.All,DeviceManagementConfiguration.Read.All' -or $ContextScope -ne 'Process') {throw 'Unexpected permission'}
 $mock.connects++
 $mock.connected=$true
}
function Disconnect-MgGraph {$mock.connected=$false}
function Invoke-MgGraphRequest {
 param($Uri,$Method)
 if ($Method -ne 'GET') {throw 'Unexpected verb'}
 if ($Uri -like '*/managedDevices*') {
  if ($mock.scenario -eq 'empty') {return [pscustomobject]@{value=@()}}
  if ($mock.scenario -eq 'denied') {throw 'Denied inventory'}
  if ($Uri -like '*page=2') {
   return [pscustomobject]@{value=@([pscustomobject]@{id='2';deviceName='test2';operatingSystem='Windows';lastSyncDateTime='2099-01-01T00:00:00Z';isEncrypted=$true;complianceState='compliant';managedDeviceOwnerType='company'})}
  }
  $next=switch ($mock.scenario) {
   'loop' {$Uri}
   'external' {'https://example.invalid/page'}
   default {'https://graph.microsoft.com/v1.0/deviceManagement/managedDevices?page=2'}
  }
  return [pscustomobject]@{value=@([pscustomobject]@{id='1';deviceName='=test<script>';operatingSystem='Windows';lastSyncDateTime=[datetimeoffset]::UtcNow.AddDays(-30);complianceState='unknown';managedDeviceOwnerType='company'});'@odata.nextLink'=$next}
 }
 if ($Uri -like '*/deviceConfigurations*' -and $mock.scenario -eq 'partial') {throw 'Unavailable profiles'}
 return [pscustomobject]@{value=@()}
}
function Simulate($scenario) {
 $mock.scenario=$scenario
 & $tool -Mode Live -TenantId $tenant -OutputRoot $temp -WarningAction SilentlyContinue
}
try {
 $d=& $tool -OutputRoot $temp
 $r=& $tool -Mode Recovery -OutputRoot $temp
 $rows=Import-Csv (Join-Path $d.Folder 'Devices.csv')
 Check ($mock.connects -eq 0) 'demo isolation'
 Check ($d.Devices -eq 8 -and $d.Rate -eq '50%' -and $d.High -eq 2 -and $d.Review -eq 3) 'baseline'
 Check ($r.Rate -eq '100%' -and $r.Status -eq 'NO FLAGS' -and $r.Stale -eq 0) 'recovery'
 Check ($d.Folder -ne $r.Folder -and (Test-Path $d.Report)) 'no overwrite'
 Check (@(Get-ChildItem $d.Folder -Filter '*.csv').Count -eq 5) 'five exports'
 Check (($rows | Where-Object Device -eq 'ENG-03').Sync -eq 'Stale') 'compliant stale device'
 Check (($rows | Where-Object Device -eq 'MOB-08').BitLocker -eq 'N/A') 'non-Windows device'
 Check (($rows | Where-Object Device -eq 'LAB-04').Encrypted -eq 'Unknown') 'missing encryption'
 Check ((& $tool -StaleDays 60 -OutputRoot $temp).Stale -eq 1) 'threshold override'
 Check (Fails { & $tool -Mode Live } '*requires*') 'live guard'
 $m=Simulate normal
 $items=Import-Csv (Join-Path $m.Folder 'Devices.csv')
 Check ($m.Devices -eq 2 -and !$mock.connected) 'GET paging and logout'
 Check (($items | Where-Object Id -eq '1').Sync -eq 'Stale') 'threshold boundary'
 Check (($items | Where-Object Id -eq '2').Sync -eq 'Unknown') 'future timestamp'
 Check (($items | Where-Object Id -eq '2').BitLocker -eq 'Unknown') 'encryption does not imply BitLocker'
 Check ((Get-Content $m.Report -Raw).Contains('&lt;script&gt;') -and ($items | Where-Object Id -eq '1').Device.StartsWith("'=")) 'HTML encoding and CSV formula protection'
 $partial=Simulate partial
 Check ($partial.Status -eq 'PARTIAL' -and $partial.Unavailable -eq 'Profiles') 'optional query denial'
 $empty=Simulate empty
 Check ($empty.Rate -eq 'N/A' -and $empty.Status -eq 'NO DEVICE DATA') 'empty inventory'
 Check (Fails {Simulate wrong} '*tenant context*') 'wrong tenant rejected'
 Check (Fails {Simulate denied} '*Denied inventory*') 'device inventory failure'
 Check (Fails {Simulate loop} '*paging*') 'repeated link rejected'
 Check (Fails {Simulate external} '*paging*') 'foreign paging link rejected'
 Check (!$mock.connected) 'logout after error'
} finally {
 if (Test-Path -LiteralPath $temp) {Remove-Item -LiteralPath $temp -Recurse -Force}
}
