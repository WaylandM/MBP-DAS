# Step-by-step explanation of the powershell script MoveOldFiles_alternative.ps1

---

## 1️⃣ Define Source and Destination

```powershell
$SourcePath      = "C:\SourceFolder"
$DestinationPath = "D:\ArchiveFolder"
```

* These are variables.
* `$SourcePath` → where files currently exist.
* `$DestinationPath` → where old files will be moved.

You can change these paths to whatever folders you need.

---

## 2️⃣ Calculate the Cutoff Date (6 Months Ago)

```powershell
$CutoffDate = (Get-Date).AddMonths(-6)
```

* `Get-Date` → gets today’s date/time.
* `.AddMonths(-6)` → subtracts 6 months.
* Result: `$CutoffDate` now holds the date that represents “6 months ago.”

Example:
If today is **Feb 12, 2026**, cutoff becomes **Aug 12, 2025**.

---

## 3️⃣ Get All Files Recursively

```powershell
Get-ChildItem -Path $SourcePath -Recurse -File
```

* `Get-ChildItem` → lists files/folders.
* `-Path $SourcePath` → start at source.
* `-Recurse` → include all subfolders.
* `-File` → only files (not directories).

At this point, it retrieves **all files under the source folder**.

---

## 4️⃣ Filter Only Files Older Than 6 Months

```powershell
Where-Object { $_.LastWriteTime -lt $CutoffDate }
```

* `Where-Object` filters results.
* `$_` represents the current file being processed.
* `.LastWriteTime` → the file’s last modified date.
* `-lt` means “less than.”
* So this keeps only files whose last write time is earlier than the cutoff date.

👉 Only files older than 6 months continue forward.

---

## 5️⃣ Process Each File

```powershell
ForEach-Object {
```

For every file that passed the filter, the script runs the code inside `{ }`.

---

## 6️⃣ Build the Relative Path

```powershell
$RelativePath = $_.FullName.Substring($SourcePath.Length)
```

* `$_ .FullName` → full file path
  Example:

  ```
  C:\SourceFolder\DeptA\Reports\file1.txt
  ```
* `Substring($SourcePath.Length)` removes the source base path.

Result:

```
\DeptA\Reports\file1.txt
```

This is important because it preserves folder structure.

---

## 7️⃣ Build Destination File Path

```powershell
$DestinationFile = Join-Path $DestinationPath $RelativePath
```

Combines:

```
D:\ArchiveFolder
```

with:

```
\DeptA\Reports\file1.txt
```

Result:

```
D:\ArchiveFolder\DeptA\Reports\file1.txt
```

Now we know exactly where the file should go.

---

## 8️⃣ Ensure Destination Folder Exists

```powershell
$DestinationDir = Split-Path $DestinationFile -Parent
```

Gets just the folder path:

```
D:\ArchiveFolder\DeptA\Reports
```

Then:

```powershell
if (!(Test-Path $DestinationDir)) {
    New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
}
```

* `Test-Path` → checks if folder exists.
* If it doesn’t exist:

  * `New-Item -ItemType Directory` → creates it.
  * `-Force` → creates intermediate folders if needed.
  * `Out-Null` → suppresses output.

This ensures the structure is recreated before moving the file.

---

## 9️⃣ Move the File

```powershell
Move-Item $_.FullName -Destination $DestinationFile -Force
```

* Moves file from original location to new one.
* `-Force` → overwrite if file already exists in destination.

---

## 🔟 Completion Message

```powershell
Write-Host "Files older than 6 months have been moved successfully."
```

Displays a confirmation message.

---

# 🔎 Overall Flow Summary

1. Define source/destination.
2. Calculate date 6 months ago.
3. Get all files recursively.
4. Filter files older than cutoff.
5. Recreate directory structure in destination.
6. Move files.

---

# ⚠ Important Notes

* Uses **LastWriteTime**, not CreationTime.
* Overwrites duplicate files in destination.
* Does not delete empty folders in source.
* Works in Windows PowerShell 5.1 and PowerShell 7+.

---

If you'd like, I can now:

* Draw a visual diagram of the path transformation
* Improve the script (more robust relative path method)
* Convert it to a scheduled-task-ready production version
* Or explain how to add logging

Just tell me which direction you want to go.
