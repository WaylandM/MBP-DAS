# Microscopy Bioscience Platform – Direct-Attached Storage

Documentation and scripts for managing the Direct-Attached Storage (DAS) devices
used by the Microscopy Bioscience Platform (MBP).

## Contents

- [Direct-attached storage (DAS)](#direct-attached-storage-das)
- [Research File Share (RFS)](#research-file-share-rfs)
- [Data retention](#data-retention)
- [Repository layout](#repository-layout)

## Direct-attached storage (DAS)

How to set up the DAS on Windows, and test it.

| Guide | What it covers |
| --- | --- |
| [Change a drive letter on Windows](docs/das/change-drive-letter.md) | Giving a DAS or USB drive a new drive letter in Disk Management |
| [Stop Windows turning off USB drives](docs/das/prevent-usb-shutdown.md) | Power settings that stop external drives disconnecting during long copies |
| [Test disk speed on Windows with WinSAT](docs/das/disk-speed-test.md) | Measuring read and write speeds with WinSAT |

### Notes on specific systems

| System | Location | Notes |
| --- | --- | --- |
| Elyra | Room 18 | [elyra-das.md](docs/das/notes_on_specific_systems/elyra-das.md) |
| Lattice Light Sheet | Room 23 | [lattice-light-sheet-das.md](docs/das/notes_on_specific_systems/lattice-light-sheet-das.md) |

## Research File Share (RFS)

Moving data from a DAS to the MBP pilot share on the University's Research File Share.

| Guide | What it covers |
| --- | --- |
| [Map the RFS share as a Windows network drive](docs/rfs/map-rfs-network-drive.md) | Adding the share to File Explorer as a drive letter |
| [Copy to a network share without mapping it](docs/rfs/copy-to-network-share.md) | Copying files to the share from the command line with `net use` and `robocopy` |

## Data retention

PowerShell scripts that clear old data from microscope acquisition PCs safely.
Files past the retention period are moved to a quarantine folder first, and only
deleted after a second grace period. Every move can be undone.

| Guide | What it covers |
| --- | --- |
| [Microscope data retention scripts](docs/data-retention/microscope-data-retention-scripts.md) | How the scripts work, all their options, PowerShell 7 setup, testing, rollout and scheduling |

> **Before using the scripts:** read the
> [recommended rollout](docs/data-retention/microscope-data-retention-scripts.md#recommended-rollout)
> and run in `Report` mode for a few weeks before letting them move any files.

## Repository layout

```text
.
├── README.md
├── docs/
│   ├── das/
│   │   ├── change-drive-letter.md
│   │   ├── disk-speed-test.md
│   │   ├── prevent-usb-shutdown.md
│   │   └── notes_on_specific_systems/
│   │       ├── elyra-das.md
│   │       └── lattice-light-sheet-das.md
│   ├── data-retention/
│   │   └── microscope-data-retention-scripts.md
│   └── rfs/
│       ├── copy-to-network-share.md
│       └── map-rfs-network-drive.md
└── powershell-scripts/
    ├── Invoke-RetentionSweep.ps1
    ├── Invoke-RetentionSweep.Tests.ps1
    └── New-RetentionTestTree.ps1
```

| Script | Purpose |
| --- | --- |
| [`Invoke-RetentionSweep.ps1`](powershell-scripts/Invoke-RetentionSweep.ps1) | The retention engine: reports, quarantines, restores and purges files |
| [`New-RetentionTestTree.ps1`](powershell-scripts/New-RetentionTestTree.ps1) | Builds a test folder of files with known ages, for checking the engine |
| [`Invoke-RetentionSweep.Tests.ps1`](powershell-scripts/Invoke-RetentionSweep.Tests.ps1) | Automated Pester tests for the engine |
