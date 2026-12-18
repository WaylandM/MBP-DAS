# Copy to a network share without mapping it as a network drive

Use these commands to copy files to a network share without mounting it as a drive letter.

## 1. Authenticate to the share

```bat
net use \\blue.cam.ac.uk\rfs\rfs-MBP-pilot-JZJMM0uysD4\users\mw283 /user:blue\mw283
```

You will be prompted for your password.

## 2. Copy the files

```bat
robocopy C:\tmp\archive \\blue.cam.ac.uk\rfs\rfs-MBP-pilot-JZJMM0uysD4\users\mw283 /E /Z /R:3 /W:5 /LOG:C:\tmp\logs\robocopy.log
```

| Option | Meaning |
| --- | --- |
| `/E` | Copy subdirectories, including empty ones |
| `/Z` | Restartable mode (resumes interrupted copies) |
| `/R:3` | Retry failed copies up to 3 times |
| `/W:5` | Wait 5 seconds between retries |
| `/LOG:<file>` | Write output to a log file (overwrites any existing log) |

> **Note:** The log folder (`C:\tmp\logs`) must already exist.

## 3. Disconnect from the share

```bat
net use \\blue.cam.ac.uk\rfs\rfs-MBP-pilot-JZJMM0uysD4\users\mw283 /delete
```
