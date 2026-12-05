# Patches: fixes for one computer

A patch fixes one computer's own fault: memory with a bad spot, a Bluetooth chip that needs a quirk, a start that hangs without a kernel option.

- It lives in `/etc/nova/patches/<name>`, and is bound to that computer: on another one it does nothing.
- A reinstall keeps it: `nova patch export` saves every patch in one zip, `nova patch add` brings them back. The memory patch comes back by itself, from a list in the computer's firmware.
- It is data, never a program: a `patch` file, notes, and files for `/etc`, each named after the patch, so a patch can add to `/etc` but never replace what is there.

A fix every computer of a model needs belongs in that model's [hardware profile](hardware.md#hardware-profiles); a fix for everyone is a change to Nova; a preference goes in `~/.config`.

## Commands

| Command | Does |
|---|---|
| `nova patch` | list the patches, and whether each is on |
| `nova patch show <name>` | its notes and every file it holds |
| `nova patch add <folder\|zip>...` | add patches (one of the same name is replaced) |
| `nova patch remove <name>...` | remove patches, and what they put in `/etc` (and the firmware's list of bad memory, for `ram`, with no patch left too) |
| `nova patch export [<zip>]` | save them all (`~/nova-patches-<hostname>.zip` by default) |
| `nova patch apply` | apply them again, after editing one under `/etc/nova/patches` |
| `nova patch ram test` | test the memory at the next start and keep its bad spots out of use |
| `nova patch ram <address>...` | keep the memory at these addresses out of use, now and at every start |

Adding, removing and applying ask for the administrator's password every time. `add` first copies each patch, as you, into a folder of yours in `/tmp` that only you can open, where no Flatpak app reaches; the root half then copies that a file at a time into `/etc/nova/patches` and checks the copy. A link, a FIFO or a device in a patch is refused, never opened, and so is a file over 64 KiB, or notes (`README.md`) over 1 MiB. `nova doctor` lists the patches that are on, and any that cannot apply.

## Moving patches to a reinstall

1. Before reinstalling: `nova patch export`, and keep the zip off the disk you are about to wipe.
2. After: `nova patch add nova-patches-<hostname>.zip`, then restart.

A patch made for this computer comes back on; one made for another is added but stays off. The memory patch needs neither step: the installer finds its list in the computer's firmware (below).

## The memory patch

Memory with a bad spot (a cell that always reads 1, or 0) silently corrupts whatever lands there: programs crash at random, compilers most of all, and files can be damaged. New memory is the fix; until then Nova can keep the bad spots out of use:

```sh
nova patch ram test     # then restart: the kernel tests the free memory, up to a minute longer
nova patch              # after the restart: what the test found
```

The test writes four patterns to the memory the kernel is not using and reads them back; a service then writes one `memmap=` option per bad page, and from the next start the kernel never uses those pages. A test again later adds what it finds. More than 16 places or 64 MiB is too widespread for this to help, and the patch adds nothing. Spots another test found (memtest86+, on the Nova stick's boot menu) can be added by hand: `nova patch ram 0x1d4e1a000-0x1d4e1bfff`.

**Out of use at once.** A spot added by hand, or found by the test, is also taken out of use straight away, not only from the next start: the kernel moves what the page holds elsewhere and sets the page aside until the computer restarts (its `soft_offline_page`). A page the kernel holds itself cannot be moved; `nova patch ram` says how many it took and why the others stayed ("Took 2 of the 3 pages out of use now; the other one is out of use from the next start (the kernel holds it itself)"), and those are out of use from the next start.

**A reinstall keeps it.** The list is also kept in the computer's firmware, in an EFI variable of Nova's own (`NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3`), which wiping or replacing the disk does not touch. The installer reads it, puts the memory patch into the new system before it builds the boot entries, and says so: "This computer has 1 bad memory spot; Nova keeps it out of use"; a damaged list, one in a newer form, or one that cannot be read gets a line saying it was not carried over (for a damaged one, `nova patch ram test` after the install finds the bad memory again). The variable is written only when the list grows, since a firmware's store takes few writes, and never by the installer. A spot of the patch's that the list's rules (below) refuse, such as one between 16 and 128 MiB an older memory test kept, or one past the end of the memory after a module came out, is said once and left out ("Left out of this computer's firmware's list, so a reinstall would lose it: …"), and the rest is saved. A list that is there but cannot be read is left as it is. A portable Nova never writes it, but does keep the memory it lists out of use on the computer it starts.

The variable holds a few lines of text: one that names its form, then a `memmap=` option a spot.

```
nova-bad-memory 1
memmap=4K$0x65c5f4000
```

A Nova reads only the forms it knows. Any first line that begins `nova-bad-memory` and is not `nova-bad-memory 1` (`nova-bad-memory 2`, `nova-bad-memory 2 checksum=ab12`) is a newer form, a newer Nova's: an older one leaves it as it is (`nova patch ram` and `nova doctor` say so, and the installer carries nothing over), and never calls it damaged or writes over it. A list with no form line is form 1, as the first Nova to keep the list wrote it. Any system can write the variable, so every reader, the installer's too, holds the list to the rules `nova patch ram` holds an address to: whole pages, none in the first 1 MiB or between 16 and 128 MiB (below), none past the end of the computer's memory (as the firmware's own map has it, `/sys/firmware/memmap`, which `memmap=` does not change and anyone can read; where neither it nor the kernel's map can be read, `nova patch ram` says it could not tell where the memory ends, so that check is never off unsaid), 16 places and 64 MiB at most, 4092 bytes in all. A list that breaks one is called damaged, and nothing on it is set aside.

`nova patch remove ram` takes the list out of the firmware too, when the patch is this computer's, damaged, or already gone; another computer's patch leaves this one's list alone, and a list in a newer form stays, with these commands shown. To clear it without Nova, from the Nova stick or any Linux started through EFI:

```sh
sudo chattr -i /sys/firmware/efi/efivars/NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3
sudo rm /sys/firmware/efi/efivars/NovaBadMemory-0757137a-3a33-42ca-a5e5-37c9e5a351b3
```

**Every start.** A boot entry without the list, such as a snapshot's from before the memory patch had it, still gets the bad memory set aside, early in the start, by `nova-patch-ram-offline.service`: it takes the list from the firmware and the patch, and does nothing when the boot entry has it all. The service is in the snapshot, so only a snapshot made since Nova had it gets this; an older one's start uses that memory.

**`nova doctor`** warns when memory on the list is in use, and when the firmware's list and the patch's differ; when the firmware cannot take the list (its store full, its variables read-only, more than it holds), it says why rather than ask for `nova patch ram` again. It also warns when this start's kernel log has signs of bad memory, listed or not: errors the memory reported (EDAC, on memory with ECC; a single corrected one is a warning to watch for more), machine checks, and crashes at three or more different places in the code within a day ("crashes at 4 different places in the last day (libLLVM.so.23.1 3 times, from rustc and opt cgu.0; Hyprland 3 times, at one place)", the undervolt named first when there is one). A place is the file the kernel names and the offset in it (`libLLVM.so.23.1[bd5c95`): crashes at one place, from one program or several, are a bug there, not the memory, while crashes scattered across places, even in one library (rustc three times in libLLVM, at three offsets), are what bad memory does. Its hint for a spot the firmware's list lacks names only addresses `nova patch ram` takes.

The test cannot cover the ~100 MB the kernel itself occupies during it (a second test covers more). Nor can the patch keep memory between 16 and 128 MiB out of use: the kernel unpacks itself there at each start, unless KASLR (the random placement of the kernel in physical memory) puts it elsewhere, and `memmap=` cannot stop it. So `nova patch ram` refuses an address there, and what the test finds there is said and left out. KASLR steers clear of up to four `memmap=` ranges; past four it is off, a small loss of hardening.

## Making a patch

For a person, or an AI agent, fixing one computer's fault, on that computer:

1. **Find the fault and show it**: `journalctl -b -p warning`, `journalctl -k`, `lspci -nnk`, `lsusb`, `nova doctor`. Note the line that names it.
2. **Make sure it belongs in a patch**, not in the model's profile or in Nova itself.
3. **Find the smallest fix that is configuration**, preferably one the driver's documentation names, and try it once by hand.
4. **Write the folder**, say `~/nova-patches/<name>/` (the name in lowercase letters, digits and dashes, up to 32): a `patch` file with `description=` (one line) and `machine=this` (`add` writes this computer's ID in its place; `any` is for the rare fix right on every computer); a `README.md` with the fault, the evidence, the fix and how to check it; and the files under `etc/`, each with `nova-patch-<name>` in its name, so that it replaces nothing else in `/etc`: a number in front (`90-nova-patch-<name>.conf`) where the folder reads its files in order, as the table below has them.
5. **Add it** (`nova patch add ~/nova-patches/<name>`), restart, and **check** the fault is gone with the same evidence.
6. **Export** with `nova patch export`.

Never edit `/etc` by hand for one computer's fault: a reinstall loses it.

| To fix it with | The file under `etc/` |
|---|---|
| a kernel option | `limine-entry-tool.d/85-nova-patch-<name>.conf`: `KERNEL_CMDLINE[default]+=" option=value"` |
| a module option, or a module kept from loading | `modprobe.d/90-nova-patch-<name>.conf`: `options btusb enable_autosuspend=0`, or `blacklist <module>` |
| a udev rule | `udev/rules.d/90-nova-patch-<name>.rules` |
| a kernel setting | `sysctl.d/90-nova-patch-<name>.conf` |
| a change to a service | `systemd/system/<unit>.d/90-nova-patch-<name>.conf` |
| a command at each start | `systemd/system/nova-patch-<name>.service`, and `systemd/system/multi-user.target.d/nova-patch-<name>.conf` with `[Unit]` and `Wants=nova-patch-<name>.service` |
| NetworkManager, WirePlumber | `NetworkManager/conf.d/90-nova-patch-<name>.conf`, `wireplumber/wireplumber.conf.d/90-nova-patch-<name>.conf` |

A change to the kernel's options, modules or initramfs rebuilds the boot entries (about a minute); everything takes full effect at the next start. File rules: plain files only, at most 64 KiB each (the notes 1 MiB) and 64 per patch, names of letters, digits and `._@+-`, nothing under `/etc/nova`.

### Example: Bluetooth lost after sleep

`journalctl -k` shows `Bluetooth: hci0: command 0x0c03 tx timeout` after each resume, and turning off the adapter's USB autosuspend keeps it alive:

```
~/nova-patches/bluetooth/patch
    description=Turns off Bluetooth autosuspend, which loses the adapter after sleep
    machine=this

~/nova-patches/bluetooth/etc/modprobe.d/90-nova-patch-bluetooth.conf
    # This computer's Intel AX201 drops off the bus when autosuspended.
    options btusb enable_autosuspend=0
```

Then `nova patch add ~/nova-patches/bluetooth`, restart, check `journalctl -k -b | grep hci0` stays clean after a resume, and `nova patch export`.
