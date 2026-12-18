# Map the RFS share as a Windows network drive

These steps map the MBP pilot RFS share to a drive letter in Windows Explorer.

For the full official guide, see the UIS documentation:
[Steps to mount a network drive on Windows 10](https://docs.hpc.cam.ac.uk/storage/rfs/accessing-rfs/windows-10.html#steps-to-mount-a-network-drive-on-windows-10)

## Share path

```text
\\blue.cam.ac.uk\rfs\rfs-MBP-pilot-JZJMM0uysD4\users\<CRSID>
```

Replace `<CRSID>` with your own CRSid (for example, `mw283`).

## Before you start

You must be connected to the Cambridge University Data Network, either:

- on a wired or wireless connection on the university network, **or**
- through the university VPN.

## Steps

1. Open **File Explorer**, right-click **This PC** and choose **Map network drive**.
   (On some versions of Windows this is called **Add a network location**.)
2. Pick a free **drive letter**.
3. In **Folder**, paste the share path above, with `<CRSID>` replaced.
4. Tick **Connect using different credentials**.
   You can skip this if your computer is joined to the `BLUE` domain.
5. Click **Finish**, then sign in with:
   - **Username:** `BLUE\<CRSID>`
   - **Password:** your UIS password
6. The share now appears as a drive under **This PC**.

> **Tip:** To copy files without mapping a drive, see
> [Copy to a network share without mapping it as a network drive](copy-to-network-share.md).
