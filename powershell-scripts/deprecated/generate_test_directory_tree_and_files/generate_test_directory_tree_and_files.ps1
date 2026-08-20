# Root folder for testing
$Root = "C:\tmp\test1"

# Remove if already exists (optional)
#if (Test-Path $Root) {
#    Remove-Item $Root -Recurse -Force
#}
#New-Item -ItemType Directory -Path $Root | Out-Null

# Age groups in days (modify freely)
$Ages = @(-1, -7, -30, -90, -180, -365, -730)

# Nested directory structure
$DirectoryTree = @(
    "Logs\App1\2022",
    "Logs\App1\2023",
    "Logs\App2\Archive",
    "Data\Images\Raw",
    "Data\Images\Processed",
    "Data\Exports\Monthly",
    "Data\Exports\Yearly",
    "Reports\Daily",
    "Reports\Monthly",
    "Reports\Yearly\2022",
    "Reports\Yearly\2023",
    "Temp\Scratch\A",
    "Temp\Scratch\B"
)

foreach ($RelativePath in $DirectoryTree) {

    $FolderPath = Join-Path $Root $RelativePath
    New-Item -ItemType Directory -Path $FolderPath -Force | Out-Null

    foreach ($Age in $Ages) {

        # File name based on relative path and age
        $File = Join-Path $FolderPath ("file_{0}days.txt" -f (-1 * $Age))

        # Create file
        New-Item -ItemType File -Path $File | Out-Null

        # Calculate timestamp
        $Timestamp = (Get-Date).AddDays($Age)

        # Set timestamps
        $Item = Get-Item $File
        $Item.CreationTime   = $Timestamp
        $Item.LastWriteTime  = $Timestamp
        $Item.LastAccessTime = $Timestamp
    }
}

Write-Host "Nested test directory created at: $Root"
