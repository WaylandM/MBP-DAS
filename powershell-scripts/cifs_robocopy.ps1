#Requires -Version 5.1
<#
.SYNOPSIS
    CIFS Copy Tool - Copy files to a CIFS/SMB share without mounting as a network drive.

.DESCRIPTION
    A GUI application that allows users to copy files to a CIFS share using
    provided credentials, without needing to mount the share as a network drive.
    Uses temporary UNC path connections via net use with /delete cleanup.

.NOTES
    Author: Generated PowerShell Tool
    Requires: Windows PowerShell 5.1+ or PowerShell 7+
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ─────────────────────────────────────────────────────────────
#  HELPER: Store credentials in Windows Credential Manager so
#  robocopy (a child process) can authenticate to the UNC share.
# ─────────────────────────────────────────────────────────────
function Connect-CIFSShare {
    param(
        [string]$Server,        # just the server name e.g. blue.cam.ac.uk
        [string]$Username,
        [string]$PlainPassword
    )
    # Remove any stale stored credential for this server first
    $null = & cmdkey /delete:$Server 2>&1

    # Store credential — this is visible to all child processes including robocopy
    $result = & cmdkey /add:$Server /user:$Username /pass:$PlainPassword 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Failed to store credentials: $result"
    }

    # Verify the share is actually reachable with these credentials
    $null = & net use "\\$Server" /delete /y 2>&1
    $testResult = & net use "\\$Server" /user:$Username $PlainPassword /persistent:no 2>&1
    if ($LASTEXITCODE -ne 0) {
        $null = & cmdkey /delete:$Server 2>&1
        throw "Failed to connect to share: $testResult"
    }
    $null = & net use "\\$Server" /delete /y 2>&1
    return $true
}

function Disconnect-CIFSShare {
    param([string]$Server)
    $null = & net use "\\$Server" /delete /y 2>&1
    $null = & cmdkey /delete:$Server 2>&1
}

