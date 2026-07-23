#Requires -Version 5.1
<#
.SYNOPSIS
    Phased data-retention sweep for multi-user microscope acquisition PCs.

.DESCRIPTION
    Implements a retention policy based on LastWriteTime (last modified), in three
    reversible phases so that nothing is destroyed without a long safety margin:

      Report     - Enumerate what WOULD be quarantined. Changes nothing. Writes a CSV.
      Quarantine - Move eligible files into a hidden quarantine tree on the same
                   volume, preserving the original directory hierarchy, and record
                   every move in a manifest CSV.
      Restore    - Undo a quarantine run (or all runs) using the manifests.
      Purge      - Permanently delete files that have sat in quarantine for at
                   least -QuarantineDays. Uses the manifest timestamp, NOT the
                   file's LastWriteTime.

    Effective time-to-deletion is therefore RetentionDays + QuarantineDays.

    Moves are performed with System.IO.File::Move. On the same volume this is a
    metadata-only rename: instantaneous regardless of file size, and it does not
    alter LastWriteTime, so the retention clock is unaffected.

.PARAMETER Path
    Root of the tree to sweep, e.g. 'D:\Images'. Point this at the image data
    directory, not at the whole drive.

.PARAMETER QuarantineRoot
    Where quarantined files are moved to. Defaults to '<drive of Path>\.Quarantine'.
    Keep this name SHORT - the quarantine path is QuarantineRoot + the file's path
    relative to -Path, so a long quarantine root can push files past MAX_PATH.

.PARAMETER RetentionDays
    A file is eligible once LastWriteTimeUtc <= ReferenceTimeUtc - RetentionDays.
    The boundary is inclusive: at exactly 30.000 days the file is eligible.

.PARAMETER QuarantineDays
    Grace period a file must sit in quarantine before -Mode Purge will delete it.

.PARAMETER ExcludeDirectory
    Directories never to descend into. Accepts absolute paths ('D:\Images\Calibration')
    or bare wildcard name patterns matched against the directory name ('_Templates',
    'Calib*'). The quarantine root is always excluded.

.PARAMETER ExcludeFile
    Wildcard patterns matched against file names, e.g. '*.lnk', 'desktop.ini'.

.PARAMETER MaxPercentOfFiles
    Safety brake. If eligible files exceed this percentage of all scanned files the
    run aborts before touching anything. Override with -Force. Expect this to trip
    on the very first run against a drive with years of history - that is the point.

.PARAMETER MaxFiles
    Safety brake on absolute count. 0 disables.

.PARAMETER ReferenceTimeUtc
    "Now" for the purposes of the policy. Exists so tests can pin the clock; also
    useful for modelling ("what would have happened on 1 June?").

.PARAMETER PruneEmptyDirectories
    After quarantining, remove directories under -Path left empty. Off by default:
    some acquisition software expects its output folders to exist.

.EXAMPLE
    .\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Report -Verbose

.EXAMPLE
    .\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Quarantine -WhatIf

.EXAMPLE
    .\Invoke-RetentionSweep.ps1 -Path D:\Images -Mode Restore -RunId 20260723-081500-AB12

.NOTES
    Run under PowerShell 7 where possible: PowerShell 5.1 (.NET Framework) cannot
    handle paths longer than 260 characters and such files will be logged as errors
    rather than processed.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory)]
    [string]$Path,

    [string]$QuarantineRoot,

    [ValidateSet('Report', 'Quarantine', 'Restore', 'Purge')]
    [string]$Mode = 'Report',

    [ValidateRange(0, 3650)]
    [int]$RetentionDays = 30,

    [ValidateRange(0, 3650)]
    [int]$QuarantineDays = 30,

    [string[]]$ExcludeDirectory = @(),

    [string[]]$ExcludeFile = @(),

    [ValidateRange(0, 100)]
    [int]$MaxPercentOfFiles = 60,

    [ValidateRange(0, [int]::MaxValue)]
    [int]$MaxFiles = 0,

    [datetime]$ReferenceTimeUtc = [datetime]::UtcNow,

    [string]$RunId,

    [string]$LogDirectory,

    [switch]$PruneEmptyDirectories,

    [switch]$Force
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function ConvertTo-NormalPath {
    param([Parameter(Mandatory)][string]$InputPath)
    $full = [System.IO.Path]::GetFullPath($InputPath)
    if ($full -match '^[A-Za-z]:\\$') { return $full }   # keep 'D:\' intact
    return $full.TrimEnd([char]0x5C, [char]0x2F)
}

