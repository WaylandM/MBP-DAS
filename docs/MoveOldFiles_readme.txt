I'll create a PowerShell script that moves files older than six months to a new location. This script includes error handling and logging for reliability.Here's a comprehensive PowerShell script that moves files older than six months to a new location. The script includes several useful features:

**Key Features:**
- **Parameterized**: Accepts source path, destination path, and optional parameters
- **Error Handling**: Includes try-catch blocks and detailed logging
- **What-If Mode**: Test the script without actually moving files
- **Directory Structure**: Preserves the original directory structure in the destination
- **Logging**: Creates a timestamped log file for tracking operations
- **Flexible Filtering**: Supports file filters and subdirectory inclusion

**Usage Examples:**

Basic usage:
```powershell
.\MoveOldFiles.ps1 -SourcePath "C:\Documents" -DestinationPath "C:\Archive"
```

With additional options:
```powershell
# Test run without moving files
.\MoveOldFiles.ps1 -SourcePath "C:\Documents" -DestinationPath "C:\Archive" -WhatIf

# Include subdirectories and filter for specific files
.\MoveOldFiles.ps1 -SourcePath "C:\Documents" -DestinationPath "C:\Archive" -FileFilter "*.txt" -IncludeSubdirectories

# Filter for multiple file types
.\MoveOldFiles.ps1 -SourcePath "C:\Documents" -DestinationPath "C:\Archive" -FileFilter "*.pdf"
```

**Parameters:**
- `SourcePath`: The directory to scan for old files (required)
- `DestinationPath`: Where to move the old files (required)
- `FileFilter`: File pattern to match (default: "*.*")
- `IncludeSubdirectories`: Include files in subdirectories
- `WhatIf`: Test mode - shows what would happen without moving files

The script automatically creates the destination directory if it doesn't exist, maintains the original folder structure, and generates a detailed log file for each run. Always test with the `-WhatIf` parameter first to verify the expected behavior!


