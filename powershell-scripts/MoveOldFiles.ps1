# PowerShell Script to Move Files Older Than 6 Months
# Author: Generated Script
# Description: Moves files older than 6 months from source to destination directory

param(
    [Parameter(Mandatory=$true)]
    [string]$SourcePath,
    
    [Parameter(Mandatory=$true)]
    [string]$DestinationPath,
    
    [Parameter(Mandatory=$false)]
    [string]$FileFilter = "*.*",
    
    [Parameter(Mandatory=$false)]
    [switch]$IncludeSubdirectories,
    
    [Parameter(Mandatory=$false)]
    [switch]$WhatIf
)

# Set up logging
$LogPath = ".\MoveOldFiles_Log_$(Get-Date -Format 'yyyyMMdd_HHmmss').txt"

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $TimeStamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $LogEntry = "[$TimeStamp] [$Level] $Message"
    Write-Output $LogEntry
    Add-Content -Path $LogPath -Value $LogEntry
}

# Calculate the cutoff date (6 months ago)
$CutoffDate = (Get-Date).AddMonths(-6)

Write-Log "Script started with parameters:"
Write-Log "  Source Path: $SourcePath"
Write-Log "  Destination Path: $DestinationPath"
Write-Log "  File Filter: $FileFilter"
Write-Log "  Include Subdirectories: $IncludeSubdirectories"
Write-Log "  What-If Mode: $WhatIf"
Write-Log "  Cutoff Date: $CutoffDate"

# Validate source path
if (-not (Test-Path $SourcePath)) {
    Write-Log "ERROR: Source path '$SourcePath' does not exist." "ERROR"
    exit 1
}

# Create destination directory if it doesn't exist
if (-not (Test-Path $DestinationPath)) {
    try {
        if (-not $WhatIf) {
            New-Item -ItemType Directory -Path $DestinationPath -Force | Out-Null
            Write-Log "Created destination directory: $DestinationPath"
        } else {
            Write-Log "WHATIF: Would create destination directory: $DestinationPath"
        }
    }
    catch {
        Write-Log "ERROR: Failed to create destination directory '$DestinationPath': $($_.Exception.Message)" "ERROR"
        exit 1
    }
}

# Get files based on parameters
$GetChildItemParams = @{
    Path = $SourcePath
    Filter = $FileFilter
    File = $true
}

if ($IncludeSubdirectories) {
    $GetChildItemParams.Recurse = $true
}

try {
    $FilesToMove = Get-ChildItem @GetChildItemParams | Where-Object { $_.LastWriteTime -lt $CutoffDate }
    
    Write-Log "Found $($FilesToMove.Count) files older than $CutoffDate"
    
    $MovedCount = 0
    $ErrorCount = 0
    
    foreach ($File in $FilesToMove) {
        try {
            # Calculate relative path to maintain directory structure
            $RelativePath = $File.FullName.Substring($SourcePath.Length).TrimStart('\', '/')
            $DestinationFile = Join-Path $DestinationPath $RelativePath
            $DestinationDir = Split-Path $DestinationFile -Parent
            
            # Create destination subdirectory if needed
            if (-not (Test-Path $DestinationDir)) {
                if (-not $WhatIf) {
                    New-Item -ItemType Directory -Path $DestinationDir -Force | Out-Null
                } else {
                    Write-Log "WHATIF: Would create directory: $DestinationDir"
                }
            }
            
            # Move the file
            if (-not $WhatIf) {
                Move-Item -Path $File.FullName -Destination $DestinationFile -Force
                Write-Log "Moved: $($File.FullName) -> $DestinationFile"
                $MovedCount++
            } else {
                Write-Log "WHATIF: Would move: $($File.FullName) -> $DestinationFile"
                $MovedCount++
            }
        }
        catch {
            Write-Log "ERROR: Failed to move '$($File.FullName)': $($_.Exception.Message)" "ERROR"
            $ErrorCount++
        }
    }
    
    Write-Log "Operation completed:"
    Write-Log "  Files processed: $($FilesToMove.Count)"
    Write-Log "  Files moved: $MovedCount"
    Write-Log "  Errors: $ErrorCount"
    
    if ($WhatIf) {
        Write-Log "NOTE: This was a simulation run. No files were actually moved."
    }
}
catch {
    Write-Log "ERROR: Failed to retrieve files from '$SourcePath': $($_.Exception.Message)" "ERROR"
    exit 1
}

Write-Log "Script completed. Log file saved to: $LogPath"


