# Installing Nova

## On a CachyOS you have

Open a terminal and run this:

```sh
curl -fsSL https://andre-cmd-rgb.github.io/nova/install | bash
```

It says what it will do and asks once. Then log out, and choose Nova on the login screen. The desktop you have stays as it is.

## On a new or an empty computer

Nova can be there from the first start, with no other desktop before it.

1. Put [CachyOS](https://cachyos.org/download/) on a USB stick, start the computer from it, and connect to your Wi-Fi: the network icon is at the bottom right.
2. Start its installer. On its page for the desktop, choose "No Desktop". The rest can stay as it is suggested, with Limine as the boot loader. An encrypted disk works too.
3. When it is done, do not restart yet. Close the installer, open Konsole from the menu, and paste the command above with Ctrl+Shift+V. It finds the CachyOS on the disk and puts Nova into it. If the disk is encrypted, it may ask for its password.
4. Restart the computer, and take the stick out. Nova's login screen comes up.

Everything you need comes along: a browser, files, pictures, video, and the rest of it is in the [App Center](apps.md).

## If you have restarted already

Then there is only text on the screen. Type your name and your password, and then the command. When it is done, Nova's login screen opens, or it says to restart first.

The Wi-Fi you chose on the stick works here too. If there is no network, run `nmtui`, choose "Activate a connection", and pick yours.

## Taking your Nova along

To another computer, or to this one when you install it anew:

```sh
nova pack
```

That writes one file with your settings, look, shortcuts, calendars and the names of your apps. Keep it on another disk or a stick, and on the new computer give its name:

```sh
nova unpack Nova-2027-01-01.tar.gz
```

It does not install the apps, but says which are missing and the command that gets them. Your documents, browser and passwords are not in the file: those you take along yourself.

## Taking it off

`nova remove` shows what goes, and then leaves the computer as it was before. On one that had no desktop, that is the text on the screen.
