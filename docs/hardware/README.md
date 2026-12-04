# Hardware profiles

A hardware profile is Nova's settings for one model of computer: packages it needs, files for `/etc`, Hyprland settings and the session's environment. Each profile is a folder, matched to the computer by what its firmware reports. What a computer gets without one is in [Hardware support](../hardware.md).

## The tree

Nova's profiles are in `data/hardware/profiles/` (installed in `/usr/share/nova/hardware/profiles/`), one folder per maker, then per series, then per model:

```
profiles/
  lenovo/
    thinkpad/
      thinkpad-p1-gen4i/
      thinkpad-x13-gen4-amd/
```

- **A folder with a `match` file is a profile.** Its match file says which computers it is for.
- **A folder without one only groups** the profiles below it.
- **Everything a folder holds applies to every profile below it.** A setting every ThinkPad needs goes in `thinkpad/` once, not in each model's folder.
- **A profile's name is its folder's name**, so each folder has a name no other folder in the tree has. `nova-hw-detect` prints it, and the model's notes are `docs/hardware/<name>.md`.
- **A folder's name** is in lowercase letters, digits, `.`, `_` and `-`, and begins with a letter or digit: `thinkpad-p1-gen4i`, not `ThinkPad P1`. A folder named otherwise is passed over, with a warning for one of your own (below). `etc` is the name of a profile's files for `/etc`, not of a profile.

## Matching

`nova-hw-detect` reads the computer's DMI fields in `/sys/class/dmi/id` and walks the tree from the top. At each level it goes into the first folder whose match file fits, or that has no match file but a profile below it that fits. The deepest folder that fits is the computer's profile.

A match file has one condition a line, `field=value`, and every line has to hold:

```
# The ThinkPad X13 Gen 4 with AMD: machine types 21J3 and 21J4. The Intel
# one has the same name, so the machine type decides.
sys_vendor=LENOVO
product_version=ThinkPad X13*
product_name=21J3*|21J4*
```

- **The fields** are `sys_vendor`, `product_name`, `product_version`, `product_family`, `product_sku`, `board_vendor` and `board_name`. `cat /sys/class/dmi/id/<field>` shows a computer's.
- **In a value**, `*` matches anything and `|` separates alternatives. Every other character matches only itself.
- **Lenovo** puts the model's name in `product_version` ("ThinkPad P1 Gen 4i") and its machine type in `product_name` ("21J3CTO1WW"). Most other makers put the name in `product_name`. A desktop built from parts is known by its mainboard, `board_name`.
- **Lines starting with `#`** are comments. A field the computer does not have matches nothing, and so does a match file with no condition.
- **No two profiles may fit the same computer**, unless one is below the other. Where two fit, the first in order of name wins and the other is never used there. So two profiles name a field in common with values that cannot both fit: a Lenovo's name in `product_version`, with its machine type as well where two models share a name. `tests/unit/hardware/profiles.bats` checks Nova's.

`nova hw detect` prints the profile's name, and `nova hw detect --folders` every folder that applies, from the top down.

## What a folder can hold

Every folder from the top down to the profile applies, the maker's first and the model's last. Each kind of file has one rule:

| File | What it is | When two folders have one |
|---|---|---|
| `match` | which computers the folder is for | each folder's is its own |
| `packages` | Arch packages, one a line, `#` for comments: the installer installs them and `nova update` keeps them installed | all of them count, top first |
| `etc/` | files for `/etc` (modprobe, NetworkManager, boot entries, `nova/power.conf.d`), copied there by `nova-hw-apply` at every install and update of Nova, readable by all (0644, whatever the profile's mode), and removed again when they are gone from the profile, with a folder `nova-hw-apply` made for them once it is empty (never one that was there before, yours or a package's, such as `/etc/modprobe.d`, nor one an earlier release of Nova made, before it listed them). A file already in `/etc` that `nova-hw-apply` did not put there is never replaced, so never removed: it says so and leaves it. So it does with a file it cannot install (one whose folder in `/etc` is a file), a link, and a file whose name has a control character, such as a newline. A full disk leaves the old file whole | the lower folder's file replaces the upper one's of the same path |
| `hyprland.lua` | Hyprland settings, run as Hyprland loads its config: a display's scale, the environment of what it starts | each runs, top first, so the lower one wins |
| `uwsm-env` | the session's environment before Hyprland starts, installed as `/usr/share/uwsm/env.d/20-nova-<folder>` | each is its own file |

