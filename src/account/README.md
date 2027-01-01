# The account's password and its secrets

## Where apps keep their passwords

Apps ask for a Secret Service (`org.freedesktop.secrets`), and two programs
offer one: KWallet and gnome-keyring. Nova uses the one the computer has, so
that an app finds the same passwords in Nova as in the other desktop.

| The computer has | In Nova |
|---|---|
| KWallet (CachyOS with KDE) | The login starts it with the password typed there, and it waits for the session's environment before it opens the wallet. Plasma hands that over in KDE; `nova-keyring.service` does here. Where the login did not start it, the service does, and KWallet asks for the wallet's password once. |
| gnome-keyring (GNOME, Cinnamon, Budgie) | The login opens the login keyring, and D-Bus starts the service at an app's first question. Nothing to do. |
| Neither (Hyprland, Niri, the command line) | The installer adds gnome-keyring. |
| Both | KWallet when the login started it, as in KDE. |

gnome-keyring is never added beside KWallet: its package turns itself on for
every user and desktop, and its D-Bus file can take the Secret Service before
KWallet does, in KDE too. Where both are, the desktop portal waits for KWallet.

Flatpak apps ask the desktop portal, which `nova-portals.conf` sends to the
same store.

Every login the computer may have opens the store: SDDM's, Plasma's and ly's
PAM files name both modules already, and Nova's greeter and lock screen have
their own.

Chromium, Chrome, VS Code and every app built on Electron pick a store by the
desktop they know: KWallet itself in Plasma, the Secret Service in Nova. Where
the computer has Plasma, Nova starts them with Plasma's choice, or each change
of desktop would sign a person out of everything in them, and Signal would not
open at all; Signal gets the store it was set up with on every computer. A
store chosen in such an app's own file of options
(`~/.config/chromium-flags.conf`) stays. `nova-launch` does it for what the
menu, the keys and the bar start; for links, terminals and apps that start with
the session, `nova-sign-ins.service` makes entries and programs in
`/run/user/<id>/nova/sign-ins`, which are there in Nova's session only
(`src/session/launch/src/sign_ins.rs`).

A question of gnome-keyring's comes up on Nova's card
(`src/shell/plugins/prompts`). KWallet draws its own, which no other program
can take over; it asks only when the wallet's password is not the login's.

## Changing the password

`nova-password-change` is Settings' Change password. `passwd` changes the
account's password; the helper then asks gnome-keyring to change the login
keyring's, as gnome-keyring's own PAM module would. Nova edits no PAM file of
another package's for it. Once `passwd` has its last answer the change is
finished, Settings closed or not. A keyring that had a password of its own
keeps it, and Settings says so. Changed with `passwd` in a terminal, the keyring
keeps the old password, and gnome-keyring asks for it once at the next login
and then follows the new one.

Only KWallet can change a wallet's password, in a window of its own: Settings
says so, and KWalletManager does it.