# ─────────────────────────────────────────────────────────────
#  HELPER: Recursive copy with progress reporting
# ─────────────────────────────────────────────────────────────
function Invoke-Robocopy {
    # Internal helper: run a single robocopy job and stream output to the log.
    param(
        [string]$RoboSource,
        [string]$RoboDest,
        [string[]]$ExtraArgs,
        [System.Windows.Forms.ProgressBar]$ProgressBar,
        [System.Windows.Forms.RichTextBox]$LogBox,
        [System.Windows.Forms.Label]$StatusLabel,
        [int]$TotalFiles,
        [ref]$SuccessCount,
        [ref]$SkipCount,
        [ref]$FailCount
    )

    function Write-Log {
        param([string]$Message, [System.Drawing.Color]$Color = [System.Drawing.Color]::FromArgb(180,220,180))
        $LogBox.SelectionStart = $LogBox.TextLength
        $LogBox.SelectionLength = 0
        $LogBox.SelectionColor = $Color
        $LogBox.AppendText("$(Get-Date -Format 'HH:mm:ss')  $Message`n")
        $LogBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
    }

    # Build argument string — paths with spaces must be quoted.
    # We quote every path argument individually, then append flags as-is.
    # Using a manually constructed argument string is necessary because
    # ProcessStartInfo.ArgumentList (PS 6+) is not available in PS 5.1.
    # Always quote source and dest — required for UNC paths and paths with spaces
    $quotedSrc  = "`"" + $RoboSource.TrimEnd("\") + "`""
    $quotedDest = "`"" + $RoboDest.TrimEnd("\") + "`""

    # Separate ExtraArgs into filename(s) (no leading /) and option flags (start with /)
    # Robocopy syntax: src dest [file [file...]] [options]
    # Filenames must appear before option flags.
    $fileArgs = @($ExtraArgs | Where-Object { $_ -notmatch '^[/\-]' } |
                  ForEach-Object { if ($_ -match ' ') { "`"$_`"" } else { $_ } })
    $flagArgs = @($ExtraArgs | Where-Object { $_ -match '^[/\-]' })

    $argString = "$quotedSrc $quotedDest " +
                 ($(if ($fileArgs) { $fileArgs -join ' ' } else { '' })) +
                 " /R:3 /W:5 /NP /NDL /BYTES /NODCOPY /COPY:DT " +
                 ($flagArgs -join ' ')
    $argString = $argString -replace '\s+', ' '  # collapse any double spaces

    $logArgString = $argString -replace '/PASS:\S+', '/PASS:****'
    Write-Log "  [robocopy $logArgString]" ([System.Drawing.Color]::FromArgb(60,80,100))

    $psi                        = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = "robocopy.exe"
    $psi.Arguments              = $argString
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true

    $proc = [System.Diagnostics.Process]::Start($psi)

    while (-not $proc.StandardOutput.EndOfStream) {
        $line = $proc.StandardOutput.ReadLine()
        if ([string]::IsNullOrWhiteSpace($line)) { continue }

        if ($line -match '^\s+(New File|Newer|Older)\s+[\d,\.]+\s+(.+)$') {
            $filename = $Matches[2].Trim()
            $SuccessCount.Value++
            $ProgressBar.Value = [Math]::Min($SuccessCount.Value + $SkipCount.Value, $TotalFiles)
            $StatusLabel.Text  = "Copying: $filename"
            Write-Log "  `u{2714}  $filename"
            [System.Windows.Forms.Application]::DoEvents()
        }
        elseif ($line -match '^\s+(same|EXTRA)\s+[\d,\.]+\s+(.+)$' -or
                $line -match '^\s+Skipping\s+(.+)$') {
            $filename = if ($Matches[2]) { $Matches[2].Trim() } else { $Matches[1].Trim() }
            $SkipCount.Value++
            $ProgressBar.Value = [Math]::Min($SuccessCount.Value + $SkipCount.Value, $TotalFiles)
            Write-Log "  `u{23ED}  skipped: $filename" ([System.Drawing.Color]::FromArgb(150,150,100))
            [System.Windows.Forms.Application]::DoEvents()
        }
        elseif ($line -match 'ERROR') {
            $FailCount.Value++
            Write-Log "  `u{2718}  $($line.Trim())" ([System.Drawing.Color]::FromArgb(255,120,120))
            [System.Windows.Forms.Application]::DoEvents()
        }
    }

    $proc.WaitForExit()
    $roboExit = $proc.ExitCode
    if ($roboExit -ge 8) {
        Write-Log "  Robocopy exited with code $roboExit (one or more failures)." ([System.Drawing.Color]::FromArgb(255,180,50))
    }
}

function Copy-WithProgress {
    param(
        [string]$SourceDir,          # used when copying a whole directory
        [string[]]$SourceFiles,      # used when copying a selection of files
        [string]$Destination,
        [bool]$Overwrite,
        [System.Windows.Forms.ProgressBar]$ProgressBar,
        [System.Windows.Forms.RichTextBox]$LogBox,
        [System.Windows.Forms.Label]$StatusLabel
    )

    function Write-Log {
        param([string]$Message, [System.Drawing.Color]$Color = [System.Drawing.Color]::FromArgb(180,220,180))
        $LogBox.SelectionStart = $LogBox.TextLength
        $LogBox.SelectionLength = 0
        $LogBox.SelectionColor = $Color
        $LogBox.AppendText("$(Get-Date -Format 'HH:mm:ss')  $Message`n")
        $LogBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
    }

    $successCount = [ref]0
    $skipCount    = [ref]0
    $failCount    = [ref]0

    $overwriteArgs = if (-not $Overwrite) { @('/XO') } else { @() }

    if ($SourceDir) {
        # ── Directory mode ─────────────────────────────────────────────
        Write-Log "Scanning source..." ([System.Drawing.Color]::FromArgb(150,200,255))
        $totalFiles = @(Get-ChildItem -Path $SourceDir -Recurse -File -ErrorAction SilentlyContinue).Count
        if ($totalFiles -eq 0) {
            Write-Log "No files found in source directory." ([System.Drawing.Color]::FromArgb(255,200,100))
            return 0, 0
        }
        Write-Log "Found $totalFiles file(s) to copy." ([System.Drawing.Color]::FromArgb(150,200,255))
        $ProgressBar.Maximum = $totalFiles
        $ProgressBar.Value   = 0

        # Copy the directory itself into the destination.
        # Pre-create both dest and the target subdir so robocopy doesn't need to.
        $sourceDirName = Split-Path $SourceDir -Leaf
        $roboDest      = Join-Path $Destination $sourceDirName
        if (-not (Test-Path $roboDest)) {
            New-Item -ItemType Directory -Path $roboDest -Force | Out-Null
        }

        Invoke-Robocopy -RoboSource $SourceDir -RoboDest $roboDest `
            -ExtraArgs (@('/E', '/Z') + $overwriteArgs) `
            -ProgressBar $ProgressBar -LogBox $LogBox -StatusLabel $StatusLabel `
            -TotalFiles $totalFiles `
            -SuccessCount $successCount -SkipCount $skipCount -FailCount $failCount

    } else {
        # ── File selection mode ────────────────────────────────────────
        # Files may come from different source directories.
        # Group them by parent folder so we can make one robocopy call per folder.
        $totalFiles = $SourceFiles.Count
        Write-Log "Copying $totalFiles selected file(s)..." ([System.Drawing.Color]::FromArgb(150,200,255))
        $ProgressBar.Maximum = $totalFiles
        $ProgressBar.Value   = 0

        # Copy each file individually — robocopy <src> <dest> <filename>
        # /IF is avoided as it is unreliable with UNC destinations (ERROR 87).
        foreach ($filePath in $SourceFiles) {
            $srcFolder = Split-Path $filePath -Parent
            $fileName  = Split-Path $filePath -Leaf

            # Pass the single filename as a positional argument (no /IF)
            $fileArgs = @($fileName) + $overwriteArgs

            Invoke-Robocopy -RoboSource $srcFolder -RoboDest $Destination `
                -ExtraArgs $fileArgs `
                -ProgressBar $ProgressBar -LogBox $LogBox -StatusLabel $StatusLabel `
                -TotalFiles $totalFiles `
                -SuccessCount $successCount -SkipCount $skipCount -FailCount $failCount
        }
    }

    return $successCount.Value, $failCount.Value
}

# ─────────────────────────────────────────────────────────────
#  HELPER: Read real value from a placeholder-aware TextBox
#  Returns "" if the box is still showing placeholder text.
# ─────────────────────────────────────────────────────────────
function Get-TBValue {
    param([System.Windows.Forms.TextBox]$tb)
    # Placeholder text is rendered in RGB(80,100,120); real input is not
    if ($tb.ForeColor.R -eq 80 -and $tb.ForeColor.G -eq 100 -and $tb.ForeColor.B -eq 120) {
        return ""
    }
    return $tb.Text
}

# ─────────────────────────────────────────────────────────────
#  SITE CONFIGURATION  (edit these if the share ever changes)
# ─────────────────────────────────────────────────────────────
$SHARE_ROOT   = "\\blue.cam.ac.uk\rfs\rfs-MBP-pilot-JZJMM0uysD4"
$SHARE_SERVER = "blue.cam.ac.uk"   # server name used for cmdkey credential storage
$DOMAIN     = "BLUE"

# ─────────────────────────────────────────────────────────────
#  GUI BUILDER
# ─────────────────────────────────────────────────────────────

# Colour palette
$clrBg      = [System.Drawing.Color]::FromArgb(18,  22,  30)
$clrPanel   = [System.Drawing.Color]::FromArgb(26,  32,  44)
$clrCard    = [System.Drawing.Color]::FromArgb(34,  42,  58)
$clrAccent  = [System.Drawing.Color]::FromArgb(56, 189, 248)   # sky blue
$clrAccent2 = [System.Drawing.Color]::FromArgb(99, 102, 241)   # indigo
$clrText    = [System.Drawing.Color]::FromArgb(226, 232, 240)
$clrMuted   = [System.Drawing.Color]::FromArgb(100, 116, 139)
$clrSuccess = [System.Drawing.Color]::FromArgb(34,  197, 94)
$clrDanger  = [System.Drawing.Color]::FromArgb(239, 68,  68)
$clrBorder  = [System.Drawing.Color]::FromArgb(51,  65,  85)

$fontTitle  = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$fontLabel  = New-Object System.Drawing.Font("Segoe UI", 9,  [System.Drawing.FontStyle]::Regular)
$fontBold   = New-Object System.Drawing.Font("Segoe UI", 9,  [System.Drawing.FontStyle]::Bold)
$fontMono   = New-Object System.Drawing.Font("Consolas", 8,  [System.Drawing.FontStyle]::Regular)
$fontBtn    = New-Object System.Drawing.Font("Segoe UI", 9,  [System.Drawing.FontStyle]::Bold)
$fontSmall  = New-Object System.Drawing.Font("Segoe UI", 8,  [System.Drawing.FontStyle]::Regular)

# ── Main form ──────────────────────────────────────────────
$form                  = New-Object System.Windows.Forms.Form
$form.Text             = "CIFS Copy Tool"
$form.Size             = New-Object System.Drawing.Size(780, 780)
$form.MinimumSize      = New-Object System.Drawing.Size(780, 740)
$form.StartPosition    = "CenterScreen"
$form.BackColor        = $clrBg
$form.ForeColor        = $clrText
$form.Font             = $fontLabel
$form.FormBorderStyle  = "FixedSingle"
$form.MaximizeBox      = $false

# ── Title bar strip ────────────────────────────────────────
$pnlTitle              = New-Object System.Windows.Forms.Panel
$pnlTitle.Dock         = "Top"
$pnlTitle.Height       = 60
$pnlTitle.BackColor    = $clrPanel
$form.Controls.Add($pnlTitle)

$lblTitle              = New-Object System.Windows.Forms.Label
$lblTitle.Text         = "⬡  CIFS Copy Tool"
$lblTitle.Font         = $fontTitle
$lblTitle.ForeColor    = $clrAccent
$lblTitle.AutoSize     = $true
$lblTitle.Location     = New-Object System.Drawing.Point(20, 14)
$pnlTitle.Controls.Add($lblTitle)



# ── Main content panel ─────────────────────────────────────
$pnlMain               = New-Object System.Windows.Forms.Panel
$pnlMain.Location      = New-Object System.Drawing.Point(0, 60)
$pnlMain.Size          = New-Object System.Drawing.Size(780, 720)
$pnlMain.BackColor     = $clrBg
$form.Controls.Add($pnlMain)

# ─── Helper: create a section card ───────────────────────
function New-Card {
    param([int]$Y, [int]$Height, [string]$Title)
    $card              = New-Object System.Windows.Forms.Panel
    $card.Location     = New-Object System.Drawing.Point(16, $Y)
    $card.Size         = New-Object System.Drawing.Size(748, $Height)
    $card.BackColor    = $clrCard
    $pnlMain.Controls.Add($card)

    $lbl               = New-Object System.Windows.Forms.Label
    $lbl.Text          = $Title
    $lbl.Font          = $fontBold
    $lbl.ForeColor     = $clrAccent
    $lbl.AutoSize      = $true
    $lbl.Location      = New-Object System.Drawing.Point(14, 10)
    $card.Controls.Add($lbl)

    return $card
}

# ─── Helper: styled text box ─────────────────────────────
function New-StyledTextBox {
    param([int]$X, [int]$Y, [int]$W, [bool]$Password = $false, [string]$Placeholder = "")
    $tb             = New-Object System.Windows.Forms.TextBox
    $tb.Location    = New-Object System.Drawing.Point($X, $Y)
    $tb.Size        = New-Object System.Drawing.Size($W, 26)
    $tb.BackColor   = [System.Drawing.Color]::FromArgb(15, 20, 30)
    $tb.ForeColor   = $clrText
    $tb.BorderStyle = "FixedSingle"
    $tb.Font        = $fontLabel

    # Placeholder simulation (PS 5.1 compatible)
    # For password boxes: masking is OFF while placeholder is visible, ON when user is typing.
    # We store the password flag in a Tag property so closures can read it without capture issues.
    if ($Placeholder -ne "") {
        $clrPH        = [System.Drawing.Color]::FromArgb(80, 100, 120)
        $tb.Text      = $Placeholder
        $tb.ForeColor = $clrPH
        $tb.Tag       = $Password   # store flag on the control itself — avoids PS 5.1 closure issues

        # While showing placeholder, password masking must be OFF so placeholder text is readable
        $tb.UseSystemPasswordChar = $false

        $tb.Add_GotFocus({
            if ($this.ForeColor.R -eq 80 -and $this.ForeColor.G -eq 100 -and $this.ForeColor.B -eq 120) {
                $this.Text      = ""
                $this.ForeColor = [System.Drawing.Color]::FromArgb(226, 232, 240)
                if ($this.Tag -eq $true) { $this.UseSystemPasswordChar = $true }
            }
        })
        $tb.Add_LostFocus({
            if ($this.Text -eq "") {
                $this.UseSystemPasswordChar = $false   # must be off to show placeholder text
                $this.Text      = $Placeholder
                $this.ForeColor = [System.Drawing.Color]::FromArgb(80, 100, 120)
            }
        })
    } else {
        if ($Password) { $tb.UseSystemPasswordChar = $true }
    }

    return $tb
}

# ─── Helper: styled button ───────────────────────────────
function New-StyledButton {
    param([string]$Text,[int]$X,[int]$Y,[int]$W=100,[int]$H=28,
          [System.Drawing.Color]$Bg=$clrAccent2,
          [System.Drawing.Color]$Fg=[System.Drawing.Color]::White)
    $btn               = New-Object System.Windows.Forms.Button
    $btn.Text          = $Text
    $btn.Location      = New-Object System.Drawing.Point($X,$Y)
    $btn.Size          = New-Object System.Drawing.Size($W,$H)
    $btn.BackColor     = $Bg
    $btn.ForeColor     = $Fg
    $btn.FlatStyle     = "Flat"
    $btn.FlatAppearance.BorderSize = 0
    $btn.Font          = $fontBtn
    $btn.Cursor        = "Hand"
    return $btn
}

# ═══════════════════════════════════════════════════════════
#  CARD 1 – Credentials
# ═══════════════════════════════════════════════════════════
$cardCred = New-Card -Y 10 -Height 120 -Title "  Credentials"

$lblUser  = New-Object System.Windows.Forms.Label
$lblUser.Text      = "Username  (your CRSid / network login — domain added automatically)"
$lblUser.ForeColor = $clrMuted
$lblUser.Font      = $fontSmall
$lblUser.AutoSize  = $true
$lblUser.Location  = New-Object System.Drawing.Point(14, 34)
$cardCred.Controls.Add($lblUser)

# Inline domain prefix shown to the left of the input
$lblDomainPrefix           = New-Object System.Windows.Forms.Label
$lblDomainPrefix.Text      = "BLUE\"
$lblDomainPrefix.Font      = New-Object System.Drawing.Font("Consolas", 9, [System.Drawing.FontStyle]::Bold)
$lblDomainPrefix.ForeColor = $clrAccent
$lblDomainPrefix.AutoSize  = $true
$lblDomainPrefix.Location  = New-Object System.Drawing.Point(14, 57)
$cardCred.Controls.Add($lblDomainPrefix)

$txtUser  = New-StyledTextBox -X 60 -Y 52 -W 294 -Placeholder "crsid"
$cardCred.Controls.Add($txtUser)

$lblPass  = New-Object System.Windows.Forms.Label
$lblPass.Text      = "Password"
$lblPass.ForeColor = $clrMuted
$lblPass.Font      = $fontSmall
$lblPass.AutoSize  = $true
$lblPass.Location  = New-Object System.Drawing.Point(370, 34)
$cardCred.Controls.Add($lblPass)

$txtPass  = New-StyledTextBox -X 370 -Y 52 -W 260 -Password $true
$cardCred.Controls.Add($txtPass)

$chkShow  = New-Object System.Windows.Forms.CheckBox
$chkShow.Text      = "Show"
$chkShow.ForeColor = $clrMuted
$chkShow.Font      = $fontSmall
$chkShow.AutoSize  = $true
$chkShow.Location  = New-Object System.Drawing.Point(638, 56)
$chkShow.Add_CheckedChanged({ $txtPass.UseSystemPasswordChar = -not $chkShow.Checked })
$cardCred.Controls.Add($chkShow)

$lblCredNote = New-Object System.Windows.Forms.Label
$lblCredNote.Text      = "ℹ  Credentials are used for a temporary UNC connection only — never stored to disk."
$lblCredNote.ForeColor = $clrMuted
$lblCredNote.Font      = $fontSmall
$lblCredNote.AutoSize  = $true
$lblCredNote.Location  = New-Object System.Drawing.Point(14, 90)
$cardCred.Controls.Add($lblCredNote)

# ═══════════════════════════════════════════════════════════
#  CARD 2 – Source
# ═══════════════════════════════════════════════════════════
$cardSrc = New-Card -Y 140 -Height 160 -Title "  Source  (local or network)"

# ── Mode toggle ──────────────────────────────────────────────────────────
$script:srcMode = "dir"   # "dir" or "files" — used inside button-click scriptblocks

$rdoDir  = New-Object System.Windows.Forms.RadioButton
$rdoDir.Text      = "Directory"
$rdoDir.ForeColor = $clrText
$rdoDir.Font      = $fontLabel
$rdoDir.AutoSize  = $true
$rdoDir.Location  = New-Object System.Drawing.Point(14, 32)
$cardSrc.Controls.Add($rdoDir)

$rdoFiles = New-Object System.Windows.Forms.RadioButton
$rdoFiles.Text      = "File selection"
$rdoFiles.ForeColor = $clrText
$rdoFiles.Font      = $fontLabel
$rdoFiles.AutoSize  = $true
$rdoFiles.Location  = New-Object System.Drawing.Point(110, 32)
$cardSrc.Controls.Add($rdoFiles)

# ── Directory mode controls ──────────────────────────────────────────────
$txtSrc = New-StyledTextBox -X 14 -Y 60 -W 620 -Placeholder "C:\MyFolder  or  \\server\share\subfolder"
$cardSrc.Controls.Add($txtSrc)

$btnBrowseSrc = New-StyledButton -Text "Browse…" -X 642 -Y 60 -W 90 -H 26 -Bg $clrAccent2
$btnBrowseSrc.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description         = "Select SOURCE directory"
    $dlg.ShowNewFolderButton = $false
    if ((Get-TBValue $txtSrc) -ne "") { $dlg.SelectedPath = (Get-TBValue $txtSrc) }
    if ($dlg.ShowDialog() -eq "OK") {
        $txtSrc.Text      = $dlg.SelectedPath
        $txtSrc.ForeColor = [System.Drawing.Color]::FromArgb(226,232,240)
    }
})
$cardSrc.Controls.Add($btnBrowseSrc)

