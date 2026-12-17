# Microsoft Intune Device Management & Compliance Toolkit

**Barry Akintade · Microsoft 365 and endpoint management · v1.0.0-rc.1**

An offline PowerShell lab and optional read-only Microsoft Graph report for reviewing managed devices. It highlights devices that need attention, separates reported encryption from Windows BitLocker evidence and records which inventories were available.

## Try it on a personal PC

Use PowerShell 7.2 or newer. From the extracted folder, run the commands below. The standalone IntuneHealth.ps1 file includes both datasets. It does not inspect the computer, enrol devices or connect to a tenant in either demo mode.

```powershell
./IntuneHealth.ps1 -OpenReport
./IntuneHealth.ps1 -Mode Recovery -OpenReport
./tests/Test.ps1
```

| Fictional example | Devices | Reported compliant | High priority | Other review | Stale |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Baseline](sample/Demo.html) | 8 | 4 (50%) | 2 | 3 | 2 |
| [Recovery](sample/Recovery.html) | 8 | 8 (100%) | 0 | 0 | 0 |

Open the HTML locally or inspect the [device CSV](sample/Devices.csv). Recovery is a separate fictional dataset. No action is taken on endpoints. The test script runs synthetic and mocked scenarios without any tenant credentials.

## What to investigate first

1. OPS-02 reports noncompliance, encryption No and BitLocker Off. Verify the endpoint and relevant policy details with the assigned administrator.
2. MOB-08 has no reported encryption and has been silent for 72 days. Confirm the owner and enrolment lifecycle before deciding how to respond.
3. ENG-03 still reports compliant after 48 days without a successful check-in. Check the record's freshness before relying on it.
4. LAB-04 has incomplete evidence. Missing readings are not counted as confirmed encryption failures.
5. MOB-06 is within a grace period. Confirm the affected setting and deadline.

## Design

```mermaid
flowchart TD
 A["PowerShell"] --> B{"Mode"}
 B -->|Demo or Recovery| C["Synthetic inventory"]
 B -->|Live| D["Delegated Graph sign-in"]
 D --> E["Check tenant and read device pages"]
 E --> F["Read profiles and policies"]
 F --> G["Record coverage gaps"]
 C --> H["Classify device records"]
 G --> H
 H --> I["HTML dashboard and five CSV files"]
```

Each run creates a separate folder. Days means full days since last successful Intune sync. The default stale threshold is 30 days, inclusive. Override with -StaleDays 60 to compare results. A missing, invalid or future timestamp is Unknown.

High means noncompliant, explicitly unencrypted or BitLocker Off. Review means another check requires attention. Clear means no implemented flag. High takes precedence and the action column preserves all applicable prompts. Stale overlaps priority categories. The compliant percentage uses all returned device records, including unknown states. It is not a distinct user count or a measure of overall security.

## Live inventory

Read the [operations guide](docs/OPERATIONS.md) before using -Mode Live. Use a work account with approved access to an Intune tenant. No credentials are required for the demonstrations.

| Output | Contents |
| --- | --- |
| Dashboard.html | Offline HTML report with counts, device actions and inventories |
| Devices.csv | Device ID, name, OS, version, ownership, compliance, encryption, BitLocker, last sync, age and priority |
| Coverage.csv | Query outcome for each collection |
| Summary.csv | Device counts grouped by platform, ownership, compliance, encryption, BitLocker, sync and priority |
| Profiles.csv | Configuration profile names, IDs and modification timestamps |
| Policies.csv | Compliance policy names, IDs and modification timestamps |

Version 1 uses the global Graph v1.0 deviceConfigurations and deviceCompliancePolicies collections. It does not enumerate every Settings Catalog or endpoint security policy, evaluate assignments, retrieve recovery keys or establish effective settings. The lab never retires, wipes or changes a device.

## Validation

See [release notes](docs/RELEASE.md). GitHub Actions is configured for Windows and Ubuntu. Mocked tests are separate from validation against a real tenant.
