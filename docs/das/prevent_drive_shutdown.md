# Key Solutions to Prevent USB Shutdown:
## Disable USB Selective Suspend (Most Effective):

* Open Control Panel > Power Options.
* Click Change plan settings next to your active plan.
* Click Change advanced power settings.
* Expand USB settings > USB selective suspend setting.
* Change settings to Disabled.

## Disable USB Root Hub Power Management:

* Right-click Start > Device Manager.
* Expand Universal Serial Bus controllers.
* Right-click each USB Root Hub or Generic USB Hub and select Properties.
* Go to the Power Management tab and uncheck Allow the computer to turn off this device to save power.

## Set Hard Disk Timeout to Never:

* In Power Options > Advanced settings (as above), expand Hard disk > Turn off hard disk after.
* Set minutes to 0 (which means "Never").

