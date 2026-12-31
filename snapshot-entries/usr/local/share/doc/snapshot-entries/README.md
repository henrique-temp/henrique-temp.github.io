# snapshot-entries


Version 0.6.0.
systemd-boot entries for Snapper snapshots. The newest snapshots get an entry in the boot menu, titled with number, date and origin. Sync also rewrites the main and fallback entries. Every snapshot entry boots the same UKI; a signed cmdline addon carries the `rootflags` of its snapshot, so an older root boots straight from the menu.

It was born inside my Arch install scripts, as a heredoc in the Snapper setup. This package is the same program on its own, in case it grows into a utility I maintain.

## Install

Requires snapper and systemd-ukify. Signing uses sbctl when its key exists; without it, addons stay unsigned.

```bash
sudo tar -xzf snapshot-entries-0.6.0.tar.gz -C / --strip-components=1
sudo systemctl daemon-reload
sudo systemctl enable --now snapshot-entries.path
```

## Use

```bash
snapshot-entries            # sync, the default
snapshot-entries list
snapshot-entries status
snapshot-entries prune
snapshot-entries boot-once N # boot snapshot N once
snapshot-entries --help
man snapshot-entries
```

A systemd path unit watches `/.snapshots` and syncs whenever a snapshot is created or deleted. Defaults are built in. To change them, copy `snapshot-entries.conf.example` from `/usr/local/share/doc/snapshot-entries/` to `/etc/snapshot-entries.conf` and edit it.

All entries boot the current kernel. A snapshot taken before a kernel update may boot without its matching modules; the entries are meant to undo package and configuration changes.

Pin a snapshot so cleanup never deletes it and it always keeps a boot entry, however old: `snapshot-entries pin N name`. Undo with `snapshot-entries unpin N`.

Snapshot numbers in the boot menu skip: snap-pac creates a pre/post pair for every pacman transaction, and only the pre snapshot gets an entry, because the post snapshot is the system after the transaction, which the main entry already boots. The post snapshot still exists in Snapper for undochange. Hidden snapshots also keep their pin without an entry.
