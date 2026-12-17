# Authorised Intune inventory runbook

## 1. Preparation

Confirm the organisation has an active Intune licence. Obtain approval for a specific tenant and review the signed-in administrator's Intune role, scope tags and visibility. Use an access-controlled storage location outside the repository. Reports include sensitive device names and identifiers. No user email addresses, serial numbers, recovery keys or credentials are requested as report fields.

Use an approved PowerShell 7 installation. Install Microsoft.Graph.Authentication only if needed and permitted. Use a fresh process with no prior Graph context. The script requests delegated read access in the global Microsoft cloud.

| Permission | Collection |
| --- | --- |
| DeviceManagementManagedDevices.Read.All | Managed devices |
| DeviceManagementConfiguration.Read.All | Device configuration and compliance policy inventories |

## 2. Run

```powershell
Install-Module Microsoft.Graph.Authentication -Scope CurrentUser -Repository PSGallery
$tenant = [guid](Read-Host 'Approved Microsoft Entra tenant GUID')
$folder = Read-Host 'Full path to a protected local directory outside Git'
$r = ./IntuneHealth.ps1 -Mode Live -TenantId $tenant -OutputRoot $folder
$r | Format-List
Import-Csv (Join-Path $r.Folder 'Coverage.csv')
Invoke-Item -LiteralPath $r.Report
```

Confirm account and tenant during sign-in. Use normal administrator consent procedures. Do not grant write access to troubleshoot a read failure. The collector checks the tenant ID, uses GET requests, follows Graph paging within the expected service path and disconnects its process session on exit.

## 3. Interpret and validate

- A failed device query stops the run. Failure of a profile or policy query discards that collection, marks it unavailable and reports the gap in Coverage.csv. A header-only file alone cannot establish that there are no policies.
- NO DEVICE DATA is not a clean bill of health. Review scope and licences. A partial inventory can also be caused by role-based visibility even when all requests succeed.
- The device encryption field is the reported isEncrypted Boolean. BitLocker uses Windows deviceHealthAttestationState.bitLockerStatus when it explicitly says On or Off. Missing or unsupported values remain Unknown. Other identified platforms show N/A. No recovery secrets are requested. Confirm findings on the device using approved tools.
- Stale refers to Intune check-in, not the last interactive user sign-in. Confirm ownership, duplicate enrolments and lifecycle records. Do not use this list as an automatic removal queue.
- Compare the report with the admin centre for a known Windows device, mobile device, stale record and an applicable policy. Review differences in capture time, permissions and endpoint scope. Review observed versus expected counts before acceptance.
- In scripts check the Status, High, Review and Unavailable fields explicitly. Findings do not set a failing process exit code. Missing required data or incorrect tenant context throws an error.

## 4. Handling and handover

Keep live output private. Do not commit, email or upload the report without approval. Restrict access and retain only as long as required. Git ignore rules do not protect manual browser uploads. Share synthetic examples in public portfolios. Record issue owner, evidence date and follow-up outcome in the private ticket. Re-run after any separately approved remediation.

## Microsoft references

- [Managed devices](https://learn.microsoft.com/graph/api/intune-devices-manageddevice-list?view=graph-rest-1.0)
- [Managed device properties](https://learn.microsoft.com/graph/api/resources/intune-devices-manageddevice?view=graph-rest-1.0)
- [Device health attestation](https://learn.microsoft.com/graph/api/resources/intune-devices-devicehealthattestationstate?view=graph-rest-1.0)
- [Configuration profiles](https://learn.microsoft.com/graph/api/intune-deviceconfig-deviceconfiguration-list?view=graph-rest-1.0)
- [Compliance policies](https://learn.microsoft.com/graph/api/intune-deviceconfig-devicecompliancepolicy-list?view=graph-rest-1.0)