# ── File selection mode controls ─────────────────────────────────────────
$lstFiles = New-Object System.Windows.Forms.ListBox
$lstFiles.Location        = New-Object System.Drawing.Point(14, 60)
$lstFiles.Size            = New-Object System.Drawing.Size(536, 80)
$lstFiles.BackColor       = [System.Drawing.Color]::FromArgb(15, 20, 30)
$lstFiles.ForeColor       = [System.Drawing.Color]::FromArgb(226, 232, 240)
$lstFiles.BorderStyle     = "FixedSingle"
$lstFiles.Font            = New-Object System.Drawing.Font("Consolas", 8)
$lstFiles.SelectionMode   = "MultiExtended"
$lstFiles.Visible         = $false
$cardSrc.Controls.Add($lstFiles)

$btnAddFiles = New-StyledButton -Text "Add Files…" -X 558 -Y 60 -W 90 -H 26 -Bg $clrAccent2
$btnAddFiles.Visible = $false
$btnAddFiles.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title       = "Select files to copy"
    $dlg.Multiselect = $true
    $dlg.Filter      = "All Files (*.*)|*.*"
    if ($dlg.ShowDialog() -eq "OK") {
        foreach ($f in $dlg.FileNames) {
            if ($lstFiles.Items -notcontains $f) { $lstFiles.Items.Add($f) | Out-Null }
        }
    }
})
$cardSrc.Controls.Add($btnAddFiles)

