# Installing Nova

Make a USB stick, start the computer from it, answer a few questions. The stick carries every package, so no internet is needed.

## Before you start

- **A 64-bit PC (x86-64) that starts with UEFI**, and **a disk of 64 GiB or more**, which Nova takes whole.
- **Secure Boot off** in the firmware settings, before the computer starts from the stick: the stick's boot loader is not signed, so with Secure Boot on the computer refuses it (on a ThinkPad, a "Secure Boot Violation" screen). Press the setup key as the computer starts (F2, F1, Del or Esc on most; Enter, then F1, on a ThinkPad) and set Secure Boot to Disabled under Security or Boot. If Windows stays on another disk and uses BitLocker or Device Encryption, have its recovery key at hand: it asks for it once Secure Boot is off.
- **A USB stick of 4 GB or more** (32 GB for a [portable Nova](#a-portable-nova)).

The newest [release](https://github.com/Andre-cmd-rgb/nova/releases/latest) has `nova-usb`, the ISO's checksum, and a link to the ISO itself (3.7 GB).

## Making the stick

**On an Arch-based system**, use `nova-usb`. It downloads the ISO, checks it against Nova's signing key, writes the stick and reads it back. It needs room for the ISO twice: once in your cache (`~/.cache/nova/usb`), and once in `/var/tmp`, where it copies the ISO to check it before it writes (some 3.7 GB each). Without that room in `/var/tmp` it says so before its first question.

```sh
sudo pacman -S gum          # the screens nova-usb asks with (on Nova: nova usb)
bash nova-usb               # the questions, then the stick
bash nova-usb --dry-run     # every question, nothing written
```

It asks which stick (each listed with what it holds now), then what goes on it:

- **Clean**: the installer alone.
- **Portable**: Nova itself, to start any PC from ([a portable Nova](#a-portable-nova)).

**On any other system**, check the ISO (`sha256sum -c nova-<version>-x86_64.iso.sha256`) and write it with any USB writer or `dd`.

## Installing

1. Plug the stick in and open the computer's boot menu: F12 at power-on on most computers, F9, F11 or Esc on some. Pick the stick, then **Install Nova** (**safe graphics** if the screen stays dark; **Memory test** is there too).
2. Answer the questions, one a screen. Esc goes back; Ctrl+C stops with nothing changed:
   - the keyboard layout;
   - Wi-Fi, when there is no cable (optional: Nova installs from the stick either way);
   - where Nova goes, when a USB disk of 32 GB or more is plugged in beside the stick;
   - the disk (everything on it is erased), each listed with what it holds now;
   - encryption: off, or a passphrase at every startup;
   - your name, username and password;
   - a fingerprint, where there is a reader;
   - the computer's name and time zone.
3. Read the summary and type `erase`. Nothing touches the disk before that.

   While it installs, the screen shows one bar, how far along it is and the time so far. What each step does goes to the log.

   From the disk's question to the end, a press of the power button and a closed lid do nothing, so neither stops the install halfway, and a fingerprint reader in the power button can be touched as often as it asks. Holding the button down still turns the computer off.
4. When it is done, take the stick out and restart. The computer starts into the lock screen.

## What you get

| | |
|---|---|
| Disk | a 2 GiB EFI partition and a btrfs one, with subvolumes for snapshots |
| Kernel | `linux-nova` (Arch's `linux` on a CPU older than x86-64-v3), and `linux-lts` as a fallback |
| Drivers | the microcode, firmware and graphics drivers this computer needs ([hardware](hardware.md#what-the-installer-picks)) |
| Swap | a swap file the size of the memory, for hibernation, but no more than an eighth of the disk: on a disk less than eight times the memory, hibernating can fail when what is in memory does not fit in it |
| Account | yours, an administrator through sudo; root's password is locked. Nova sets up one account today. |
| Apps | Nova's own (Files, Text Editor, the terminal, Loupe, mpv: [using](using.md#apps-that-come-with-nova)), and Chrome, the default browser: at the end when online, else once the computer is online |
| Log | `/var/log/nova-install.log`, with how long each step took |
| Bad memory | kept out of use, when an earlier Nova on this computer found some: its list is in the firmware ([the memory patch](patches.md#the-memory-patch)) |

**Encryption** makes the btrfs partition LUKS2: the disk asks for its passphrase at every start, and without it nothing on the disk can be read, by anyone. The EFI partition stays plain so the firmware can start the kernel. The TPM is never used.

**Offline**, everything installs from the stick but Chrome, which may not be redistributed. It installs by itself a few minutes after the computer is first online, with nothing to answer, and the install's last screen says so. So does a Chrome whose build failed during the install.

- It waits while the connection is metered (a phone's hotspot): Chrome is some 115 MB to download.
- A try that fails is tried again after 3 minutes, then 15, then an hour, without downloading again. After the fifth, it stops, and the welcome and the App Center offer Chrome again.
- Another browser installed before then, from Flathub too, is taken as the choice: Chrome is not added.
- To stop it yourself: `sudo rm /var/lib/nova/browser-pending`.

VS Code is in the [App Center](apps.md). Claude Code and Codex are not installed: `mise install` in a terminal sets them up.

## A portable Nova

Nova can live on a USB drive of 32 GB or more and start any 64-bit PC without touching its disk: to try Nova, or carry your desktop between computers.

- Make one with `nova-usb` → **Portable**, or write the ISO to one stick, plug a second drive in beside it, start from the first, and pick the drive at **Where should Nova go?**
- Encrypt it: anyone who finds a lost drive can read an unencrypted one.
- Start a PC from it through its boot menu, with Secure Boot off.
- It is made to be a guest: Arch's generic kernel, drivers for every common GPU (NVIDIA on nouveau), no hibernation, no hardware profile or [patches](patches.md), and no boot entry written into any PC's firmware.
- It runs as fast as the drive: an SSD in a USB 3 case feels like an internal disk, a cheap stick does not.

## When the install stops

- The screen says which step stopped, with the error and the end of the log (`/var/log/nova-install.log`, in memory until a restart).
- `nova-install-start` tries again from the start, without a restart.
- A Wi-Fi network the installer's screen cannot join: leave it for the shell, connect with `iwctl`, and run `nova-install-start` again; it finds the network up.
- A disk in use by the live system (mounted, swap or LVM) is refused: pick another.
