# Test disk speed on Windows with WinSAT

WinSAT (Windows System Assessment Tool) is built into Windows and can measure how
fast a drive reads and writes data.

> **Note:** Run these commands in a Command Prompt or PowerShell window opened
> **as administrator**. WinSAT tests local drives only, not mapped network drives.

## Quick start

Run the standard set of tests on a drive (replace `D` with your drive letter):

```bat
winsat disk -drive D
```

## Individual tests

| Test | Command |
| --- | --- |
| Sequential read | `winsat disk -seq -read` |
| Sequential write | `winsat disk -seq -write` |
| Random read | `winsat disk -ran -read` |
| Random write | `winsat disk -ran -write` |

- **Sequential** tests read or write large files in order, like copying a video
  or a backup archive.
- **Random** tests read or write small pieces scattered across the drive, like
  opening many small files.

Without `-drive`, the tests run on the Windows drive (usually `C:`).

## Test a specific drive

Add `-drive` followed by the drive letter, without a colon:

```bat
winsat disk -seq -read -drive D
winsat disk -seq -write -drive D
winsat disk -ran -read -drive D
winsat disk -ran -write -drive D
```

## Reading the results

Look for the lines ending in **MB/s**. Higher numbers mean a faster drive.

Close other programs before testing, as anything else using the drive will lower
the results. Run each test two or three times to get a fair figure.
