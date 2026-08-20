#Requires -Version 5.1
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
<#
    Pester 5 suite for Invoke-RetentionSweep.ps1.

    Run on Windows (the script targets NTFS semantics: hidden attributes,
    sharing violations, drive-letter paths):

        Install-Module Pester -Scope CurrentUser -Force
        Invoke-Pester -Path .\Invoke-RetentionSweep.Tests.ps1 -Output Detailed

    Each Context gets a fresh fixture under $env:TEMP. The clock is pinned via
    -ReferenceTimeUtc so results never depend on when the suite runs.
#>

BeforeAll {
    $script:ScriptPath = Join-Path $PSScriptRoot 'Invoke-RetentionSweep.ps1'
    $script:Now = [datetime]::SpecifyKind([datetime]::Parse('2026-07-23T12:00:00'), [System.DateTimeKind]::Utc)

    function New-Fixture {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ('retn_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [void][System.IO.Directory]::CreateDirectory($root)
        [pscustomobject]@{
            Base       = $root
            Source     = Join-Path $root 'Images'
            Quarantine = Join-Path $root '.Q'
        }
    }

    function New-AgedFile {
        param(
            [Parameter(Mandatory)][string]$Path,
            [Parameter(Mandatory)][double]$AgeDays,
            [string]$Content = 'x',
            [switch]$ReadOnly
        )
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path))
        [System.IO.File]::WriteAllText($Path, $Content)
        $fi = [System.IO.FileInfo]::new($Path)
        $fi.LastWriteTimeUtc = $script:Now.AddDays(-$AgeDays)
        if ($ReadOnly) { $fi.Attributes = $fi.Attributes -bor [System.IO.FileAttributes]::ReadOnly }
        return $Path
    }

    function Invoke-Sweep {
        param([hashtable]$Arguments)
        if (-not $Arguments.ContainsKey('ReferenceTimeUtc')) { $Arguments.ReferenceTimeUtc = $script:Now }
        $Arguments.Confirm = $false
        & $script:ScriptPath @Arguments
    }

    function Get-RelativePaths {
        param([string]$Root)
        if (-not (Test-Path -LiteralPath $Root)) { return @() }
        $prefix = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\') + '\'
        Get-ChildItem -LiteralPath $Root -File -Recurse -Force |
            ForEach-Object { $_.FullName.Substring($prefix.Length) } |
            Sort-Object
    }
}

Describe 'Eligibility boundary' {

    BeforeAll {
        $script:fx = New-Fixture
        New-AgedFile -Path (Join-Path $fx.Source 'a\29d99.tif') -AgeDays 29.99 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'a\30d00.tif') -AgeDays 30.00 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'a\30d01.tif') -AgeDays 30.01 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'a\fresh.tif') -AgeDays  0.10 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'a\future.tif') -AgeDays -5   | Out-Null

        $script:result = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine
            Mode = 'Quarantine'; Force = $true
        }
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'moves a file older than the retention period' {
        Join-Path $fx.Quarantine 'a\30d01.tif' | Should -Exist
    }

    It 'treats exactly 30.000 days as eligible (inclusive boundary)' {
        Join-Path $fx.Quarantine 'a\30d00.tif' | Should -Exist
    }

    It 'leaves a file one hundredth of a day short of the cutoff' {
        Join-Path $fx.Source 'a\29d99.tif' | Should -Exist
        Join-Path $fx.Quarantine 'a\29d99.tif' | Should -Not -Exist
    }

    It 'leaves recent files alone' {
        Join-Path $fx.Source 'a\fresh.tif' | Should -Exist
    }

    It 'leaves files with future timestamps alone (clock-skew guard)' {
        Join-Path $fx.Source 'a\future.tif' | Should -Exist
    }

    It 'reports the counts it actually actioned' {
        $result.FilesScanned | Should -Be 5
        $result.Actioned     | Should -Be 2
        $result.Errors       | Should -Be 0
    }
}

