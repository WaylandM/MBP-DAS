Add-Type -AssemblyName System.Windows.Forms

$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Multiselect = $true
$dialog.Title = "Select one or more files"
$dialog.Filter = "All files (*.*)|*.*"

if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
    $selectedFiles = $dialog.FileNames
    $selectedFiles
}

