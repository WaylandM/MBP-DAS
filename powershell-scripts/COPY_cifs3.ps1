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
#  HELPER: Connect to CIFS share using credentials (no mount)
# ─────────────────────────────────────────────────────────────
function Connect-CIFSShare {
    param(
        [string]$SharePath,
        [string]$Username,
        [System.Security.SecureString]$SecurePassword
    )

    # Convert SecureString to plain text for net use
    $BSTR = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecurePassword)
    $PlainPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
    [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)

    # Disconnect any existing connection to this share first
    $null = & net use "$SharePath" /delete /y 2>&1

    # Connect without mounting (no drive letter)
    $result = & net use "$SharePath" $PlainPassword /user:$Username /persistent:no 2>&1
    $PlainPassword = $null

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to connect to share: $result"
    }

    return $true
}

function Disconnect-CIFSShare {
    param([string]$SharePath)
    # Check whether a connection to this path actually exists before trying to delete it
    $connections = & net use 2>&1
    $connected = $connections | Where-Object { $_ -match [regex]::Escape($SharePath) }
    if ($connected) {
        $result = & net use "$SharePath" /delete /y 2>&1
        if ($LASTEXITCODE -ne 0) {
            # Fall back: try disconnecting all connections to the server
            $server = ($SharePath -split '\')[2]
            $null = & net use "\\$server" /delete /y 2>&1
        }
        return $true
    }
    return $false   # was not connected — nothing to do
}

# ─────────────────────────────────────────────────────────────
#  HELPER: Recursive copy with progress reporting
# ─────────────────────────────────────────────────────────────
function Copy-WithProgress {
    param(
        [string]$Source,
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

    # Gather all files first for accurate progress
    Write-Log "Scanning source..." ([System.Drawing.Color]::FromArgb(150,200,255))
    $allFiles = @(Get-ChildItem -Path $Source -Recurse -File -ErrorAction SilentlyContinue)
    $totalFiles = $allFiles.Count

    if ($totalFiles -eq 0) {
        Write-Log "No files found in source path." ([System.Drawing.Color]::FromArgb(255,200,100))
        return 0, 0
    }

    Write-Log "Found $totalFiles file(s) to copy." ([System.Drawing.Color]::FromArgb(150,200,255))

    $ProgressBar.Maximum = $totalFiles
    $ProgressBar.Value = 0

    $successCount = 0
    $failCount    = 0
    $index        = 0

    foreach ($file in $allFiles) {
        $index++
        $sourceDirName = Split-Path $Source -Leaf
        $relativePath  = $file.FullName.Substring($Source.TrimEnd('\').Length).TrimStart('\')
        $destFile      = Join-Path $Destination (Join-Path $sourceDirName $relativePath)
        $destDir      = Split-Path $destFile -Parent

        $StatusLabel.Text = "Copying: $relativePath"
        [System.Windows.Forms.Application]::DoEvents()

        try {
            if (-not (Test-Path $destDir)) {
                New-Item -ItemType Directory -Path $destDir -Force | Out-Null
            }
            if (-not $Overwrite -and (Test-Path $destFile)) {
                Write-Log "  ⏭  skipped (exists): $relativePath" ([System.Drawing.Color]::FromArgb(150,150,100))
                $successCount++
            } else {
                Copy-Item -Path $file.FullName -Destination $destFile -Force -ErrorAction Stop
                Write-Log "  ✔  $relativePath"
            }
            $successCount++
        }
        catch {
            Write-Log "  ✘  $relativePath  →  $($_.Exception.Message)" ([System.Drawing.Color]::FromArgb(255,120,120))
            $failCount++
        }

        $ProgressBar.Value = [Math]::Min($index, $ProgressBar.Maximum)
        [System.Windows.Forms.Application]::DoEvents()
    }

    return $successCount, $failCount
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
$SHARE_ROOT = "\\blue.cam.ac.uk\rfs\rfs-MBP-pilot-JZJMM0uysD4"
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
$form.Size             = New-Object System.Drawing.Size(780, 720)
$form.MinimumSize      = New-Object System.Drawing.Size(780, 680)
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
$pnlMain.Size          = New-Object System.Drawing.Size(780, 660)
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
$cardSrc = New-Card -Y 140 -Height 100 -Title "  Source Directory  (local or network)"

$lblSrc  = New-Object System.Windows.Forms.Label
$lblSrc.Text      = "Path to the folder you want to copy FROM"
$lblSrc.ForeColor = $clrMuted
$lblSrc.Font      = $fontSmall
$lblSrc.AutoSize  = $true
$lblSrc.Location  = New-Object System.Drawing.Point(14, 34)
$cardSrc.Controls.Add($lblSrc)

$txtSrc = New-StyledTextBox -X 14 -Y 54 -W 620 -Placeholder "C:\MyFolder  or  \\server\share\subfolder"
$cardSrc.Controls.Add($txtSrc)

$btnBrowseSrc = New-StyledButton -Text "Browse…" -X 642 -Y 54 -W 90 -H 26 -Bg $clrAccent2
$btnBrowseSrc.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description  = "Select SOURCE directory"
    $dlg.ShowNewFolderButton = $false
    if ((Get-TBValue $txtSrc) -ne "") { $dlg.SelectedPath = (Get-TBValue $txtSrc) }
    if ($dlg.ShowDialog() -eq "OK") { $txtSrc.Text = $dlg.SelectedPath; $txtSrc.ForeColor = [System.Drawing.Color]::FromArgb(226,232,240) }
})
$cardSrc.Controls.Add($btnBrowseSrc)

# ═══════════════════════════════════════════════════════════
#  CARD 3 – Destination (CIFS share — pre-configured)
# ═══════════════════════════════════════════════════════════
$cardDst = New-Card -Y 250 -Height 130 -Title "  Destination  (CIFS / SMB Share)"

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
        $secPass = ConvertTo-SecureString (Get-TBValue $txtPass) -AsPlainText -Force
        Connect-CIFSShare -SharePath $shareRoot -Username $domainUser -SecurePassword $secPass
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
$cardOpts = New-Card -Y 390 -Height 60 -Title "  Options"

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
$btnCopy = New-StyledButton -Text "▶  Start Copy" -X 16 -Y 460 -W 748 -H 38 `
           -Bg $clrAccent -Fg ([System.Drawing.Color]::FromArgb(10,20,30))
$btnCopy.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$pnlMain.Controls.Add($btnCopy)

# ═══════════════════════════════════════════════════════════
#  PROGRESS BAR
# ═══════════════════════════════════════════════════════════
$progressBar               = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location      = New-Object System.Drawing.Point(16, 508)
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
$lblStatus.Location        = New-Object System.Drawing.Point(16, 524)
$pnlMain.Controls.Add($lblStatus)

# ═══════════════════════════════════════════════════════════
#  LOG BOX
# ═══════════════════════════════════════════════════════════
$logBox                    = New-Object System.Windows.Forms.RichTextBox
$logBox.Location           = New-Object System.Drawing.Point(16, 546)
$logBox.Size               = New-Object System.Drawing.Size(748, 105)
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
    if ([string]::IsNullOrWhiteSpace((Get-TBValue $txtSrc)))  { $errors += "Source path is required." }

    if (-not (Test-Path (Get-TBValue $txtSrc) -PathType Container)) {
        $errors += "Source path does not exist or is not a folder."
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
    Write-AppLog "  Source :  $((Get-TBValue $txtSrc))"
    Write-AppLog "  Dest   :  $destPath"
    Write-AppLog "═══════════════════════════════════════" ([System.Drawing.Color]::FromArgb(56,189,248))

    $form.Cursor = "WaitCursor"

    try {
        # Connect to share root using domain credentials
        $lblStatus.Text = "Connecting to share…"
        Write-AppLog "Connecting as $domainUser…" ([System.Drawing.Color]::FromArgb(150,200,255))
        $secPass = ConvertTo-SecureString (Get-TBValue $txtPass) -AsPlainText -Force
        Connect-CIFSShare -SharePath $SHARE_ROOT -Username $domainUser -SecurePassword $secPass
        Write-AppLog "Connected." ([System.Drawing.Color]::FromArgb(34,197,94))

        # Ensure destination folder exists
        if (-not (Test-Path $destPath)) {
            New-Item -ItemType Directory -Path $destPath -Force | Out-Null
            Write-AppLog "Created destination folder: $destPath"
        }

        # Copy
        $successCount, $failCount = Copy-WithProgress `
            -Source      (Get-TBValue $txtSrc) `
            -Destination $destPath `
            -Overwrite   $chkOverwrite.Checked `
            -ProgressBar $progressBar `
            -LogBox      $logBox `
            -StatusLabel $lblStatus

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
            $wasDisconnected = Disconnect-CIFSShare -SharePath $SHARE_ROOT
            if ($wasDisconnected) {
                Write-AppLog "Share disconnected." ([System.Drawing.Color]::FromArgb(100,116,139))
                $btnBrowseDst.Enabled = $false
            } else {
                Write-AppLog "Share was not connected — nothing to disconnect." ([System.Drawing.Color]::FromArgb(255,180,50))
            }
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
