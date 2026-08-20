# Get all timestamps
Get-Item "C:\path\to\file.txt" | 
    Select-Object Name, CreationTime, LastWriteTime, LastAccessTime

# Store timestamps in variables
$file = Get-Item "C:\path\to\file.txt"

$created = $file.CreationTime
$modified = $file.LastWriteTime
$accessed = $file.LastAccessTime

$created
$modified
$accessed

# Display in a custom format
(Get-Item "C:\path\to\file.txt").LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")

# Read all files in a folder with timestamps
Get-ChildItem "C:\path\to\folder" | 
    Select-Object Name, CreationTime, LastWriteTime, LastAccessTime


# Change the last modified timestamp
(Get-Item "C:\path\to\file.txt").LastWriteTime = "2025-01-01 12:00:00"

# Change the created timestamp
(Get-Item "C:\path\to\file.txt").CreationTime = "2025-01-01 12:00:00"

# Change the last accessed timestamp
(Get-Item "C:\path\to\file.txt").LastAccessTime = "2025-01-01 12:00:00"

# Set all three at once
$file = Get-Item "C:\path\to\file.txt"
$newDate = Get-Date "2025-01-01 12:00:00"

$file.CreationTime    = $newDate
$file.LastWriteTime   = $newDate
$file.LastAccessTime  = $newDate