A `uwsm-env` is read by `/bin/sh` at every login, on every computer, so it checks the model itself (as its profile's match file does: the P1's, its maker and its name), runs no program and must never fail: a file that fails there costs the login. Use one only for what has to be set before Hyprland starts; everything else goes in `hyprland.lua`.

A file in `etc/modprobe.d` or `etc/limine-entry-tool.d` takes effect at the restart after the update that brings it. A portable Nova takes no profile.

Speaker tunings (`data/audio/tunings/`) and fixes for one computer's own faults ([patches](../patches.md)) are not profiles.

## Adding a profile to Nova

1. Make the folder where the model belongs, `profiles/<maker>/<series>/<model>/`, with a name no other folder has.
2. Write its `match` file, from the computer's own `/sys/class/dmi/id`. Check it does not also fit a model it should not (the X13 Gen 4's Intel twin, for example).
3. Add what it needs and nothing more. A setting goes in only once it has been measured or tried on the machine; until then it goes in the model's notes as something to try.
4. Write `docs/hardware/<name>.md`: what the profile does and why, with sources, each file it puts in `/etc` named by its path (a test checks this), and what is still untested.
5. Add it to the table in [Hardware support](../hardware.md#tuned-devices).

`tests/unit/hardware/profiles.bats` checks every folder's name, the files it holds and its match file.

## A profile of your own

If Nova has no profile for your computer, such as a desktop you built, or you want to change one of Nova's, make your own in `/etc/nova/hardware/`. It is laid out like Nova's tree, Nova reads it the same way, and it stays on your computer: Nova never writes there, and updates never replace it.

For a desktop built from parts:

```sh
cat /sys/class/dmi/id/board_name          # B650 AORUS ELITE AX, say
sudo mkdir -p /etc/nova/hardware/my-desktop
echo 'board_name=B650 AORUS ELITE AX' | sudo tee /etc/nova/hardware/my-desktop/match
nova hw detect                            # my-desktop
```

Then add what it needs, in the same files Nova's profiles use:

```sh
cd /etc/nova/hardware/my-desktop
echo 'liquidctl' | sudo tee -a packages
sudo mkdir -p etc/modprobe.d
echo 'options snd_hda_intel power_save=0' | sudo tee etc/modprobe.d/my-audio.conf
sudo nova hw apply
```

- **To add to one of Nova's profiles**, make a folder at the same place in your tree: `/etc/nova/hardware/lenovo/thinkpad/thinkpad-p1-gen4i/`. It needs no match file; Nova's is used. Your files come after all of Nova's, so yours win where both have one.
- **For a model Nova knows the maker or series of**, put it under theirs, `/etc/nova/hardware/lenovo/thinkpad/thinkpad-x1-carbon-gen11/`, so their folders apply to it too.
- **Your folders are looked at first** at each level, so a profile of yours wins over one of Nova's that also fits. It then replaces Nova's profile entirely: a profile of yours, with its own match file, that fits a P1 means none of Nova's P1 files apply. To keep Nova's and add to it, use a folder at the same place, as above.
- **Its files are plain files**: `nova hw apply` passes over a link in `etc/`, and says so, as what it points to is not part of the profile.
- **Give a profile of yours a name of its own.** Nova knows a model by its profile's name (the P1's GPU switch is for `thinkpad-p1-gen4i`), so a profile of yours somewhere else with the name of one of Nova's is passed over, and `nova hw detect` says so.
- **After a change**, `sudo nova hw apply` puts its `etc/` files in place (and takes away the ones you removed), `nova update` installs its packages, and its `hyprland.lua` is read at the next login. A file in `etc/modprobe.d` or `etc/limine-entry-tool.d` is read at boot, so then also run `sudo limine-update`, which builds each kernel's image and boot entry again, and restart.
- **A `uwsm-env` in your tree is not read**, as only Nova's are installed where uwsm looks. Put the session's variables in `~/.config/uwsm/env` instead.

A profile that works well for a model Nova has none for can come into Nova: copy the folder into `data/hardware/profiles/` and follow the steps above.
