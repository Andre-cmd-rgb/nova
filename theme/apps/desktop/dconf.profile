# GTK's settings in Nova's session. An app's own settings are the person's, in
# the one database every desktop has: what is changed here is changed in KDE
# too, and stays without Nova. What makes the look is locked there, and comes
# from Nova's: what Nova's commands set (dconf.look), then the defaults.
user-db:user
file-db:/usr/share/nova/dconf/locks
user-db:nova
file-db:/usr/share/nova/dconf/defaults