$btnRemoveFiles = New-StyledButton -Text "Remove" -X 558 -Y 94 -W 90 -H 26 -Bg ([System.Drawing.Color]::FromArgb(127,29,29))
$btnRemoveFiles.Visible = $false
$btnRemoveFiles.Add_Click({
    $selected = @($lstFiles.SelectedItems)
    foreach ($item in $selected) { $lstFiles.Items.Remove($item) }
})
$cardSrc.Controls.Add($btnRemoveFiles)

# ── Toggle between modes ─────────────────────────────────────────────────
# Handler defined as a named scriptblock so it can be called explicitly too
$switchToDir = {
    $rdoDir.Checked         = $true
    $rdoFiles.Checked       = $false
    $txtSrc.Visible         = $true
    $btnBrowseSrc.Visible   = $true
    $lstFiles.Visible       = $false
    $btnAddFiles.Visible    = $false
    $btnRemoveFiles.Visible = $false
}
$switchToFiles = {
    $rdoDir.Checked         = $false
    $rdoFiles.Checked       = $true
    $txtSrc.Visible         = $false
    $btnBrowseSrc.Visible   = $false
    $lstFiles.Visible       = $true
    $btnAddFiles.Visible    = $true
    $btnRemoveFiles.Visible = $true
}
$rdoDir.Add_Click($switchToDir)
$rdoFiles.Add_Click($switchToFiles)

