# Change a drive letter on Windows

Use **Disk Management** to change the letter of a local or USB drive.

> **Note:** You need administrator rights to do this.

## Steps

1. Open **Disk Management**, using either of these:
   - Press <kbd>Win</kbd> + <kbd>X</kbd> and click **Disk Management**
   - Press <kbd>Win</kbd> + <kbd>R</kbd>, type `diskmgmt.msc` and press <kbd>Enter</kbd>
2. In the lower panel, find the drive you want to change.
3. Right-click the volume and choose **Change Drive Letter and Paths…**
4. Click **Change**.
5. Choose a new letter from the drop-down list.
6. Click **OK**, then **Yes** to confirm.

## Things to know

- **You can't change the letter of the Windows drive** (usually `C:`).
- **Programs and shortcuts may stop working.** Anything that points to the old
  letter (installed apps, shortcuts, scripts, saved file paths) will need updating.
- **Mapped network drives don't appear in Disk Management.** To change the letter
  of a network drive, disconnect it and map it again with the new letter. See
  [Map the RFS share as a Windows network drive](https://github.com/WaylandM/MBP-CIFS/blob/main/docs/map-rfs-network-drive.md).