Describe 'Quarantine mechanics' {

    BeforeAll {
        $script:fx = New-Fixture
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\2026-01-05\stack_001.tif') -AgeDays 200 -Content 'payload-A' | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'UserB\Project X\deep\nested\img.ome.tiff') -AgeDays 90 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'root_level.czi') -AgeDays 90 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\recent.tif') -AgeDays 1 | Out-Null

        $script:result = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine
            Mode = 'Quarantine'; Force = $true
        }
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'reproduces the original directory hierarchy under the quarantine root' {
        # Get-RelativePaths returns a case-insensitive sort, in which lowercase
        # 'root_level.czi' precedes 'UserA...'. Compare against a like-sorted
        # expectation so the test asserts membership, not creation order.
        $expected = @(
            'UserA\2026-01-05\stack_001.tif'
            'UserB\Project X\deep\nested\img.ome.tiff'
            'root_level.czi'
        ) | Sort-Object
        Get-RelativePaths -Root $fx.Quarantine | Where-Object { $_ -notlike '_*' } |
            Should -Be $expected
    }

    It 'handles a file sitting directly in the scan root' {
        Join-Path $fx.Quarantine 'root_level.czi' | Should -Exist
    }

    It 'preserves file contents byte for byte' {
        [System.IO.File]::ReadAllText((Join-Path $fx.Quarantine 'UserA\2026-01-05\stack_001.tif')) |
            Should -Be 'payload-A'
    }

    It 'does not disturb LastWriteTime, so the retention clock keeps running' {
        $moved = [System.IO.FileInfo]::new((Join-Path $fx.Quarantine 'UserA\2026-01-05\stack_001.tif'))
        $moved.LastWriteTimeUtc | Should -Be $script:Now.AddDays(-200)
    }

    It 'marks the quarantine root hidden' {
        $attrs = [System.IO.DirectoryInfo]::new($fx.Quarantine).Attributes
        ($attrs -band [System.IO.FileAttributes]::Hidden) | Should -Not -Be 0
    }

    It 'writes one manifest row per moved file' {
        $rows = @(Import-Csv -LiteralPath $result.ManifestPath | Where-Object Status -eq 'Moved')
        $rows.Count | Should -Be 3
        $rows[0].PSObject.Properties.Name | Should -Contain 'OriginalPath'
        $rows[0].PSObject.Properties.Name | Should -Contain 'QuarantinePath'
    }

    It 'is idempotent: a second run finds nothing left to do' {
        $second = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine
            Mode = 'Quarantine'; Force = $true
        }
        $second.Actioned | Should -Be 0
    }

    It 'never re-processes its own quarantine when the quarantine sits inside the scanned tree' {
        # The dangerous configuration: moving a file does not change its
        # LastWriteTime, so without an explicit exclusion the next run would
        # find it again and quarantine it a second time, nesting the hierarchy.
        $fx2 = New-Fixture
        try {
            $nestedQ = Join-Path $fx2.Source '.Quarantine'
            New-AgedFile -Path (Join-Path $fx2.Source 'UserA\old.tif') -AgeDays 90 | Out-Null

            $first = Invoke-Sweep @{
                Path = $fx2.Source; QuarantineRoot = $nestedQ; Mode = 'Quarantine'; Force = $true
            }
            $second = Invoke-Sweep @{
                Path = $fx2.Source; QuarantineRoot = $nestedQ; Mode = 'Quarantine'; Force = $true
            }

            $first.Actioned       | Should -Be 1
            $second.FilesScanned  | Should -Be 0
            $second.Actioned      | Should -Be 0
            Join-Path $nestedQ 'UserA\old.tif' | Should -Exist
            Join-Path $nestedQ '.Quarantine'   | Should -Not -Exist
        } finally { Remove-Item -LiteralPath $fx2.Base -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Report mode and -WhatIf' {

    BeforeAll {
        $script:fx = New-Fixture
        1..3 | ForEach-Object { New-AgedFile -Path (Join-Path $fx.Source "old_$_.tif") -AgeDays 60 | Out-Null }
        New-AgedFile -Path (Join-Path $fx.Source 'new.tif') -AgeDays 1 | Out-Null
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'Report mode identifies candidates without moving anything' {
        $r = Invoke-Sweep @{ Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Report'; Force = $true }
        $r.Eligible | Should -Be 3
        (Get-RelativePaths -Root $fx.Source).Count | Should -Be 4
    }

    It 'Report mode emits a CSV listing exactly the candidates' {
        $r = Invoke-Sweep @{ Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Report'; Force = $true }
        @(Import-Csv -LiteralPath $r.ManifestPath | Where-Object Status -eq 'Eligible').Count | Should -Be 3
    }

    It '-WhatIf on Quarantine mode leaves the filesystem untouched' {
        Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine
            Mode = 'Quarantine'; Force = $true; WhatIf = $true
        } | Out-Null
        (Get-RelativePaths -Root $fx.Source).Count | Should -Be 4
        @(Get-RelativePaths -Root $fx.Quarantine | Where-Object { $_ -notlike '_*' }).Count | Should -Be 0
    }
}

Describe 'Exclusions' {

    BeforeAll {
        $script:fx = New-Fixture
        New-AgedFile -Path (Join-Path $fx.Source 'Calibration\psf.tif')  -AgeDays 500 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source '_Templates\proto.txt') -AgeDays 500 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\old.tif')        -AgeDays 500 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\desktop.ini')    -AgeDays 500 | Out-Null

        $script:result = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'
            ExcludeDirectory = @('Calibration', '_Templates')
            ExcludeFile = @('desktop.ini')
            Force = $true
        }
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'never descends into an excluded directory, however old its contents' {
        Join-Path $fx.Source 'Calibration\psf.tif'  | Should -Exist
        Join-Path $fx.Source '_Templates\proto.txt' | Should -Exist
    }

    It 'skips excluded file-name patterns' {
        Join-Path $fx.Source 'UserA\desktop.ini' | Should -Exist
    }

    It 'still moves everything else' {
        $result.Actioned | Should -Be 1
        Join-Path $fx.Quarantine 'UserA\old.tif' | Should -Exist
    }

    It 'accepts an absolute path as an exclusion' {
        $fx2 = New-Fixture
        try {
            New-AgedFile -Path (Join-Path $fx2.Source 'Keep\a.tif') -AgeDays 500 | Out-Null
            New-AgedFile -Path (Join-Path $fx2.Source 'Drop\b.tif') -AgeDays 500 | Out-Null
            $r = Invoke-Sweep @{
                Path = $fx2.Source; QuarantineRoot = $fx2.Quarantine; Mode = 'Quarantine'
                ExcludeDirectory = @((Join-Path $fx2.Source 'Keep')); Force = $true
            }
            $r.Actioned | Should -Be 1
            Join-Path $fx2.Source 'Keep\a.tif' | Should -Exist
        } finally { Remove-Item -LiteralPath $fx2.Base -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Awkward names and attributes' {

    BeforeAll {
        $script:fx = New-Fixture
        New-AgedFile -Path (Join-Path $fx.Source 'odd\file[with]brackets.tif') -AgeDays 60 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'odd\file with spaces.tif')   -AgeDays 60 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'odd\amp & dollar$.tif')      -AgeDays 60 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'odd\umlaut_ößé_日本語.tif')   -AgeDays 60 | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'odd\readonly.tif') -AgeDays 60 -ReadOnly | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'odd\zero.tif') -AgeDays 60 -Content '' | Out-Null

        $script:result = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'; Force = $true
        }
    }

    AfterAll {
        Get-ChildItem -LiteralPath $script:fx.Base -Recurse -File -Force |
            ForEach-Object { $_.Attributes = 'Normal' }
        Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'moves every file regardless of brackets, spaces, metacharacters or non-ASCII' {
        $result.Actioned | Should -Be 6
        $result.Errors   | Should -Be 0
    }

    It 'moves read-only files without needing the attribute cleared' {
        Join-Path $fx.Quarantine 'odd\readonly.tif' | Should -Exist
    }
}