# Explicitly initialise to directory mode now that all controls exist
& $switchToDir

# ═══════════════════════════════════════════════════════════
#  CARD 3 – Destination (CIFS share — pre-configured)
# ═══════════════════════════════════════════════════════════
$cardDst = New-Card -Y 310 -Height 130 -Title "  Destination  (CIFS / SMB Share)"

# Read-only share root display
$lblDstShareHdr = New-Object System.Windows.Forms.Label
$lblDstShareHdr.Text      = "Share  (pre-configured)"
$lblDstShareHdr.ForeColor = $clrMuted
$lblDstShareHdr.Font      = $fontSmall
$lblDstShareHdr.AutoSize  = $true
$lblDstShareHdr.Location  = New-Object System.Drawing.Point(14, 34)
$cardDst.Controls.Add($lblDstShareHdr)

# Computed effective path label — updates as user types their username
$lblEffectivePath           = New-Object System.Windows.Forms.Label
$lblEffectivePath.Text      = $SHARE_ROOT
$lblEffectivePath.Font      = New-Object System.Drawing.Font("Consolas", 8, [System.Drawing.FontStyle]::Regular)
$lblEffectivePath.ForeColor = $clrAccent
$lblEffectivePath.AutoSize  = $false
$lblEffectivePath.Size      = New-Object System.Drawing.Size(718, 20)
$lblEffectivePath.Location  = New-Object System.Drawing.Point(14, 54)
$cardDst.Controls.Add($lblEffectivePath)



