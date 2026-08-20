$parent = "C:\path\to\folder"
$selectedDirs = Get-ChildItem $parent -Directory | Out-GridView -Title "Select Folders" -PassThru
$selectedDirs