Describe 'Locked files' {

    BeforeAll {
        $script:fx = New-Fixture
        $script:lockedPath = New-AgedFile -Path (Join-Path $fx.Source 'live\acquiring.tif') -AgeDays 60
        New-AgedFile -Path (Join-Path $fx.Source 'live\finished.tif') -AgeDays 60 | Out-Null

        $script:handle = [System.IO.File]::Open(
            $script:lockedPath, [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)

        $script:result = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'
            Force = $true; WarningAction = 'SilentlyContinue'
        }
    }

    AfterAll {
        $script:handle.Dispose()
        Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'leaves a file that is open for exclusive access in place' {
        $script:lockedPath | Should -Exist
        $result.Skipped | Should -BeGreaterOrEqual 1
    }

    It 'carries on and moves the rest of the tree' {
        Join-Path $fx.Quarantine 'live\finished.tif' | Should -Exist
    }

    It 'records the skip in the manifest rather than silently dropping it' {
        @(Import-Csv -LiteralPath $result.ManifestPath | Where-Object Status -eq 'Skipped').Count |
            Should -BeGreaterOrEqual 1
    }
}

Describe 'Safety brakes' {

    BeforeAll {
        $script:fx = New-Fixture
        1..9 | ForEach-Object { New-AgedFile -Path (Join-Path $fx.Source "old_$_.tif") -AgeDays 90 | Out-Null }
        New-AgedFile -Path (Join-Path $fx.Source 'new.tif') -AgeDays 1 | Out-Null
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'aborts without moving anything when the eligible fraction is implausible' {
        $r = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'
            MaxPercentOfFiles = 60; WarningAction = 'SilentlyContinue'
        }
        $r.Aborted | Should -BeTrue
        $r.Actioned | Should -Be 0
        (Get-RelativePaths -Root $fx.Source).Count | Should -Be 10
    }

    It 'aborts on the absolute file-count brake' {
        $r = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'
            MaxPercentOfFiles = 100; MaxFiles = 5; WarningAction = 'SilentlyContinue'
        }
        $r.Aborted | Should -BeTrue
    }

    It 'proceeds when a human overrides with -Force' {
        $r = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'
            MaxPercentOfFiles = 60; Force = $true
        }
        $r.Aborted  | Should -BeFalse
        $r.Actioned | Should -Be 9
    }
}