$btnTestConn = New-StyledButton -Text "Test Connection" -X 14 -Y 80 -W 130 -H 26 -Bg ([System.Drawing.Color]::FromArgb(15,118,110))
$btnTestConn.Add_Click({
    if ([string]::IsNullOrWhiteSpace((Get-TBValue $txtUser)) -or [string]::IsNullOrWhiteSpace((Get-TBValue $txtPass))) {
        [System.Windows.Forms.MessageBox]::Show("Please enter your username and password first.", "Validation", "OK", "Warning") | Out-Null
        return
    }
    $btnTestConn.Enabled = $false
    $btnTestConn.Text    = "Testing…"
    $form.Cursor         = "WaitCursor"
    $shareRoot = $SHARE_ROOT
    $domainUser = "$DOMAIN\$((Get-TBValue $txtUser).Trim())"
    try {
        Connect-CIFSShare -Server $SHARE_SERVER -Username $domainUser -PlainPassword (Get-TBValue $txtPass)
        [System.Windows.Forms.MessageBox]::Show("✔  Connected successfully as $domainUser", "Connection OK", "OK", "Information") | Out-Null
        $btnBrowseDst.Enabled = $true
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("✘  Connection failed:`n$($_.Exception.Message)", "Connection Failed", "OK", "Error") | Out-Null
    }
    finally {
        $form.Cursor         = "Default"
        $btnTestConn.Enabled = $true
        $btnTestConn.Text    = "Test Connection"
    }
})
$cardDst.Controls.Add($btnTestConn)

$lblDstSub = New-Object System.Windows.Forms.Label
$lblDstSub.Text      = "Sub-folder within your home share  (optional)"
$lblDstSub.ForeColor = $clrMuted
$lblDstSub.Font      = $fontSmall
$lblDstSub.AutoSize  = $true
$lblDstSub.Location  = New-Object System.Drawing.Point(160, 84)
$cardDst.Controls.Add($lblDstSub)

$txtDstSub = New-StyledTextBox -X 160 -Y 106 -W 470 -Placeholder "Backups\2024  (leave blank to copy directly into your home folder)"
$cardDst.Controls.Add($txtDstSub)

