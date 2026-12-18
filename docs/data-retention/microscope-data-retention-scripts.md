# Microscope Data Retention Scripts

A phased, reversible data-retention toolkit for the acquisition PCs attached to
shared microscopes. It enforces a policy of the form *"delete a file N days after
it was last modified"* — but instead of deleting straight away, it moves eligible
files into a hidden quarantine area first, keeps a full audit trail, and only
purges them after a second grace period. Nothing is destroyed without a long,
configurable safety margin, and every move can be undone.

> **Read this first:** run in `-Mode Report` against your real drives for a few
> weeks before you let the tool move anything. Reporting changes nothing on disk;
> it just tells you what *would* be quarantined. See
> [Recommended rollout](#recommended-rollout).

---

## Contents

- [The three files](#the-three-files)
- [Concepts](#concepts)
- [Invoke-RetentionSweep.ps1](#invoke-retentionsweepps1)
  - [Modes](#modes)
  - [Parameters](#parameters)
  - [Output object](#output-object)
  - [What lands where](#what-lands-where)
  - [Examples](#examples)
- [New-RetentionTestTree.ps1](#new-retentiontesttreeps1)
- [Invoke-RetentionSweep.Tests.ps1](#invoke-retentionsweeptestsps1)
- [PowerShell 7](#powershell-7)
  - [Why PowerShell 7, not 5.1](#why-powershell-7-not-51)
  - [Which version to standardise on](#which-version-to-standardise-on)
  - [The Windows 10 question](#the-windows-10-question)
- [Recommended rollout](#recommended-rollout)
- [Scheduling](#scheduling)

---

## The three files

| File | Role |
|------|------|
| [`Invoke-RetentionSweep.ps1`](../../powershell-scripts/Invoke-RetentionSweep.ps1) | The engine. Reports, quarantines, restores, and purges. This is the only script you deploy to the instruments. |
| [`New-RetentionTestTree.ps1`](../../powershell-scripts/New-RetentionTestTree.ps1) | A test-fixture generator. Builds a synthetic tree of files with known ages and an `expected.csv` oracle, so you can validate the engine against real disk on a scratch drive. |
| [`Invoke-RetentionSweep.Tests.ps1`](../../powershell-scripts/Invoke-RetentionSweep.Tests.ps1) | An automated Pester test suite for the engine. Run it whenever you change the script. |

---

## Concepts

**Retention is measured from Last Modified.** A file is *eligible* once its
`LastWriteTimeUtc` is at or before `now - RetentionDays`. The boundary is
inclusive: at exactly 30 days a file is eligible. All time arithmetic is done in
UTC so it is unaffected by daylight-saving changes.

**Quarantine is a move, not a delete.** Eligible files are moved into a hidden
quarantine root on the **same volume**, reproducing the original folder hierarchy
underneath it. On one volume this is a metadata-only rename — instant even for a
40 GB image stack — and, importantly, it does **not** change `LastWriteTime`, so
the retention clock keeps running while a file sits in quarantine.

**Purge is separate and later.** Files are only permanently deleted by a distinct
`Purge` run, and only once they have sat in quarantine for `QuarantineDays`. That
grace period is measured from the **manifest timestamp** (when the file was
quarantined), not from `LastWriteTime`. Effective time-to-deletion is therefore
`RetentionDays + QuarantineDays` — 60 days with the defaults.

**Everything is logged.** Every run writes a manifest CSV (one row per file
actioned) and a plain-text log. Restore and purge both work off the manifests, so
the audit trail is also the mechanism — there is no separate database to keep in
sync.

**Manifests and logs live under the quarantine root:**

```
<QuarantineRoot>\
    _manifests\   <RunId>.csv, <RunId>-report.csv, <RunId>-restore.csv, <RunId>-purge.csv
    _logs\        <RunId>.log
    <mirrored original hierarchy of quarantined files>
```

---

## Invoke-RetentionSweep.ps1

```
Invoke-RetentionSweep.ps1 -Path <string> [-Mode <Report|Quarantine|Restore|Purge>]
    [-QuarantineRoot <string>] [-RetentionDays <int>] [-QuarantineDays <int>]
    [-ExcludeDirectory <string[]>] [-ExcludeFile <string[]>]
    [-MaxPercentOfFiles <int>] [-MaxFiles <int>] [-ReferenceTimeUtc <datetime>]
    [-RunId <string>] [-LogDirectory <string>] [-PruneEmptyDirectories] [-Force]
    [-WhatIf] [-Confirm] [-Verbose]
```

### Modes

| Mode | Effect | Reversible? |
|------|--------|-------------|
| `Report` *(default)* | Enumerates eligible files and writes them to a `-report.csv`. **Changes nothing on disk.** | N/A |
| `Quarantine` | Moves eligible files into the quarantine root, mirroring their paths. Writes a manifest. | Yes — via `Restore`. |
| `Restore` | Moves quarantined files back to their original paths using the manifests. Refuses to overwrite a file that has reappeared at the original path. | — |
| `Purge` | Permanently deletes quarantined files older than `QuarantineDays` (by quarantine date). | **No.** This is the only destructive mode. |

### Parameters

| Parameter | Type | Default | Notes |
|-----------|------|---------|-------|
| `-Path` | string | *(required)* | Root of the tree to sweep, e.g. `D:\Images`. Point this at the image directory, not the whole drive. |
| `-Mode` | enum | `Report` | One of `Report`, `Quarantine`, `Restore`, `Purge`. |
| `-QuarantineRoot` | string | `<drive of Path>\.Quarantine` | Where quarantined files go. **Keep this name short** — see [What lands where](#what-lands-where). Must be on the same volume as `-Path` for a fast, atomic move. |
| `-RetentionDays` | int (0–3650) | `30` | A file is eligible once `LastWriteTimeUtc ≤ now − RetentionDays`. Inclusive at the boundary. |
| `-QuarantineDays` | int (0–3650) | `30` | Grace period a file must sit in quarantine before `Purge` will delete it. |
| `-ExcludeDirectory` | string[] | `@()` | Directories never to descend into. Accepts absolute paths (`D:\Images\Calibration`) or bare wildcard name patterns matched against the folder name (`_Templates`, `Calib*`). The quarantine root is always excluded automatically. |
| `-ExcludeFile` | string[] | `@()` | Wildcard patterns matched against file names, e.g. `*.lnk`, `desktop.ini`. |
| `-MaxPercentOfFiles` | int (0–100) | `60` | Safety brake. If eligible files exceed this fraction of all scanned files, the run **aborts before touching anything**. Override with `-Force`. Expect this to trip on the first real run — that is intended. |
| `-MaxFiles` | int | `0` (disabled) | Safety brake on absolute count of eligible files. |
| `-ReferenceTimeUtc` | datetime | `UtcNow` | "Now" for policy purposes. Lets the tests pin the clock, and lets you model *"what would have happened on 1 June?"*. A `Local`/`Unspecified` value is coerced to UTC. |
| `-RunId` | string | auto (`yyyyMMdd-HHmmss-XXXX`) | Identifier used to name the manifest and log. Pass an explicit id to target a specific run for `Restore`. |
| `-LogDirectory` | string | `<QuarantineRoot>\_logs` | Where the run log is written. |
| `-PruneEmptyDirectories` | switch | off | After quarantining, remove now-empty source directories. Off by default because some acquisition software expects its output folders to exist. |
| `-Force` | switch | off | Overrides the `-MaxPercentOfFiles` / `-MaxFiles` safety brakes. |
| `-WhatIf` | switch | — | Standard PowerShell dry-run. Shows what would move without moving it. |
| `-Confirm` | switch | — | Standard PowerShell per-item confirmation. |
| `-Verbose` | switch | — | Emits progress detail to the console in addition to the log. |

**Behaviour of the safety brakes.** On the first run against a drive with years of
history, most files will be older than the retention period, so the eligible
fraction will be high and the run will abort with an explanation and no changes.
Inspect the reported figures; if they are correct, re-run with `-Force`. After
that first sweep, a tripped brake becomes a genuine alarm for a wrong `-Path`, a
bad system clock, or timestamps mangled by a bulk copy.

### Output object

Every run returns a single object summarising what happened. Capture it, log it,
or pipe it to `Format-List`:

| Field | Meaning |
|-------|---------|
| `RunId`, `Mode`, `Path`, `QuarantineRoot` | Echo of the run's identity. |
| `ReferenceUtc`, `CutoffUtc` | The effective "now" and the eligibility cutoff. |
| `FilesScanned`, `BytesScanned` | Everything the sweep looked at. |
| `Eligible`, `EligibleBytes` | How many files matched the policy. |
| `Actioned`, `ActionedBytes` | How many were moved / restored / purged / reported. |
| `Skipped` | Files left in place (e.g. locked by acquisition software). |
| `Errors` | Files that raised an unexpected error (also in the log). |
| `Aborted`, `AbortReason` | Set when a safety brake stopped the run. |
| `ManifestPath`, `LogPath` | Where to find the audit trail for this run. |

### What lands where

The quarantine destination for a file is `QuarantineRoot` joined to the file's
path **relative to `-Path`**. So with `-Path D:\Images` and the default quarantine
root, `D:\Images\UserA\2026-05-01\stack.tif` becomes
`D:\.Quarantine\UserA\2026-05-01\stack.tif`.

Because the relative path is appended to the quarantine root, a **long quarantine
root name eats into the available path budget**. Keep it short (`D:\.Quarantine`,
not `D:\Archived_Microscope_Images_Pending_Deletion`) so that deeply-nested files
don't get pushed past the path-length limit. See [PowerShell 7](#powershell-7).

**Name collisions never overwrite.** If a file with the same relative path is
already in quarantine (for instance, a new acquisition reused a filename that a
previous run had already quarantined), the incoming file is given a `__dup1`,
`__dup2`, … suffix. The original is untouched, and both are tracked independently
in the manifests. Even in the unlikely event the uniqueness check is bypassed,
the underlying move will not overwrite — it raises an error and the file is
skipped.

### Examples

Report only — safe, changes nothing:

```powershell
.\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Report -Verbose
```

Dry-run a quarantine sweep:

```powershell
.\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Quarantine -WhatIf
```

Quarantine for real, excluding calibration data and shortcut files:

```powershell
.\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Quarantine `
    -ExcludeDirectory 'Calibration','_Templates' -ExcludeFile '*.lnk'
```

Undo a specific quarantine run:

```powershell
.\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Restore -RunId 20260723-081500-AB12
```

Purge files that have been in quarantine at least 30 days:

```powershell
.\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Purge -QuarantineDays 30 -WhatIf
# review, then run again without -WhatIf
```

Model a policy against a past date without touching anything:

```powershell
.\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Report `
    -ReferenceTimeUtc ([datetime]'2026-06-01Z') -RetentionDays 45
```

---

## New-RetentionTestTree.ps1

Builds a synthetic directory tree whose files have precisely controlled
`LastWriteTime` values, and writes an `expected.csv` listing the correct verdict
(`Move` / `Stay` / `Stay (excluded)`) for each one under a given retention period.
That CSV is the **oracle**: run a sweep against the generated tree, then compare
the manifest against the oracle to confirm the engine moved exactly the right
files on real disk.

Ages are deliberately clustered around the 30-day boundary (29.99 / exactly 30.00
/ 30.01 days), because that is where off-by-one and timezone bugs hide.

```
New-RetentionTestTree.ps1 -Root <string> [-RetentionDays <int>]
    [-ReferenceTimeUtc <datetime>] [-ExpectationsCsv <string>]
    [-IncludeAwkwardNames] [-IncludeDeepPath]
```

| Parameter | Type | Default | Notes |
|-----------|------|---------|-------|
| `-Root` | string | *(required)* | Where to build the tree. Use a scratch location, e.g. `D:\RetentionTest\Images`. |
| `-RetentionDays` | int | `30` | The policy the oracle is computed against. Match whatever you will pass to the sweep. |
| `-ReferenceTimeUtc` | datetime | `UtcNow` | The "now" the file ages are measured back from. Pass the same value to the sweep for a deterministic comparison. |
| `-ExpectationsCsv` | string | `<parent of Root>\expected.csv` | Where to write the oracle. |
| `-IncludeAwkwardNames` | switch | off | Adds files with brackets, spaces, shell metacharacters, non-ASCII names, and multiple dots. |
| `-IncludeDeepPath` | switch | off | Adds a very deeply-nested file to exercise path-length handling. |

Returns an object with `Root`, `FilesCreated`, `ExpectedToMove`, and
`ExpectationsCsv`.

**Typical use:**

```powershell
$now = [datetime]::UtcNow
.\New-RetentionTestTree.ps1 -Root D:\RetentionTest\Images -ReferenceTimeUtc $now `
    -IncludeAwkwardNames -IncludeDeepPath -Verbose

.\Invoke-RetentionSweep.ps1 -Path D:\RetentionTest\Images `
    -QuarantineRoot D:\RetentionTest\.Q -Mode Quarantine -ReferenceTimeUtc $now -Force

# Compare what moved against D:\RetentionTest\expected.csv
```

> This generator writes and deletes files on disk. Point it at a scratch drive or
> a temporary folder, never at real image data.

---

## Invoke-RetentionSweep.Tests.ps1

An automated [Pester](https://pester.dev) test suite covering the engine:
eligibility boundaries, hierarchy and timestamp preservation, idempotency,
`-WhatIf` inertness, exclusions, awkward filenames, locked files, the safety
brakes, the restore round-trip (including the refuse-to-overwrite conflict), and
purge timing. Each test runs against its own throwaway fixture under `TEMP` and
pins the clock, so results never depend on when you run it.

**Run it:**

```powershell
Invoke-Pester -Path .\Invoke-RetentionSweep.Tests.ps1 -Output Detailed
```

This suite requires **Pester 5 or later**. Windows ships an old Pester 3.4.0
in-box, and if that is what answers the call you will see errors such as
*"parameter name 'Output' is ambiguous"*. Confirm and fix:

```powershell
# What is actually installed / loaded?
Get-Module Pester -ListAvailable | Select-Object Name, Version, Path
(Get-Command Invoke-Pester).Version    # the version that would actually run

# Install a modern Pester for the current user
Install-Module Pester -Scope CurrentUser -Force

# Then, in a FRESH session, import explicitly before running
Import-Module Pester -MinimumVersion 5.0.0
```

Running the suite under PowerShell 7 sidesteps the in-box-Pester-3 collision
entirely, since `pwsh` has no pre-installed Pester 3 to conflict with.

---

## PowerShell 7

### Why PowerShell 7, not 5.1

Windows PowerShell 5.1 is built on .NET Framework, which enforces the classic
260-character `MAX_PATH` limit internally. Deeply-nested microscope image paths
can exceed that, and under 5.1 such files raise `PathTooLongException` and are
logged as errors rather than processed. PowerShell 7 runs on modern .NET, which
removed that internal cap, so it can handle long paths **provided the OS
long-path setting is also enabled** (see below). For that reason, run the sweep
under `pwsh.exe`.

PowerShell 7 installs **side-by-side** with Windows PowerShell 5.1 — it does not
replace it. You get a second executable, `pwsh.exe`, alongside the existing
`powershell.exe`; nothing that currently depends on 5.1 (often true of vendor
acquisition software) is affected.

**Enable OS long-path support** so PowerShell 7 can actually use long paths.
Once, per machine, elevated:

```powershell
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' `
    -Name LongPathsEnabled -Value 1 -Type DWord
# reboot (or start a new process) for it to take effect
```

Verify it:

```powershell
(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' `
    -Name LongPathsEnabled -ErrorAction SilentlyContinue).LongPathsEnabled
```

Note that the 255-character limit on any **single** path segment (one folder or
file name) is an NTFS constraint that long-path support does not lift — only the
total path length is raised.

### Which version to standardise on

*Facts below are current as of August 2026; re-check the lifecycle page before a
new deployment.*

- **Install PowerShell 7.6 (LTS).** It is the current Long-Term-Support line,
  built on .NET 10 (itself LTS), with support through **November 2028**.
- **Do not target 7.4 or 7.5 for a new deployment.** PowerShell 7.4 (the previous
  LTS, on .NET 8) and 7.5 (a Standard-Term release, on .NET 9) both reach end of
  support on **November 10, 2026**. Choosing either now would mean re-deploying
  within roughly a year.

So the answer to *"what is the maximum PowerShell 7 version with long-term
support?"* is the **7.6.x LTS line** (7.6.5 at time of writing). Higher-numbered
previews exist but are not supported for production.

Install the **MSI**, not the Microsoft Store (MSIX) package, on shared
instruments. The Store package installs per-user, runs in a sandbox, and does not
support `Set-ExecutionPolicy -Scope LocalMachine` or PowerShell remoting — all of
which bite when a scheduled task runs under a service account.

```powershell
# On your own machine, via winget (add --installer-type wix for the MSI):
winget install --id Microsoft.PowerShell --source winget --installer-type wix

# On instruments, deploy the downloaded MSI silently:
msiexec.exe /package PowerShell-7.6.x-win-x64.msi /quiet ADD_PATH=1 USE_MU=1 ENABLE_MU=1
```

Verify: `pwsh -NoProfile -Command '$PSVersionTable.PSVersion'`.

PowerShell 7 reads modules from `Documents\PowerShell\Modules`, **not** the 5.1
location `Documents\WindowsPowerShell\Modules`, so install Pester once more from
within `pwsh` (there it just works — no in-box Pester 3 to collide with):

```powershell
Install-Module Pester -Scope CurrentUser -Force
```

### The Windows 10 question

Microscope PCs are frequently still on Windows 10, and the right answer depends on
the **edition**, so check it first:

```powershell
Get-ComputerInfo | Select-Object WindowsProductName, WindowsVersion, OsHardwareAbstractionLayer
# or simply: winver.exe
```

- **Windows 10 Enterprise LTSC or IoT Enterprise LTSC (e.g. 2019 / 21H2 LTSC).**
  These appliance-oriented editions have extended lifecycles, and .NET 10 (hence
  PowerShell 7.6) explicitly supports them. This is common for instrument PCs. If
  you are here, **PowerShell 7.6 LTS is a fully supported configuration** — use
  it.

- **Windows 10 Home / Pro, version 22H2.** This is the final consumer/pro version
  of Windows 10, and it reached **end of support on October 14, 2025**. Because
  .NET support is contingent on a supported OS, no PowerShell version is strictly
  "supported" on it any longer — the OS itself is out of support. PowerShell 7.6
  will very likely still install and run, and it remains the pragmatic best choice
  (newest engine, patched until 2028), but treat it as an unsupported OS
  configuration and **test on one instrument first**. Reverting to 7.4 would not
  help: it is EOL sooner (Nov 2026) and gains you nothing.

The genuinely correct long-term fix for Home/Pro 22H2 instruments is to move the
OS to a supported footing — Windows 11, or a Windows 10 LTSC/IoT edition, or the
Extended Security Updates programme — but that is an infrastructure decision
beyond these scripts. What the scripts need is `pwsh.exe` and long-path support;
both work on all of the above.

**Bottom line:** standardise on the **PowerShell 7.6 LTS** line. It is fully
supported on Windows 10 LTSC/IoT and on Windows 11; on out-of-support Windows 10
Home/Pro 22H2 it will run but sits on an unsupported OS, so validate before you
rely on it.

---

## Recommended rollout

1. **Install PowerShell 7.6 and enable long-path support** on a single canary
   instrument. Confirm `pwsh` runs and the registry value reads `1`.
2. **Validate on scratch disk.** Use `New-RetentionTestTree.ps1` (with
   `-IncludeDeepPath` and `-IncludeAwkwardNames`) and the Pester suite to confirm
   the engine behaves on that machine's real filesystem.
3. **Report for several weeks** on the real image drives (`-Mode Report`). Read
   the CSVs. Check the volume, the age distribution, and whether anything you did
   *not* expect (calibration sets, analysis outputs, someone's thesis figures) is
   in scope. Add `-ExcludeDirectory` / `-ExcludeFile` entries as needed.
4. **Tell the users** before the first quarantine — on a shared instrument,
   "my images vanished" escalates quickly. Point them at the fact that quarantine
   is reversible.
5. **Quarantine on the canary** first (`-Mode Quarantine`), watch for a cycle,
   then roll out to the fleet.
6. **Only enable `Purge` once** you are confident, and keep the manifests.

A green test suite tells you the code does what the tests say; only the reporting
period tells you the *policy* does what you meant. Do both.

## Scheduling

Register the task against **`pwsh.exe`**, not `powershell.exe` (the latter is 5.1
and reintroduces the long-path problem):

```powershell
$action = New-ScheduledTaskAction `
    -Execute "$Env:ProgramFiles\PowerShell\7\pwsh.exe" `
    -Argument '-NoProfile -ExecutionPolicy Bypass -File "C:\Scripts\Invoke-RetentionSweep.ps1" -Path D:\Images -Mode Report'
```

Run `Report` frequently and keep its CSVs; run `Quarantine` on your chosen cadence;
run `Purge` on a slower cadence once the policy is trusted. Because each mode is a
separate invocation, you control exactly how aggressive the schedule is, and the
destructive step is always opt-in.