function Test-PathIsUnder {
    param(
        [Parameter(Mandatory)][string]$Child,
        [Parameter(Mandatory)][string]$Parent
    )
    $c = ConvertTo-NormalPath $Child
    $p = ConvertTo-NormalPath $Parent
    if ($c.Equals($p, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    $prefix = $p.TrimEnd([char]0x5C) + [char]0x5C
    return $c.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-CsvField {
    param([object]$Value)
    if ($null -eq $Value) { return '""' }
    return '"' + ([string]$Value).Replace('"', '""') + '"'
}

$script:LogWriter = $null

function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO'
    )
    $line = '{0:yyyy-MM-dd HH:mm:ss}Z [{1}] {2}' -f [datetime]::UtcNow, $Level, $Message
    switch ($Level) {
        'WARN'  { Write-Warning $Message }
        'ERROR' { Write-Warning $Message }
        default { Write-Verbose $Message }
    }
    if ($script:LogWriter) { $script:LogWriter.WriteLine($line) }
}

$script:ManifestWriter = $null
$script:ManifestColumns = @(
    'RunId', 'TimestampUtc', 'Mode', 'Action', 'Status',
    'OriginalPath', 'QuarantinePath', 'RelativePath',
    'LastWriteTimeUtc', 'CreationTimeUtc', 'SizeBytes', 'Message'
)

function Open-ManifestWriter {
    param([Parameter(Mandatory)][string]$ManifestPath)
    $isNew = -not (Test-Path -LiteralPath $ManifestPath)
    $stream = [System.IO.StreamWriter]::new($ManifestPath, $true, [System.Text.Encoding]::UTF8)
    $stream.AutoFlush = $true
    if ($isNew) {
        $stream.WriteLine(($script:ManifestColumns | ForEach-Object { ConvertTo-CsvField $_ }) -join ',')
    }
    return $stream
}

function Write-ManifestRow {
    param([Parameter(Mandatory)][hashtable]$Row)
    if (-not $script:ManifestWriter) { return }
    $fields = foreach ($col in $script:ManifestColumns) {
        ConvertTo-CsvField ($(if ($Row.ContainsKey($col)) { $Row[$col] } else { $null }))
    }
    $script:ManifestWriter.WriteLine($fields -join ',')
}

function Test-IsReparsePoint {
    param([Parameter(Mandatory)][System.IO.FileSystemInfo]$Item)
    return (($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Test-DirectoryExcluded {
    param(
        [Parameter(Mandatory)][System.IO.DirectoryInfo]$Directory,
        [string[]]$AbsoluteExclusions,
        [string[]]$NamePatterns
    )
    foreach ($abs in $AbsoluteExclusions) {
        if (Test-PathIsUnder -Child $Directory.FullName -Parent $abs) { return $true }
    }
    foreach ($pattern in $NamePatterns) {
        if ($Directory.Name -like $pattern) { return $true }
    }
    return $false
}

<#
    Depth-first enumeration using System.IO directly. Chosen over Get-ChildItem
    because it is markedly faster on trees with hundreds of thousands of files,
    it never follows junctions or symlinks (which could escape the volume or
    loop), and an unreadable subdirectory degrades to a warning instead of
    aborting the walk.
#>
function Get-FileInventory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$AbsoluteExclusions = @(),
        [string[]]$DirectoryNamePatterns = @(),
        [string[]]$FileNamePatterns = @()
    )

    $stack = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
    $stack.Push([System.IO.DirectoryInfo]::new((ConvertTo-NormalPath $Root)))

    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()

        $subDirs = @()
        try {
            $subDirs = @($dir.EnumerateDirectories())
        } catch {
            Write-Log -Level WARN -Message ("Cannot list subdirectories of '{0}': {1}" -f $dir.FullName, $_.Exception.Message)
            $script:InaccessibleCount++
        }

        foreach ($sub in $subDirs) {
            if (Test-IsReparsePoint -Item $sub) {
                Write-Log -Message ("Skipping reparse point '{0}'" -f $sub.FullName)
                continue
            }
            if (Test-DirectoryExcluded -Directory $sub -AbsoluteExclusions $AbsoluteExclusions -NamePatterns $DirectoryNamePatterns) {
                Write-Log -Message ("Excluded directory '{0}'" -f $sub.FullName)
                continue
            }
            $stack.Push($sub)
        }

        $files = @()
        try {
            $files = @($dir.EnumerateFiles())
        } catch {
            Write-Log -Level WARN -Message ("Cannot list files in '{0}': {1}" -f $dir.FullName, $_.Exception.Message)
            $script:InaccessibleCount++
            continue
        }

        foreach ($file in $files) {
            if (Test-IsReparsePoint -Item $file) { continue }
            $skip = $false
            foreach ($pattern in $FileNamePatterns) {
                if ($file.Name -like $pattern) { $skip = $true; break }
            }
            if ($skip) { continue }
            $file
        }
    }
}

function Resolve-UniqueDestination {
    param([Parameter(Mandatory)][string]$Destination)
    if (-not (Test-Path -LiteralPath $Destination)) { return $Destination }
    $dir  = [System.IO.Path]::GetDirectoryName($Destination)
    $base = [System.IO.Path]::GetFileNameWithoutExtension($Destination)
    $ext  = [System.IO.Path]::GetExtension($Destination)
    for ($i = 1; $i -lt 10000; $i++) {
        $candidate = [System.IO.Path]::Combine($dir, ('{0}__dup{1}{2}' -f $base, $i, $ext))
        if (-not (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    throw "Unable to find a free destination name for '$Destination'."
}

function Import-Manifest {
    param([Parameter(Mandatory)][string]$ManifestDirectory, [string]$OnlyRunId)
    if (-not (Test-Path -LiteralPath $ManifestDirectory)) { return @() }
    $filter = if ($OnlyRunId) { "$OnlyRunId.csv" } else { '*.csv' }
    $rows = @()
    foreach ($file in (Get-ChildItem -LiteralPath $ManifestDirectory -Filter $filter -File)) {
        try {
            $rows += @(Import-Csv -LiteralPath $file.FullName)
        } catch {
            Write-Log -Level WARN -Message ("Could not read manifest '{0}': {1}" -f $file.FullName, $_.Exception.Message)
        }
    }
    return $rows
}

# ---------------------------------------------------------------------------
# Setup and validation
# ---------------------------------------------------------------------------

$script:InaccessibleCount = 0

if ($ReferenceTimeUtc.Kind -eq [System.DateTimeKind]::Local) {
    $ReferenceTimeUtc = $ReferenceTimeUtc.ToUniversalTime()
} elseif ($ReferenceTimeUtc.Kind -eq [System.DateTimeKind]::Unspecified) {
    $ReferenceTimeUtc = [datetime]::SpecifyKind($ReferenceTimeUtc, [System.DateTimeKind]::Utc)
}

if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
    throw "Source path '$Path' does not exist or is not a directory."
}
$Path = ConvertTo-NormalPath $Path

if (-not $QuarantineRoot) {
    $QuarantineRoot = [System.IO.Path]::Combine([System.IO.Path]::GetPathRoot($Path), '.Quarantine')
}
$QuarantineRoot = ConvertTo-NormalPath $QuarantineRoot

if (Test-PathIsUnder -Child $Path -Parent $QuarantineRoot) {
    throw "Source path '$Path' lies inside the quarantine root '$QuarantineRoot'. Refusing to run."
}

$sourceVolume     = [System.IO.Path]::GetPathRoot($Path)
$quarantineVolume = [System.IO.Path]::GetPathRoot($QuarantineRoot)
if (-not $sourceVolume.Equals($quarantineVolume, [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Warning ("Quarantine root is on volume '{0}' but data is on '{1}'. Moves will be copy+delete: slow, non-atomic, and they consume space on the target. Same-volume quarantine is strongly recommended." -f $quarantineVolume, $sourceVolume)
}

if (-not $RunId) {
    $RunId = '{0:yyyyMMdd-HHmmss}-{1}' -f [datetime]::UtcNow, ([guid]::NewGuid().ToString('N').Substring(0, 4).ToUpper())
}

$manifestDir = [System.IO.Path]::Combine($QuarantineRoot, '_manifests')
if (-not $LogDirectory) { $LogDirectory = [System.IO.Path]::Combine($QuarantineRoot, '_logs') }

# The quarantine root is created even in Report mode so that logs and reports
# have somewhere to live; it holds no user data until a Quarantine run.
foreach ($dir in @($QuarantineRoot, $manifestDir, $LogDirectory)) {
    if (-not (Test-Path -LiteralPath $dir)) {
        [void][System.IO.Directory]::CreateDirectory($dir)
    }
}

# Hide the quarantine root from casual browsing. Not a security control -
# anyone can re-enable "show hidden items" - it just keeps it out of the way.
try {
    $qDir = [System.IO.DirectoryInfo]::new($QuarantineRoot)
    if (($qDir.Attributes -band [System.IO.FileAttributes]::Hidden) -eq 0) {
        $qDir.Attributes = $qDir.Attributes -bor [System.IO.FileAttributes]::Hidden
    }
} catch {
    Write-Warning ("Could not set the Hidden attribute on '{0}': {1}" -f $QuarantineRoot, $_.Exception.Message)
}

$script:LogWriter = [System.IO.StreamWriter]::new(
    [System.IO.Path]::Combine($LogDirectory, ('{0}.log' -f $RunId)), $true, [System.Text.Encoding]::UTF8)
$script:LogWriter.AutoFlush = $true

$cutoffUtc = $ReferenceTimeUtc.AddDays(-$RetentionDays)

$absoluteExclusions = @($QuarantineRoot)
$namePatterns = @()
foreach ($item in $ExcludeDirectory) {
    if ([string]::IsNullOrWhiteSpace($item)) { continue }
    if ($item -match '^[A-Za-z]:\\|^\\\\') { $absoluteExclusions += (ConvertTo-NormalPath $item) }
    else { $namePatterns += $item }
}

$summary = [ordered]@{
    RunId          = $RunId
    Mode           = $Mode
    Path           = $Path
    QuarantineRoot = $QuarantineRoot
    ReferenceUtc   = $ReferenceTimeUtc
    CutoffUtc      = $cutoffUtc
    FilesScanned   = 0
    BytesScanned   = [long]0
    Eligible       = 0
    EligibleBytes  = [long]0
    Actioned       = 0
    ActionedBytes  = [long]0
    Skipped        = 0
    Errors         = 0
    Aborted        = $false
    AbortReason    = $null
    ManifestPath   = $null
    LogPath        = [System.IO.Path]::Combine($LogDirectory, ('{0}.log' -f $RunId))
}

Write-Log ("Run {0} | mode={1} | path='{2}' | quarantine='{3}'" -f $RunId, $Mode, $Path, $QuarantineRoot)
Write-Log ("Retention {0}d -> cutoff {1:yyyy-MM-dd HH:mm:ss}Z (LastWriteTimeUtc at or before this is eligible)" -f $RetentionDays, $cutoffUtc)

try {

    # -----------------------------------------------------------------------
    # Report / Quarantine
    # -----------------------------------------------------------------------
    if ($Mode -in @('Report', 'Quarantine')) {

        $manifestName = if ($Mode -eq 'Report') { "$RunId-report.csv" } else { "$RunId.csv" }
        $manifestPath = [System.IO.Path]::Combine($manifestDir, $manifestName)
        $summary.ManifestPath = $manifestPath

        $eligible = [System.Collections.Generic.List[object]]::new()

        foreach ($file in (Get-FileInventory -Root $Path `
                            -AbsoluteExclusions $absoluteExclusions `
                            -DirectoryNamePatterns $namePatterns `
                            -FileNamePatterns $ExcludeFile)) {
            $summary.FilesScanned++
            try { $summary.BytesScanned += $file.Length } catch { }
            if ($file.LastWriteTimeUtc -le $cutoffUtc) {
                [void]$eligible.Add($file)
                $summary.Eligible++
                try { $summary.EligibleBytes += $file.Length } catch { }
            }
        }

        Write-Log ("Scanned {0} files ({1:N1} GB); {2} eligible ({3:N1} GB)" -f `
            $summary.FilesScanned, ($summary.BytesScanned / 1GB), $summary.Eligible, ($summary.EligibleBytes / 1GB))

        # Safety brakes: a sudden spike almost always means a wrong -Path, a
        # wrong system clock, or timestamps mangled by a bulk copy.
        if (-not $Force -and $summary.FilesScanned -gt 0) {
            $percent = 100.0 * $summary.Eligible / $summary.FilesScanned
            if ($MaxPercentOfFiles -gt 0 -and $percent -gt $MaxPercentOfFiles) {
                $summary.Aborted = $true
                $summary.AbortReason = ('{0:N1}% of scanned files are eligible, exceeding -MaxPercentOfFiles {1}.' -f $percent, $MaxPercentOfFiles)
            } elseif ($MaxFiles -gt 0 -and $summary.Eligible -gt $MaxFiles) {
                $summary.Aborted = $true
                $summary.AbortReason = ('{0} eligible files exceeds -MaxFiles {1}.' -f $summary.Eligible, $MaxFiles)
            }
        }

        if ($summary.Aborted) {
            Write-Log -Level ERROR -Message ("SAFETY BRAKE: {0} Nothing was changed. Review the figures, then re-run with -Force if correct." -f $summary.AbortReason)
        } else {
            $script:ManifestWriter = Open-ManifestWriter -ManifestPath $manifestPath

            foreach ($file in $eligible) {
                $relative = $file.FullName.Substring($Path.Length).TrimStart([char]0x5C)
                $row = @{
                    RunId            = $RunId
                    TimestampUtc     = [datetime]::UtcNow.ToString('o')
                    Mode             = $Mode
                    Action           = $Mode
                    OriginalPath     = $file.FullName
                    RelativePath     = $relative
                    LastWriteTimeUtc = $file.LastWriteTimeUtc.ToString('o')
                    CreationTimeUtc  = $file.CreationTimeUtc.ToString('o')
                    SizeBytes        = $file.Length
                }

                if ($Mode -eq 'Report') {
                    $row.Status = 'Eligible'
                    Write-ManifestRow $row
                    $summary.Actioned++
                    $summary.ActionedBytes += $file.Length
                    continue
                }

                $destination = [System.IO.Path]::Combine($QuarantineRoot, $relative)
                if (-not $PSCmdlet.ShouldProcess($file.FullName, "Move to quarantine")) {
                    $row.Status = 'WhatIf'
                    $row.QuarantinePath = $destination
                    Write-ManifestRow $row
                    continue
                }

                try {
                    $destDir = [System.IO.Path]::GetDirectoryName($destination)
                    [void][System.IO.Directory]::CreateDirectory($destDir)
                    $destination = Resolve-UniqueDestination -Destination $destination
                    [System.IO.File]::Move($file.FullName, $destination)

                    $row.Status = 'Moved'
                    $row.QuarantinePath = $destination
                    Write-ManifestRow $row
                    $summary.Actioned++
                    $summary.ActionedBytes += $file.Length
                } catch [System.IO.IOException] {
                    # Almost always a file held open by the acquisition software.
                    $row.Status = 'Skipped'
                    $row.QuarantinePath = $destination
                    $row.Message = $_.Exception.Message
                    Write-ManifestRow $row
                    $summary.Skipped++
                    Write-Log -Level WARN -Message ("Skipped (in use or IO error) '{0}': {1}" -f $file.FullName, $_.Exception.Message)
                } catch {
                    $row.Status = 'Error'
                    $row.QuarantinePath = $destination
                    $row.Message = $_.Exception.Message
                    Write-ManifestRow $row
                    $summary.Errors++
                    Write-Log -Level ERROR -Message ("Failed to move '{0}': {1}" -f $file.FullName, $_.Exception.Message)
                }
            }
        }

        if ($Mode -eq 'Quarantine' -and $PruneEmptyDirectories -and -not $summary.Aborted) {
            $dirs = @()
            $stack = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
            $stack.Push([System.IO.DirectoryInfo]::new($Path))
            while ($stack.Count -gt 0) {
                $d = $stack.Pop()
                try { $children = @($d.EnumerateDirectories()) } catch { continue }
                foreach ($c in $children) {
                    if (Test-IsReparsePoint -Item $c) { continue }
                    if (Test-DirectoryExcluded -Directory $c -AbsoluteExclusions $absoluteExclusions -NamePatterns $namePatterns) { continue }
                    $dirs += $c
                    $stack.Push($c)
                }
            }
            foreach ($d in ($dirs | Sort-Object { $_.FullName.Length } -Descending)) {
                try {
                    if (@([System.IO.Directory]::EnumerateFileSystemEntries($d.FullName)).Count -eq 0) {
                        if ($PSCmdlet.ShouldProcess($d.FullName, 'Remove empty directory')) {
                            [System.IO.Directory]::Delete($d.FullName)
                            Write-Log ("Removed empty directory '{0}'" -f $d.FullName)
                        }
                    }
                } catch {
                    Write-Log -Level WARN -Message ("Could not remove '{0}': {1}" -f $d.FullName, $_.Exception.Message)
                }
            }
        }
    }

    # -----------------------------------------------------------------------
    # Restore
    # -----------------------------------------------------------------------
    elseif ($Mode -eq 'Restore') {

        $manifestPath = [System.IO.Path]::Combine($manifestDir, "$RunId-restore.csv")
        $summary.ManifestPath = $manifestPath
        $script:ManifestWriter = Open-ManifestWriter -ManifestPath $manifestPath

        $targetRunId = if ($PSBoundParameters.ContainsKey('RunId')) { $RunId } else { $null }
        $rows = @(Import-Manifest -ManifestDirectory $manifestDir -OnlyRunId $targetRunId |
                    Where-Object { $_.Action -eq 'Quarantine' -and $_.Status -eq 'Moved' })

        Write-Log ("Restore: {0} candidate rows from manifests" -f $rows.Count)

        foreach ($r in $rows) {
            $summary.FilesScanned++
            $out = @{
                RunId = $RunId; TimestampUtc = [datetime]::UtcNow.ToString('o')
                Mode = 'Restore'; Action = 'Restore'
                OriginalPath = $r.OriginalPath; QuarantinePath = $r.QuarantinePath
                RelativePath = $r.RelativePath; LastWriteTimeUtc = $r.LastWriteTimeUtc
                SizeBytes = $r.SizeBytes
            }

            if (-not (Test-Path -LiteralPath $r.QuarantinePath)) {
                $out.Status = 'NotInQuarantine'
                Write-ManifestRow $out; $summary.Skipped++; continue
            }
            if (Test-Path -LiteralPath $r.OriginalPath) {
                $out.Status = 'Conflict'
                $out.Message = 'A file already exists at the original path; left in quarantine.'
                Write-ManifestRow $out; $summary.Skipped++
                Write-Log -Level WARN -Message ("Restore conflict at '{0}'" -f $r.OriginalPath)
                continue
            }
            if (-not $PSCmdlet.ShouldProcess($r.OriginalPath, 'Restore from quarantine')) {
                $out.Status = 'WhatIf'; Write-ManifestRow $out; continue
            }
            try {
                [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($r.OriginalPath))
                [System.IO.File]::Move($r.QuarantinePath, $r.OriginalPath)
                $out.Status = 'Restored'
                Write-ManifestRow $out
                $summary.Actioned++
            } catch {
                $out.Status = 'Error'; $out.Message = $_.Exception.Message
                Write-ManifestRow $out; $summary.Errors++
                Write-Log -Level ERROR -Message ("Restore failed for '{0}': {1}" -f $r.QuarantinePath, $_.Exception.Message)
            }
        }
    }

    # -----------------------------------------------------------------------
    # Purge
    # -----------------------------------------------------------------------
    elseif ($Mode -eq 'Purge') {

        $manifestPath = [System.IO.Path]::Combine($manifestDir, "$RunId-purge.csv")
        $summary.ManifestPath = $manifestPath
        $script:ManifestWriter = Open-ManifestWriter -ManifestPath $manifestPath

        $purgeCutoff = $ReferenceTimeUtc.AddDays(-$QuarantineDays)
        Write-Log ("Purge: deleting quarantined items recorded on or before {0:yyyy-MM-dd HH:mm:ss}Z" -f $purgeCutoff)

        $rows = @(Import-Manifest -ManifestDirectory $manifestDir |
                    Where-Object { $_.Action -eq 'Quarantine' -and $_.Status -eq 'Moved' })

        foreach ($r in $rows) {
            $summary.FilesScanned++
            $quarantinedUtc = [datetime]::MinValue
            if (-not [datetime]::TryParse($r.TimestampUtc, [ref]$quarantinedUtc)) {
                Write-Log -Level WARN -Message ("Unparseable timestamp in manifest for '{0}'; skipping." -f $r.QuarantinePath)
                $summary.Skipped++; continue
            }
            $quarantinedUtc = $quarantinedUtc.ToUniversalTime()
            if ($quarantinedUtc -gt $purgeCutoff) { continue }

            $summary.Eligible++
            $out = @{
                RunId = $RunId; TimestampUtc = [datetime]::UtcNow.ToString('o')
                Mode = 'Purge'; Action = 'Purge'
                OriginalPath = $r.OriginalPath; QuarantinePath = $r.QuarantinePath
                RelativePath = $r.RelativePath; LastWriteTimeUtc = $r.LastWriteTimeUtc
                SizeBytes = $r.SizeBytes
            }

            if (-not (Test-Path -LiteralPath $r.QuarantinePath)) {
                $out.Status = 'AlreadyGone'
                Write-ManifestRow $out; $summary.Skipped++; continue
            }
            if (-not $PSCmdlet.ShouldProcess($r.QuarantinePath, 'Permanently delete')) {
                $out.Status = 'WhatIf'; Write-ManifestRow $out; continue
            }
            try {
                $fi = [System.IO.FileInfo]::new($r.QuarantinePath)
                if (($fi.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                    $fi.Attributes = $fi.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                }
                $size = $fi.Length
                [System.IO.File]::Delete($r.QuarantinePath)
                $out.Status = 'Purged'
                Write-ManifestRow $out
                $summary.Actioned++
                $summary.ActionedBytes += $size
            } catch {
                $out.Status = 'Error'; $out.Message = $_.Exception.Message
                Write-ManifestRow $out; $summary.Errors++
                Write-Log -Level ERROR -Message ("Purge failed for '{0}': {1}" -f $r.QuarantinePath, $_.Exception.Message)
            }
        }
    }

} finally {
    if ($script:ManifestWriter) { $script:ManifestWriter.Dispose(); $script:ManifestWriter = $null }
    if ($script:LogWriter) {
        $script:LogWriter.WriteLine(('{0:yyyy-MM-dd HH:mm:ss}Z [INFO] Finished. actioned={1} skipped={2} errors={3} inaccessible={4}' -f `
            [datetime]::UtcNow, $summary.Actioned, $summary.Skipped, $summary.Errors, $script:InaccessibleCount))
        $script:LogWriter.Dispose(); $script:LogWriter = $null
    }
}

[pscustomobject]$summary