Describe 'Restore round-trip' {

    BeforeAll {
        $script:fx = New-Fixture
        $script:runId = 'TESTRUN01'
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\deep\keep.tif') -AgeDays 60 -Content 'important-data' | Out-Null
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\other.tif')     -AgeDays 60 | Out-Null

        Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'
            RunId = $script:runId; Force = $true
        } | Out-Null

        $script:restore = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Restore'
            RunId = $script:runId
        }
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'returns every file to its original path' {
        $restore.Actioned | Should -Be 2
        Join-Path $fx.Source 'UserA\deep\keep.tif' | Should -Exist
        Join-Path $fx.Source 'UserA\other.tif'     | Should -Exist
    }

    It 'restores contents and timestamps unchanged' {
        [System.IO.File]::ReadAllText((Join-Path $fx.Source 'UserA\deep\keep.tif')) | Should -Be 'important-data'
        [System.IO.FileInfo]::new((Join-Path $fx.Source 'UserA\deep\keep.tif')).LastWriteTimeUtc |
            Should -Be $script:Now.AddDays(-60)
    }

    It 'empties the quarantine of user data' {
        @(Get-RelativePaths -Root $fx.Quarantine | Where-Object { $_ -notlike '_*' }).Count | Should -Be 0
    }

    It 'refuses to overwrite a file that reappeared at the original path' {
        # Self-contained fixture. The Describe-level BeforeAll leaves restored,
        # still-aged files in $fx.Source; sweeping that shared tree here would
        # (correctly) re-quarantine them, so this test needs its own clean tree
        # to isolate the single clash case it means to assert.
        $fx2 = New-Fixture
        try {
            New-AgedFile -Path (Join-Path $fx2.Source 'clash.tif') -AgeDays 60 -Content 'v1' | Out-Null
            Invoke-Sweep @{
                Path = $fx2.Source; QuarantineRoot = $fx2.Quarantine; Mode = 'Quarantine'
                RunId = 'CLASHRUN'; Force = $true
            } | Out-Null

            # The original path is now free (v1 is in quarantine); drop a newer
            # file there so restore has something to collide with.
            New-AgedFile -Path (Join-Path $fx2.Source 'clash.tif') -AgeDays 1 -Content 'v2' | Out-Null

            $r = Invoke-Sweep @{
                Path = $fx2.Source; QuarantineRoot = $fx2.Quarantine; Mode = 'Restore'
                RunId = 'CLASHRUN'; WarningAction = 'SilentlyContinue'
            }
            $r.Actioned | Should -Be 0
            $r.Skipped  | Should -Be 1
            [System.IO.File]::ReadAllText((Join-Path $fx2.Source 'clash.tif')) | Should -Be 'v2'
            Join-Path $fx2.Quarantine 'clash.tif' | Should -Exist
        } finally {
            Remove-Item -LiteralPath $fx2.Base -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Purge' {

    BeforeAll {
        $script:fx = New-Fixture
        New-AgedFile -Path (Join-Path $fx.Source 'UserA\gone.tif') -AgeDays 60 | Out-Null
        Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'; Force = $true
        } | Out-Null
    }

    AfterAll { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue }

    It 'deletes nothing while the quarantine grace period is still running' {
        $r = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Purge'; QuarantineDays = 30
            ReferenceTimeUtc = [datetime]::UtcNow
        }
        $r.Actioned | Should -Be 0
        Join-Path $fx.Quarantine 'UserA\gone.tif' | Should -Exist
    }

    It 'measures the grace period from the quarantine date, not LastWriteTime' {
        $r = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Purge'; QuarantineDays = 30
            ReferenceTimeUtc = [datetime]::UtcNow.AddDays(31)
        }
        $r.Actioned | Should -Be 1
        Join-Path $fx.Quarantine 'UserA\gone.tif' | Should -Not -Exist
    }

    It 'is idempotent once the files are gone' {
        $r = Invoke-Sweep @{
            Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Purge'; QuarantineDays = 30
            ReferenceTimeUtc = [datetime]::UtcNow.AddDays(31)
        }
        $r.Actioned | Should -Be 0
        $r.Errors   | Should -Be 0
    }
}

