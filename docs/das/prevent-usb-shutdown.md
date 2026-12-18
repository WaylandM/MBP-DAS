# Stop Windows turning off USB drives

Windows can cut power to USB devices to save energy. This can make external drives
disconnect or "go to sleep" during long copies. The fixes below stop that.

Start with fix 1, which solves the problem in most cases. Add fixes 2 and 3 if drives
still disconnect.

> **Note:** You need administrator rights for some of these changes.
> On a laptop, each setting has separate values for **On battery** and **Plugged in**.
> Change both.

## 1. Turn off USB selective suspend (most effective)

1. Open **Control Panel** > **Power Options**.
2. Next to your active plan, click **Change plan settings**.
3. Click **Change advanced power settings**.
4. Expand **USB settings** > **USB selective suspend setting**.
5. Set it to **Disabled**, then click **OK**.

> **Can't see USB settings?** Some Windows 11 PCs hide this option. To show it, run this
> in an administrator Command Prompt, then reopen Power Options:
>
> ```bat
> powercfg /attributes 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 -ATTRIB_HIDE
> ```

## 2. Stop Windows turning off USB hubs

1. Right-click **Start** and choose **Device Manager**.
2. Expand **Universal Serial Bus controllers**.
3. Right-click each **USB Root Hub** or **Generic USB Hub** and choose **Properties**.
4. On the **Power Management** tab, untick
   **Allow the computer to turn off this device to save power**.
5. Click **OK**.

Repeat for every hub in the list.

## 3. Stop hard drives turning off

1. Open the advanced power settings, as in fix 1.
2. Expand **Hard disk** > **Turn off hard disk after**.
3. Set it to `0`, which means **Never**, then click **OK**.

## Command-line alternative

Fixes 1 and 3 can also be applied in an administrator Command Prompt.
They change the active power plan for when the PC is plugged in.

```bat
:: Disable USB selective suspend
powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0

:: Never turn off hard disks
powercfg /change disk-timeout-ac 0

:: Apply the changes
powercfg /setactive SCHEME_CURRENT
```

For battery power, run the same commands with `setdcvalueindex` and `disk-timeout-dc`.
