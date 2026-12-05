# Mobile Data

A compact mobile-broadband (WWAN) widget for Nova's bar: one signal glyph next
to the Wi-Fi arc, and a narrow panel with an on/off switch, live throughput,
and a billing-period data counter. Text messages the SIM receives arrive as
desktop notifications.

Everything runs as your normal user through NetworkManager — no root, no polkit
rule, no systemd unit, no daemon of its own. The asking is the plugin's
service's, in the shell (`Service.qml`), once for every screen's bar, and
each screen's widget (`BarWidget.qml`) shows what it found. ModemManager is
not polled: one `gdbus monitor` waits for its signals on the system bus, and
the modem is looked at when one says something changed. While connected, the
data counter is sampled from the interface's byte counters every ten seconds
(the entry's `interval`), which asks nothing of ModemManager or
NetworkManager; the panel, open, looks every 1.5 s. The month's use
and the day it starts again read the same on the card and in Settings →
Mobile Data: both put them in words through `Commons/DataUsage.qml`.

```
┌─────────────────────────────┐
│ 󰢼  Mobile Data        [ ● ] │
│    VERY · 5G                │
│                             │
│ Signal                 62%  │
│ Ping                  38 ms │
│ Down             1.4 MB/s   │
│ Up                92.0 KB/s │
│ ─────────────────────────── │
│ Used                1.24 GB │
│ Resets               Sep 1  │
└─────────────────────────────┘
```

## Requirements

| Needs | Why |
|---|---|
| NetworkManager (`nmcli`) | owns the `gsm` connection profile that carries the data |
| ModemManager (`mmcli`) | operator, technology, signal quality, SIM and modem state, text messages |
| `rfkill`, `iproute2`, `iputils` | radio state, interface address, the panel's ping |

ModemManager comes with Nova, with every FCC unlock it ships turned on
([hardware](../../../../docs/hardware.md#a-cellular-modem)), and its service
is turned on, once, on a computer with a modem: by the installer, and on a
system installed before by an update (`nova-modemmanager`, from a pacman
hook). The widget is in the default bar and stays hidden on a computer
without a modem.

## First run

Turn it on. The first time, the switch sets mobile data up: a NetworkManager
`gsm` profile called `mobile`, on autoconnect, with route metric 700 — above
Nova's Wi-Fi (600), so mobile data carries traffic only when nothing better
has a default route — and the APN mobile-broadband-provider-info has for the
network the SIM belongs to. A network shared by several carriers, none of
them its owner, has no APN to guess, and the network's own is asked for. Only
if the network turns the APN down does Settings → Mobile Data ask for one.

The same by hand:

```bash
nova mobile-data setup            # the APN looked up for the SIM
nova mobile-data setup iliad      # or name the APN yourself
```

**No SIM, no power.** A modem with nothing in its slot, or an eSIM with no
plan on it, is switched off and left out of the bar: its radio is blocked,
which leaves it in low power with its slot still read. A SIM put in, with
the computer off or while it runs, brings it back with mobile data on, and a
SIM new to it has its APN looked up once it is on a network, as a phone does;
the SIM set up before keeps its own. Settings → Mobile Data → Check for a
SIM, or `nova mobile-data check`, looks at once.

Then tell the counter when your plan renews:

```bash
nova mobile-data reset-day 17
```

## Using it

| Where | Action | Result |
|---|---|---|
| Bar glyph | left click | open/close the panel |
| Bar glyph | right click | toggle mobile data |
| Bar glyph | middle click | force a refresh |
| Panel | switch, or `t` | toggle mobile data |
| Panel | `Esc` | close |
| Panel | `Tab` | move to the next bar panel |

The glyph shows signal strength and dims while the modem is powered but not
carrying traffic. It hides itself entirely when the machine has no WWAN
hardware.

Off means off: the switch soft-blocks the radio (`nmcli radio wwan off`) rather
than dropping the connection, because NetworkManager would otherwise
autoconnect straight around a plain disconnect.

**When it cannot come on, it stops trying.** A modem ModemManager cannot power
up (an FCC lock with no unlock for it, most often) falls back to disabled, and
NetworkManager takes that for somebody turning it off: it counts no failure,
and asks again at once, every two seconds for as long as the radio is on. On a
P1 that was 65,000 tries in a day and more CPU than the whole shell. So a
modem seen like that for a minute is switched off as the switch would, and the
bar and Settings say "The modem could not be turned on"; the switch tries
again, and `on` asks ModemManager outright, so it says so at once rather than
after its 90 s. The other states that no retry mends are said plainly too: no
SIM, a SIM that needs its PIN (Settings asks for it), and a network that
refuses the SIM or its APN.

## Configuration

Widget settings live on the bar entry in `~/.config/nova/shell.json`:

```json
{ "id": "nova.mobile-data", "interval": 10, "backgroundStats": false }
```

- `interval` — seconds between samples of the data counter while mobile
  data is connected and the panel is closed (default `10`, minimum `2`); see
  [How the data counter works](#how-the-data-counter-works). An open panel
  always refreshes every 1.5 s. Nothing else is asked on a clock: the modem
  is looked at when ModemManager says it changed.
- `backgroundStats` — keep the throughput worked out while the panel is
  closed, from the counter's samples (default `false`), so it opens on real
  numbers. Latency is the open panel's alone, whatever this says.
- `smsNotifications` — announce incoming text messages (default `true`). See
  [Text messages](#text-messages).

Everything else lives in `~/.config/nova-mobile-data/config`, one
`key=value` per line. The file is parsed, never sourced, so nothing in it can
execute:

| Key | Default | Meaning |
|---|---|---|
| `PROFILE` | first `gsm` profile found | NetworkManager profile to drive (`nova mobile-data profile <name>`) |
| `RESET_DAY` | `1` | day of the month the usage counter renews |
| `ROUTE_METRIC` | `700` | metric written by `nova mobile-data setup` |
| `ON_TIMEOUT` | `90` | seconds `on` may spend bringing the modem up |
| `CHECK_TIMEOUT` | `90` | seconds `check` waits for the modem to read its SIM slot |
| `SMS_KEEP` | `200` | messages kept in the local archive |

## More than one mobile profile

If NetworkManager has several `gsm` profiles — one you made yourself and one
`nova mobile-data setup` created, say — decide which is yours and point the plugin
at it:

```bash
nova mobile-data profile very          # drive this one
nova mobile-data setup internet.it     # and give it the right APN
```

Leave only that one on autoconnect, or NetworkManager will pick whichever it
used last and the two will trade the connection between them:

```bash
nmcli connection modify <the-other-one> connection.autoconnect no
```

## CLI

```
nova mobile-data info [--verbose]   key=value status block for the widget
nova mobile-data meter <iface>      the data counter brought up to date, with
                                    the interface's byte counters
nova mobile-data status             one human-readable line
nova mobile-data on | off | toggle  radio and connection control
nova mobile-data enable | disable   aliases for on and off
nova mobile-data reset              power-cycle a modem that refuses to connect
nova mobile-data check              look for a SIM now, for a modem kept off
                                    for want of one
nova mobile-data pin [--last-try]   unlock the SIM with the PIN on standard
                                    input, then turn mobile data on; the
                                    last try only with --last-try
nova mobile-data setup [APN]        create or refresh the NetworkManager profile
nova mobile-data profile [name]     show or choose the NetworkManager profile
nova mobile-data apn [APN]          show or change the APN on the profile
nova mobile-data reset-day <1-31>   billing day for the usage counter
nova mobile-data version            print the plugin version

nova mobile-data sms list           messages received, newest first
nova mobile-data sms show <id>      one message in full
nova mobile-data sms poll           file and announce what has arrived
nova mobile-data sms clear          empty the local archive
```

`info` is the widget's data feed; `--verbose` adds byte counters and a
latency sample, and is used while the panel is open. `meter` is the widget's
sample of the data counter while connected with the panel shut: it reads the
interface's counters and asks ModemManager and NetworkManager nothing.

## Text messages

A SIM that carries data carries text messages too, and they arrive as ordinary
desktop notifications:

```
╭──────────────────────────────╮
│ 󰍡  VERY                      │
│ Hai 1,2 GB residui fino al   │
│ 31/08. Ricarica su very.it   │
╰──────────────────────────────╯
```

The shell runs `nova mobile-data sms poll` when ModemManager says a message
came (`Messaging.Added`), a second after its last part, and once each time it
can read them again (the shell started, mobile data back on) — and that
command is the whole lifecycle of a message: read what the modem is holding, write it to an archive
under `~/.local/state/nova-mobile-data/inbox`, notify, and only then delete
it from the modem. A message is filed before it is deleted, always, and a
delete that fails just leaves it to be picked up next time rather than
announced twice.

```bash
nova mobile-data sms list        # newest first
nova mobile-data sms show 12     # one message in full
nova mobile-data sms clear       # empty the archive
```

**Why it deletes them.** The modem's own store is small — a couple of dozen
slots on a SIM — and a full store is a phone that has stopped receiving: the
network holds new messages back until there is room. Something has to empty
it, so this does, which is why the archive is written first. If you move the
SIM to a phone afterwards, the messages are not on it; they are in the archive
here. The newest `SMS_KEEP` (200) are kept.

**It only hears what the radio hears.** Messages arrive at the modem, so
nothing is delivered while mobile data is off — `off` blocks the radio. They
are not lost: the network holds them and delivers when the radio comes back,
within whatever validity period your operator uses.

Nothing is read while `nova-shell` is not running either, because the shell
is what runs the poll — the plugin still has no daemon. Messages simply sit on
the modem until it starts, and are announced then; a batch of more than three
gets one line rather than three toasts. To pick them up without the shell,
run `nova mobile-data sms poll` from a systemd user timer.

Sending is not part of this. `mmcli --messaging-create-sms` is there if you
want it.

## How the data counter works

NetworkManager does not accumulate usage, and the kernel's per-interface
counters reset whenever the interface goes away. So the plugin keeps a running
total in `~/.local/state/nova-mobile-data/meter`: each look and each sample
adds the delta since the last one, a counter that moved backwards (or a new
interface) starts a fresh baseline instead of a negative delta, and the total
resets to zero on your renewal day. Nothing says when the counters move, so
while connected the widget samples them every `interval` seconds (`meter`,
one bash); what moves after the last sample before the interface goes (a
sleep) is not counted. Two samples can never race each other — the file is
updated under `flock`.

It counts every byte the modem's interface moves, which is what your operator
bills. It is not a substitute for your operator's own figure.

## Latency sampling, and what it costs

Latency is one ICMP echo to `1.1.1.1`, bound to the modem's interface — the
default route is normally Wi-Fi, and an unbound ping would measure the wrong
link entirely. It is sent every 1.5 s while the panel is open, only ever while
the modem is connected, and never while the panel is closed. The plugin makes
no other network requests.

At rest the widget asks nothing on a clock. One `gdbus monitor` of
ModemManager waits for its signals — a modem's state, signal, operator or
technology changed (`PropertiesChanged`), a modem come or gone
(`InterfacesAdded`, `InterfacesRemoved`), a message come (`Messaging.Added`) —
and the modem is looked at a second after a change of state (the modem's
state, a modem or connection come or gone), a burst of them being one look,
and four seconds after the last such look for a state that keeps changing (a
modem at a weak signal, between searching and registered); at most once
every ten seconds for the rest (signal, operator, technology), which the
look every ten seconds did too. ModemManager itself
started or stopped (its name's owner) is heard as a change of state, so
"ModemManager is not running" waits for it rather than asking.
`gdbus monitor` asks the bus to start ModemManager as it starts, should
nothing own its name, which would start one stopped by hand; so `gdbus wait`,
which starts nothing, waits for the name first, and the monitor starts only
once ModemManager is there. From then on the monitor follows the name itself.
A gdbus that ends by itself is started again a second later, then after
twice as long each time it ends again, five minutes at most, and the modem is
looked at, and its messages read, once it listens again.
What it says of a connection's own object (its byte counts, every half
minute while connected) is no look: the bar shows nothing of it; nor is
what it says every few seconds, while something asks for it, of the modem's
location, the signal's readings in detail, the network's time, calls and
firmware. gdbus runs
in English (`LC_ALL=C`), whatever the session's language, as its own lines
are read by their words.
A modem coming up or connecting is also looked at every half minute, should
ModemManager say nothing of how that ends. A step of `info`'s that waits (a
SIM whose APN could not be set up is tried again a minute later; a modem that
cannot be powered up is given a minute) says when it is due, `again=<seconds>`,
and the widget looks then. The look every ten seconds this
replaced ran a dozen programs each time (nmcli, mmcli, rfkill, ip).

With mobile data switched off at its radio, which is what the switch does,
gdbus is not run either. The widget listens for the radio instead, as it does
for a SIM when there is none, and looks the moment the switch, `nova
mobile-data on` or airplane mode turns the radio back on. Off costs no
wakeups, and no SIM costs none either. `info` says `radio=blocked` then.

The figure shown is the median of the last five samples, not the mean. A mobile
link throws the occasional very slow round trip — a retransmit at low signal, a
radio coming out of a power-saving state — and under a mean a single 900 ms
sample drags the number for the next five ticks, which reads as latency slowly
settling when it is really one outlier passing through. The median absorbs it.

`backgroundStats` lets the panel open on a throughput that is already there
instead of an empty window filling in front of you, worked out from the
counter's samples, which are taken anyway. It used to ping as well, once a
poll: about 1.5 MB a day, and the modem's radio woken every ten seconds, which
a laptop on battery noticed. Nothing pings with the panel closed now, so the
latency goes as the panel closes, and the panel opens on a fresh one.

## Troubleshooting

**The widget is not in the bar.** It hides itself when `rfkill` lists no `wwan`
device and ModemManager sees no modem. Check with `nova mobile-data status` and
`mmcli -L`.

**"ModemManager is not running".** The package is there but its service is
not: NetworkManager then sees no modem at all, and nothing can turn it on.
`sudo systemctl enable --now ModemManager.service` starts it, and has it start
with the computer. `nova doctor` says so too.

**"The modem could not be turned on".** ModemManager could not power it up, and
mobile data was switched off so that nothing asks it again every two seconds.
Almost always it is the modem's maker's lock: `nova doctor` (Settings →
Software Update → Check for problems) says whether ModemManager has an unlock for it,
and names the maker's unlock script if not, which goes in
`/etc/ModemManager/fcc-unlock.d`. The switch tries again.

**"The SIM needs its PIN".** Settings → Mobile Data asks for it, and turns
mobile data on once the SIM takes it. The PIN goes to the SIM over the system
bus from the helper's standard input, in no process's arguments. With one try
left, Settings says so and gives it only at a second Unlock. After three
wrong PINs the SIM wants the PUK from your carrier:
`mmcli -i any --puk=<PUK> --pin=<new PIN>`.

**`setup` with a profile already there** (one you made, say) sets that one up
rather than making a second.

**"NetworkManager is not managing the modem".** Something else owns it —
usually a leftover `systemd-networkd` or a `NetworkManager.conf` `unmanaged-devices`
rule.

**Mobile data looks off after waking from sleep.** It is not off, and you do
not need to turn it back on — give it about half a minute.

These M.2 modems do not survive a suspend. On resume the kernel logs

```
mhi-pci-generic 0000:08:00.0: failed to resume device: -22
mhi-pci-generic 0000:08:00.0: device recovery started
```

and the driver recovers by re-enumerating the module, which takes roughly
thirty seconds. NetworkManager then autoconnects on its own. The widget shows
this as a pending switch and "Modem starting…" rather than as "No modem", and
looks again as ModemManager finds the modem and connects it. Flipping the switch during that
window does not speed anything up — and used to make it slower, by starting a
second activation that cancelled the one NetworkManager had already begun.

If it is still not back after a minute, `nova mobile-data status` will say what the
modem is doing.

**Turning it on takes a while.** Coming back from `off` means a firmware boot
and a fresh network registration; half a minute is ordinary. `on` gives the
whole sequence 90 seconds (`ON_TIMEOUT`), waits for the modem to reach the
network before asking NetworkManager to activate anything, and retries inside
that budget. Whatever it ends up saying is shown in the panel, in the bar's
urgent colour, rather than the switch flicking back with no explanation.

**"the modem refused the connection (Busy)".** An MBIM modem answers every
connect with `Busy` while a data session from the last connection is still open
inside its firmware, which is what cutting the radio out from under a live
connection used to leave behind. `nova mobile-data off` now disconnects and clears
the modem's bearers before blocking the radio, so this should not happen; if a
modem is wedged already, `nova mobile-data reset` power-cycles it.

If even that does not clear it — a scan or registration also coming back `Busy`
is the sign — the firmware needs a harder reset than any of this reaches:

```bash
sudo systemctl restart ModemManager
# still stuck? rebind the driver (use your own PCI address from `mmcli -m any`)
echo 0000:08:00.0 | sudo tee /sys/bus/pci/drivers/mhi-pci-generic/unbind
echo 0000:08:00.0 | sudo tee /sys/bus/pci/drivers/mhi-pci-generic/bind
```

A reboot always works. Some Qualcomm M.2 modems stay powered across the WWAN
rfkill switch, so "turn it off and on again" genuinely cannot reach them.

**No notification for a message you know arrived.** The modem only stores
messages while its radio is on, and only the running shell reads them out.
Check that mobile data is on, that `Notify on incoming text messages` is still
ticked for the widget, and then `nova mobile-data sms poll` by hand — it prints
nothing on success, so follow it with `nova mobile-data sms list`. If the message is
in the archive but no toast appeared, the notification server is the thing to
look at, not this.

**Nothing changed after editing the widget.** `nova-restart-shell` loads new
QML; the bar blinks for a second.

## Removing it

```bash
nova bar remove nova.mobile-data
rm -rf ~/.config/nova-mobile-data ~/.local/state/nova-mobile-data
```

That second path holds the message archive, and it is the only copy — read
anything you want to keep before removing it.

The NetworkManager profile is yours and is left alone. Remove it too with
`nmcli connection delete mobile` if you want it gone.