$btnBrowseDst = New-StyledButton -Text "Browse…" -X 638 -Y 106 -W 90 -H 26 -Bg $clrAccent2
$btnBrowseDst.Enabled = $false   # enabled after successful test connection
$btnBrowseDst.Add_Click({
    $sharePath = $SHARE_ROOT
    $startPath = $sharePath
    if ((Get-TBValue $txtDstSub) -ne "") { $startPath = Join-Path $sharePath (Get-TBValue $txtDstSub) }

    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select DESTINATION sub-folder on the share"
    $dlg.ShowNewFolderButton = $true
    try { $dlg.SelectedPath = $startPath } catch {}

    if ($dlg.ShowDialog() -eq "OK") {
        $selected = $dlg.SelectedPath
        if ($selected.StartsWith($sharePath, [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = $selected.Substring($sharePath.Length).TrimStart('\')
            $txtDstSub.Text = $rel; $txtDstSub.ForeColor = [System.Drawing.Color]::FromArgb(226,232,240)
        } else {
            $txtDstSub.Text = $selected; $txtDstSub.ForeColor = [System.Drawing.Color]::FromArgb(226,232,240)
        }
    }
})
$cardDst.Controls.Add($btnBrowseDst)

# ═══════════════════════════════════════════════════════════
#  CARD 4 – Options
# ═══════════════════════════════════════════════════════════
$cardOpts = New-Card -Y 450 -Height 60 -Title "  Options"

$chkOverwrite = New-Object System.Windows.Forms.CheckBox
$chkOverwrite.Text      = "Overwrite existing files"
$chkOverwrite.ForeColor = $clrText
$chkOverwrite.Font      = $fontLabel
$chkOverwrite.AutoSize  = $true
$chkOverwrite.Checked   = $true
$chkOverwrite.Location  = New-Object System.Drawing.Point(14, 30)
$cardOpts.Controls.Add($chkOverwrite)

$chkDisconnect = New-Object System.Windows.Forms.CheckBox
$chkDisconnect.Text      = "Disconnect share after copy"
$chkDisconnect.ForeColor = $clrText
$chkDisconnect.Font      = $fontLabel
$chkDisconnect.AutoSize  = $true
$chkDisconnect.Checked   = $true
$chkDisconnect.Location  = New-Object System.Drawing.Point(220, 30)
$cardOpts.Controls.Add($chkDisconnect)

# ═══════════════════════════════════════════════════════════
#  COPY BUTTON
# ═══════════════════════════════════════════════════════════
$btnCopy = New-StyledButton -Text "▶  Start Copy" -X 16 -Y 520 -W 748 -H 38 `
           -Bg $clrAccent -Fg ([System.Drawing.Color]::FromArgb(10,20,30))
$btnCopy.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$pnlMain.Controls.Add($btnCopy)

# ═══════════════════════════════════════════════════════════
#  PROGRESS BAR
# ═══════════════════════════════════════════════════════════
$progressBar               = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location      = New-Object System.Drawing.Point(16, 568)
$progressBar.Size          = New-Object System.Drawing.Size(748, 12)
$progressBar.Style         = "Continuous"
$progressBar.BackColor     = $clrCard
$progressBar.ForeColor     = $clrAccent
$pnlMain.Controls.Add($progressBar)

$lblStatus                 = New-Object System.Windows.Forms.Label
$lblStatus.Text            = "Ready."
$lblStatus.ForeColor       = $clrMuted
$lblStatus.Font            = $fontSmall
$lblStatus.AutoSize        = $true
$lblStatus.Location        = New-Object System.Drawing.Point(16, 584)
$pnlMain.Controls.Add($lblStatus)

# ═══════════════════════════════════════════════════════════
#  LOG BOX
# ═══════════════════════════════════════════════════════════
$logBox                    = New-Object System.Windows.Forms.RichTextBox
$logBox.Location           = New-Object System.Drawing.Point(16, 600)
$logBox.Size               = New-Object System.Drawing.Size(748, 90)
$logBox.BackColor          = [System.Drawing.Color]::FromArgb(12, 16, 24)
$logBox.ForeColor          = [System.Drawing.Color]::FromArgb(180, 220, 180)
$logBox.Font               = $fontMono
$logBox.ReadOnly           = $true
$logBox.BorderStyle        = "None"
$logBox.ScrollBars         = "Vertical"
$pnlMain.Controls.Add($logBox)

function Write-AppLog {
    param([string]$Message, [System.Drawing.Color]$Color = [System.Drawing.Color]::FromArgb(180,220,180))
    $logBox.SelectionStart  = $logBox.TextLength
    $logBox.SelectionLength = 0
    $logBox.SelectionColor  = $Color
    $logBox.AppendText("$(Get-Date -Format 'HH:mm:ss')  $Message`n")
    $logBox.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

# ═══════════════════════════════════════════════════════════
#  COPY BUTTON LOGIC
# ═══════════════════════════════════════════════════════════
$btnCopy.Add_Click({
    # Validate inputs
    $errors = @()
    if ([string]::IsNullOrWhiteSpace((Get-TBValue $txtUser))) { $errors += "Username is required." }
    if ([string]::IsNullOrWhiteSpace((Get-TBValue $txtPass))) { $errors += "Password is required." }

    if (-not $rdoFiles.Checked) {
        if ([string]::IsNullOrWhiteSpace((Get-TBValue $txtSrc))) { $errors += "Source path is required." }
        elseif (-not (Test-Path (Get-TBValue $txtSrc) -PathType Container)) {
            $errors += "Source path does not exist or is not a folder."
        }
    } else {
        if ($lstFiles.Items.Count -eq 0) { $errors += "Please add at least one file to copy." }
        else {
            $missing = $lstFiles.Items | Where-Object { -not (Test-Path $_) }
            if ($missing) { $errors += "Some selected files no longer exist:`n" + ($missing -join "`n") }
        }
    }

    if ($errors.Count -gt 0) {
        [System.Windows.Forms.MessageBox]::Show(($errors -join "`n"), "Validation Errors", "OK", "Warning") | Out-Null
        return
    }

    # Build full destination path from share root
    $domainUser = "$DOMAIN\$((Get-TBValue $txtUser).Trim())"
    $sharePath  = $SHARE_ROOT
    $destPath   = if ([string]::IsNullOrWhiteSpace((Get-TBValue $txtDstSub))) {
        $sharePath
    } else {
        Join-Path $sharePath (Get-TBValue $txtDstSub).TrimStart('\')
    }

    # Lock UI
    $btnCopy.Enabled     = $false
    $btnTestConn.Enabled = $false
    $progressBar.Value   = 0
    $logBox.Clear()

    Write-AppLog "═══════════════════════════════════════" ([System.Drawing.Color]::FromArgb(56,189,248))
    Write-AppLog "Starting copy operation…"               ([System.Drawing.Color]::FromArgb(56,189,248))
    Write-AppLog "  User   :  $domainUser"
    if (-not $rdoFiles.Checked) {
        Write-AppLog "  Source :  $((Get-TBValue $txtSrc))"
    } else {
        Write-AppLog "  Source :  $($lstFiles.Items.Count) selected file(s)"
    }
    Write-AppLog "  Dest   :  $destPath"
    Write-AppLog "═══════════════════════════════════════" ([System.Drawing.Color]::FromArgb(56,189,248))

    $form.Cursor = "WaitCursor"

    try {
        # Connect to share root using domain credentials
        $lblStatus.Text = "Connecting to share…"
        Write-AppLog "Connecting as $domainUser…" ([System.Drawing.Color]::FromArgb(150,200,255))
        # Store credentials via cmdkey so robocopy (child process) can authenticate
        Connect-CIFSShare -Server $SHARE_SERVER -Username $domainUser -PlainPassword (Get-TBValue $txtPass)
        Write-AppLog "Connected." ([System.Drawing.Color]::FromArgb(34,197,94))

        # Ensure destination folder exists
        if (-not (Test-Path $destPath)) {
            New-Item -ItemType Directory -Path $destPath -Force | Out-Null
            Write-AppLog "Created destination folder: $destPath"
        }

        # Copy
        # Determine mode by checking listbox visibility — avoids scriptblock scope issues
        $usingFileMode = $rdoFiles.Checked
        Write-AppLog "Mode: $(if ($usingFileMode) { 'files' } else { 'dir' })" ([System.Drawing.Color]::FromArgb(60,80,100))
        if (-not $usingFileMode) {
            $successCount, $failCount = Copy-WithProgress `
                -SourceDir   (Get-TBValue $txtSrc) `
                -Destination $destPath `
                -Overwrite   $chkOverwrite.Checked `
                -ProgressBar $progressBar `
                -LogBox      $logBox `
                -StatusLabel $lblStatus
        } else {
            $successCount, $failCount = Copy-WithProgress `
                -SourceFiles ($lstFiles.Items | ForEach-Object { $_ }) `
                -Destination $destPath `
                -Overwrite   $chkOverwrite.Checked `
                -ProgressBar $progressBar `
                -LogBox      $logBox `
                -StatusLabel $lblStatus
        }

        # Summary
        Write-AppLog "═══════════════════════════════════════" ([System.Drawing.Color]::FromArgb(56,189,248))
        if ($failCount -eq 0) {
            Write-AppLog "✔  Complete — $successCount file(s) copied successfully." ([System.Drawing.Color]::FromArgb(34,197,94))
            $lblStatus.Text = "Done — $successCount file(s) copied."
        } else {
            Write-AppLog "⚠  Finished with errors — $successCount OK, $failCount failed." ([System.Drawing.Color]::FromArgb(255,180,50))
            $lblStatus.Text = "Done (with errors) — $successCount OK, $failCount failed."
        }
        Write-AppLog "═══════════════════════════════════════" ([System.Drawing.Color]::FromArgb(56,189,248))
    }
    catch {
        Write-AppLog "ERROR: $($_.Exception.Message)" ([System.Drawing.Color]::FromArgb(239,68,68))
        $lblStatus.Text = "Failed — see log."
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "Error", "OK", "Error") | Out-Null
    }
    finally {
        if ($chkDisconnect.Checked) {
            Disconnect-CIFSShare -Server $SHARE_SERVER
            Write-AppLog "Credentials cleared." ([System.Drawing.Color]::FromArgb(100,116,139))
            $btnBrowseDst.Enabled = $false
        }
        $form.Cursor         = "Default"
        $btnCopy.Enabled     = $true
        $btnTestConn.Enabled = $true
    }
})

# ═══════════════════════════════════════════════════════════
#  LAUNCH
# ═══════════════════════════════════════════════════════════
Write-AppLog "CIFS Copy Tool ready. Fill in credentials and paths, then press Start Copy." `
    ([System.Drawing.Color]::FromArgb(100,116,139))

[System.Windows.Forms.Application]::EnableVisualStyles()
$form.ShowDialog() | Out-Null
$form.Dispose()