Describe 'Guard rails' {

    AfterEach { if ($script:fx) { Remove-Item -LiteralPath $script:fx.Base -Recurse -Force -ErrorAction SilentlyContinue } }

    It 'refuses to run when the source path lies inside the quarantine root' {
        $script:fx = New-Fixture
        $inner = Join-Path $fx.Quarantine 'Images'
        [void][System.IO.Directory]::CreateDirectory($inner)
        { Invoke-Sweep @{ Path = $inner; QuarantineRoot = $fx.Quarantine; Mode = 'Report' } } |
            Should -Throw -ExpectedMessage '*Refusing to run*'
    }

    It 'fails fast on a non-existent source path' {
        $script:fx = New-Fixture
        { Invoke-Sweep @{ Path = (Join-Path $fx.Base 'nope'); QuarantineRoot = $fx.Quarantine; Mode = 'Report' } } |
            Should -Throw -ExpectedMessage '*does not exist*'
    }

    It 'copes with an empty tree' {
        $script:fx = New-Fixture
        [void][System.IO.Directory]::CreateDirectory((Join-Path $fx.Source 'empty\nested'))
        $r = Invoke-Sweep @{ Path = $fx.Source; QuarantineRoot = $fx.Quarantine; Mode = 'Quarantine'; Force = $true }
        $r.FilesScanned | Should -Be 0
        $r.Errors       | Should -Be 0
    }
}
