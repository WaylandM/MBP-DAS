# PowerShell script that moves files older than 6 months from a source folder to a destination folder while preserving the directory structure.
# It recreates the same subfolder structure in the destination before moving each file.

# Recursively scans all files in the source folder
# Filters files with LastWriteTime older than 6 months
# Recreates the same folder structure in the destination
# Moves the files
# Overwrites files in destination if they already exist (-Force)


# Set source and destination paths
$SourcePath      = "C:\SourceFolder"
$DestinationPath = "D:\ArchiveFolder"

# Calculate the cutoff date (6 months ago)
$CutoffDate = (Get-Date).AddMonths(-6)

# Get all files older than 6 months
Get-ChildItem -Path $SourcePath -Recurse -File | 
Where-Object { $_.LastWriteTime -lt $CutoffDate } | 
ForEach-Object {

    # Get relative path
    $RelativePath = $_.FullName.Substring($SourcePath.Length)

    # Build destination full path
    $DestinationFile = Join-Path $DestinationPath $RelativePath

    # Ensure destination directory exists
    $DestinationDir = Split-Path $DestinationFile -Parent
    if (!(Test-Path $DestinationDir)) {
        New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
    }

    # Move file
    Move-Item $_.FullName -Destination $DestinationFile -Force
}

Write-Host "Files older than 6 months have been moved successfully."
