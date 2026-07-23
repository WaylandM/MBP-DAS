#Requires -Version 5.1
<#
.SYNOPSIS
    Builds a synthetic directory tree with controlled LastWriteTime values for
    exercising Invoke-RetentionSweep.ps1.

.DESCRIPTION
    Every file is created with a known age in days relative to -ReferenceTimeUtc,
    and the expected verdict under a given -RetentionDays is written to a CSV
    alongside the tree. That CSV is the oracle: after a sweep you compare it
    against what actually moved.

    Ages are deliberately clustered around the boundary (29.99 / 30.00 / 30.01
    days) because that is where off-by-one and timezone bugs live.

.EXAMPLE
    .\New-RetentionTestTree.ps1 -Root D:\RetentionTest\Images -Verbose
    .\Invoke-RetentionSweep.ps1 -Path D:\RetentionTest\Images -QuarantineRoot D:\RetentionTest\.Q -Mode Quarantine -Force
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [int]$RetentionDays = 30,
    [datetime]$ReferenceTimeUtc = [datetime]::UtcNow,
    [string]$ExpectationsCsv,
    [switch]$IncludeAwkwardNames,
    [switch]$IncludeDeepPath
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

if ($ReferenceTimeUtc.Kind -ne [System.DateTimeKind]::Utc) {
    $ReferenceTimeUtc = $ReferenceTimeUtc.ToUniversalTime()
}
if (-not $ExpectationsCsv) {
    $ExpectationsCsv = Join-Path (Split-Path -Parent $Root) 'expected.csv'
}

# RelativePath, AgeInDays, Note
$plan = [System.Collections.Generic.List[object]]::new()

function Add-Plan {
    param([string]$RelativePath, [double]$AgeDays, [string]$Note, [int]$SizeBytes = 1024)
    [void]$plan.Add([pscustomobject]@{
        RelativePath = $RelativePath
        AgeDays      = $AgeDays
        Note         = $Note
        SizeBytes    = $SizeBytes
    })
}

# --- boundary cluster -------------------------------------------------------
Add-Plan 'Boundary\just_inside_29d99.tif'   29.99  'Just under the cutoff - must stay'
Add-Plan 'Boundary\exactly_30d.tif'         30.00  'Exactly at the cutoff - inclusive, must move'
Add-Plan 'Boundary\just_over_30d01.tif'     30.01  'Just past the cutoff - must move'
Add-Plan 'Boundary\one_second_short.tif'    (30 - (1.0 / 86400)) 'One second short - must stay'

# --- realistic user structure ----------------------------------------------
Add-Plan 'UserA\2026-05-01\stack_001.tif'    95   'Old acquisition'      (256 * 1024)
Add-Plan 'UserA\2026-05-01\stack_002.tif'    95   'Old acquisition'      (256 * 1024)
Add-Plan 'UserA\2026-05-01\notes.txt'        95   'Old sidecar file'
Add-Plan 'UserA\2026-07-20\stack_001.tif'     2   'Recent - must stay'   (256 * 1024)
Add-Plan 'UserB\Project X\overview.ome.tiff' 400  'Very old, spaces and dots in path'
Add-Plan 'UserB\Project X\live\frame.tif'     1   'Fresh - must stay'
Add-Plan 'shared_root_level.czi'             120  'File directly in the scan root'

# --- edge cases -------------------------------------------------------------
Add-Plan 'Edge\zero_byte_old.tif'            60   'Zero-length file'     0
Add-Plan 'Edge\readonly_old.tif'             60   'Read-only attribute set'
Add-Plan 'Edge\future_timestamp.tif'         -5   'Clock skew: mtime in the future - must stay'

# --- exclusion targets ------------------------------------------------------
Add-Plan 'Calibration\psf_reference.tif'     500  'Inside an excluded directory'
Add-Plan '_Templates\protocol.txt'           500  'Inside an excluded directory'

if ($IncludeAwkwardNames) {
    Add-Plan 'Awkward\file[with]brackets.tif'      60 'Brackets - breaks non-literal path handling'
    Add-Plan 'Awkward\file with spaces.tif'        60 'Spaces'
    Add-Plan "Awkward\ampersand & dollar`$.tif"    60 'Shell metacharacters'
    Add-Plan 'Awkward\umlaut_ößé_日本語.tif'        60 'Non-ASCII'
    Add-Plan "Awkward\trailing.dot.name..tif"      60 'Multiple dots'
}

if ($IncludeDeepPath) {
    $deep = (1..14 | ForEach-Object { 'level_{0:D2}_padding_padding_padding' -f $_ }) -join '\'
    Add-Plan ("Deep\$deep\buried_old.tif")  60 'Path near or beyond MAX_PATH'
}

# --- create -----------------------------------------------------------------
[void][System.IO.Directory]::CreateDirectory($Root)
$buffer = [byte[]]::new(4096)
[System.Random]::new(42).NextBytes($buffer)

$expected = [System.Collections.Generic.List[object]]::new()

foreach ($item in $plan) {
    $full = Join-Path $Root $item.RelativePath
    try {
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($full))
        $stream = [System.IO.File]::Create($full)
        try {
            $remaining = $item.SizeBytes
            while ($remaining -gt 0) {
                $chunk = [Math]::Min($remaining, $buffer.Length)
                $stream.Write($buffer, 0, $chunk)
                $remaining -= $chunk
            }
        } finally { $stream.Dispose() }

        $mtime = $ReferenceTimeUtc.AddDays(-$item.AgeDays)
        $fi = [System.IO.FileInfo]::new($full)
        $fi.LastWriteTimeUtc = $mtime
        $fi.CreationTimeUtc  = $mtime.AddMinutes(-5)
        if ($item.RelativePath -like '*readonly*') {
            $fi.Attributes = $fi.Attributes -bor [System.IO.FileAttributes]::ReadOnly
        }

        $isExcluded = ($item.RelativePath -like 'Calibration\*') -or ($item.RelativePath -like '_Templates\*')
        if ($isExcluded)                              { $verdict = 'Stay (excluded)' }
        elseif ($item.AgeDays -ge $RetentionDays)     { $verdict = 'Move' }
        else                                          { $verdict = 'Stay' }

        [void]$expected.Add([pscustomobject]@{
            RelativePath     = $item.RelativePath
            FullPath         = $full
            AgeDays          = $item.AgeDays
            LastWriteTimeUtc = $mtime.ToString('o')
            ExpectedVerdict  = $verdict
            Note             = $item.Note
        })
    } catch {
        Write-Warning ("Could not create '{0}': {1}" -f $full, $_.Exception.Message)
    }
}

# An empty directory: nothing to move, but the sweep must not trip over it.
[void][System.IO.Directory]::CreateDirectory((Join-Path $Root 'Empty\Nested'))

$expected | Export-Csv -LiteralPath $ExpectationsCsv -NoTypeInformation -Encoding UTF8

Write-Verbose ("Created {0} files under '{1}'" -f $expected.Count, $Root)
Write-Verbose ("Expectations written to '{0}'" -f $ExpectationsCsv)

[pscustomobject]@{
    Root            = $Root
    FilesCreated    = $expected.Count
    ExpectedToMove  = @($expected | Where-Object ExpectedVerdict -eq 'Move').Count
    ExpectationsCsv = $ExpectationsCsv
}
